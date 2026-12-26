#!/bin/sh
# Builds Peek and puts it in place of the installed one, which goes on where
# it was.
set -eu
cd "$(dirname "$0")/.."
scripts/build.sh
running=$(pgrep -f '^/Applications/Peek.app/Contents/MacOS/Peek' || true)
if [ -n "$running" ]; then
    kill $running
    # Opened before the last one is gone, the new one would not come.
    for _ in $(seq 50); do kill -0 $running 2>/dev/null || break; sleep 0.1; done
fi
ditto build/Peek.app /Applications/Peek.app
mkdir -p "$HOME/.local/bin"
ln -sfn /Applications/Peek.app/Contents/Helpers/peek "$HOME/.local/bin/peek"
open -g /Applications/Peek.app
