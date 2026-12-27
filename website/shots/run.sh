#!/bin/sh
# The pictures of Peek in the docs: its real windows, off screen, with the
# tea shop's tests in them.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d /tmp/pkshots.XXXXXX)
mkdir "$work/tea" "$work/out"
npx vite build . --outDir "$work/page" --emptyOutDir --logLevel warn
cp tea/*.mjs "$work/tea"
git init -q "$work/tea"
repo=$(cd ../.. && pwd)
swift build --package-path "$repo" --product PeekE2E 2>&1 | grep error: && exit 1
cargo build -q --manifest-path "$repo/cli/Cargo.toml"
export TEA_BROWSER="$(find ~/Library/Caches/ms-playwright -type f -name chrome-headless-shell | sort | tail -1)" TEA_PAGE="$work/page"
export PEEK_HIDDEN=1 PEEK_NO_ACTIVATE=1 PEEK_WORDS="$repo/app/Resources/zh-Hans.lproj"
PEEK_DIR=$(mktemp -d /tmp/pk.XXXXXX) "$(swift build --package-path "$repo" --show-bin-path)/PeekE2E" "$(cargo metadata --no-deps --format-version 1 --manifest-path "$repo/cli/Cargo.toml" | python3 -c 'import json,sys; print(json.load(sys.stdin)["target_directory"])')/debug/peek" "$work/tea" "$work/out" shots
echo "$work/out"
