#!/bin/sh
# Peek from one end to the other, off screen. Pictures go to build/e2e.
# A scenario run by itself (scripts/e2e.sh one) has the tested app in them,
# for which the terminal needs the permission to record the screen.
# `scripts/e2e.sh devices` looks at the devices there are on this Mac.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swift build --product PeekE2E > build/log.txt 2>&1 || { grep error: build/log.txt; exit 1; }
command=$(cargo build -q -p peek --message-format=json-render-diagnostics | python3 -c 'import json,sys
print([m["executable"] for m in map(json.loads, sys.stdin) if m.get("executable")][-1])')
mkdir -p build/e2e
binary="$(swift build --show-bin-path)/PeekE2E"
export PEEK_HIDDEN=1 PEEK_NO_ACTIVATE=1 PEEK_WORDS="$PWD/app/Resources/zh-Hans.lproj"

run() {
    [ "$1" = devices ] && argent=$HOME/.argent || argent=$(mktemp -d /tmp/pk.XXXXXX)
    PEEK_DIR=$(mktemp -d /tmp/pk.XXXXXX) ARGENT_HOME_DIR=$argent "$binary" "$command" "$PWD/app/E2E/toy" "$PWD/build/e2e" "$1" > "build/e2e/$1.txt" 2>&1
}
[ $# = 1 ] && export PEEK_LIVE=1
scenarios=${*:-one many failure recorded device pages spaces several replay asleep history agents left-held}
# Six at a time: more hold each other up, and miss what they wait for.
n=0
for scenario in $scenarios; do
    run "$scenario" &
    n=$((n + 1))
    [ $((n % 6)) = 0 ] && wait
done
wait
bad=0
for scenario in $scenarios; do
    echo "$scenario"
    cat "build/e2e/$scenario.txt"
    tail -1 "build/e2e/$scenario.txt" | grep -q "all good" || bad=1
done
exit $bad
