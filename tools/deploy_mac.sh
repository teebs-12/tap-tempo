#!/bin/sh
# Copy TapGroove to REAPER on a Mac, over ssh: the script to Scripts/TapGroove, the player JSFX to Effects/TapGroove.
# The ssh host (as in your ~/.ssh/config) is the first argument, else $TAPGROOVE_DEPLOY_HOST, else the first line of
# tools/deploy-host.local (not committed).
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
host=${1:-$TAPGROOVE_DEPLOY_HOST}
if [ -z "$host" ] && [ -f "$here/tools/deploy-host.local" ]; then host=$(head -n 1 "$here/tools/deploy-host.local"); fi
if [ -z "$host" ]; then
  echo "usage: tools/deploy_mac.sh HOST   (or set TAPGROOVE_DEPLOY_HOST, or put the host in tools/deploy-host.local)" >&2
  exit 2
fi
res='Library/Application Support/REAPER'
dest="$res/Scripts/TapGroove"
fx="$res/Effects/TapGroove"
ssh "$host" "mkdir -p \"\$HOME/$dest/lib\" \"\$HOME/$dest/maps\" \"\$HOME/$dest/img\" \"\$HOME/$fx\""
scp -q "$here/TapGroove.lua" "$host:$dest/"
scp -q "$here"/lib/*.lua "$here/lib/json.LICENSE" "$host:$dest/lib/"
scp -q "$here"/maps/*.lua "$host:$dest/maps/"
scp -q "$here"/img/*.png "$host:$dest/img/"
scp -q "$here/Effects/TapGroove/TapGroove Player.jsfx" "$host:$fx/"
ssh "$host" "ls \"\$HOME/$dest\" \"\$HOME/$dest/lib\" \"\$HOME/$fx\""
