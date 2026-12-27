#!/bin/sh
# Builds, signs and has Apple notarize build/Peek.dmg; with `--publish`, also
# puts it on GitHub, as the version in Info.plist, with the notes in
# docs/releases/<version>.md. Needs a Developer ID, `asc` logged in to App
# Store Connect, `uvx`, and `gh`.
set -eu
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw app/Resources/Info.plist)
notes=docs/releases/$version.md
if [ "${1:-}" = --publish ]; then
    [ -z "$(git status --porcelain)" ] || { echo "there are changes that are not committed"; exit 1; }
    git fetch -q origin
    [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "this is not what is on GitHub's main"; exit 1; }
    [ -f "$notes" ] || { echo "no notes: $notes"; exit 1; }
    ! gh release view "v$version" > /dev/null 2>&1 || { echo "v$version is out already: raise it in Info.plist and Cargo.toml"; exit 1; }
fi

notarize() {
    asc notarization submit --file "$1" --wait --output json > build/notary.json
    grep -q '"Accepted"' build/notary.json || { cat build/notary.json; exit 1; }
}

rm -rf build/Peek.app
PEEK_TIMESTAMP=--timestamp scripts/build.sh
ditto -c -k --keepParent build/Peek.app build/Peek.zip
notarize build/Peek.zip
rm build/Peek.zip
xcrun stapler staple -q build/Peek.app

rm -f build/Peek.dmg
PEEK_APP=build/Peek.app uvx --quiet dmgbuild==1.6.5 -s app/dmg/settings.py Peek build/Peek.dmg > /dev/null
identity=$(codesign -dvv build/Peek.app 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p')
codesign --force --timestamp --sign "$identity" build/Peek.dmg
notarize build/Peek.dmg
xcrun stapler staple -q build/Peek.dmg
spctl --assess --type open --context context:primary-signature build/Peek.dmg
echo "build/Peek.dmg, $version"

[ "${1:-}" = --publish ] || exit 0
gh release create "v$version" build/Peek.dmg --target "$(git rev-parse HEAD)" --title "Peek $version" --notes-file "$notes"
