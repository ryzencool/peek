#!/bin/sh
# Takes the front, and gives it back, three times in about ten seconds: ask
# whoever works at this Mac first.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swift build --product PeekE2E > build/log.txt 2>&1 || { grep error: build/log.txt; exit 1; }
command=$(cargo build -q -p peek --message-format=json-render-diagnostics | python3 -c 'import json,sys
print([m["executable"] for m in map(json.loads, sys.stdin) if m.get("executable")][-1])')
mkdir -p build/e2e
PEEK_DIR=$(mktemp -d /tmp/pk.XXXXXX) ARGENT_HOME_DIR=$(mktemp -d /tmp/pk.XXXXXX) PEEK_WORDS="$PWD/app/Resources/zh-Hans.lproj" \
    "$(swift build --show-bin-path)/PeekE2E" "$command" "$PWD/app/E2E/toy" "$PWD/build/e2e" front
