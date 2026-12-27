#!/bin/sh
# Builds build/Peek.app, with the `peek` command inside.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product Peek
cargo build --release -p peek --message-format=json-render-diagnostics > build-cli.json
cli=$(python3 -c 'import json,sys
print([m["executable"] for m in map(json.loads, open("build-cli.json")) if m.get("executable")][-1])')
rm build-cli.json

app=build/Peek.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Peek" "$app/Contents/MacOS/Peek"
cp "$cli" "$app/Contents/Helpers/peek"
cp app/Resources/Info.plist "$app/Contents/Info.plist"
cp -R app/Resources/*.lproj "$app/Contents/Resources/"
if [ -d app/Resources/AppIcon.icon ]; then
    xcrun actool app/Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon \
        --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist build/icon.plist > /dev/null
fi

# The same signature every time: the permission to record the screen stays.
stamp=${PEEK_TIMESTAMP:---timestamp=none}
identity=${PEEK_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)}
codesign --force --options runtime "$stamp" --sign "${identity:--}" "$app/Contents/Helpers/peek"
codesign --force --options runtime "$stamp" --sign "${identity:--}" "$app"
echo "$app"
