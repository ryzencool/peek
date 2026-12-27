#!/bin/sh
# Builds the site and puts it where `.deploy` says, as rsync names it
# (host:/folder/). The server's part is in Caddyfile.
set -eu
cd "$(dirname "$0")"
to=$(cat .deploy)
npm run build
rsync -az --delete dist/ "$to"
