#!/bin/sh
# Builds Peek and puts it in place of the installed one, which goes on where
# it was.
set -eu
cd "$(dirname "$0")/.."
scripts/build.sh
running=$(pgrep -f '^/Applications/Peek.app/Contents/MacOS/Peek' || true)
[ -z "$running" ] || kill $running
ditto build/Peek.app /Applications/Peek.app
mkdir -p "$HOME/.local/bin"
ln -sfn /Applications/Peek.app/Contents/Helpers/peek "$HOME/.local/bin/peek"
open -g /Applications/Peek.app
