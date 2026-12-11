#!/bin/sh
# Install TapGroove into REAPER on this Mac: the script to Scripts/TapGroove, the player JSFX to Effects/TapGroove.
# Files an older version had that are gone from here (e.g. lib/kit.lua, img/) are removed from the installed copy.
# A running TapGroove window keeps the old code until it is closed and opened again; an open TapGroove Player
# keeps its old code until it is reloaded (or the project is).
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
res="$HOME/Library/Application Support/REAPER"
dest="$res/Scripts/TapGroove"
mkdir -p "$dest/lib" "$dest/maps" "$res/Effects/TapGroove"
rsync -a --delete --include='*.lua' --include='json.LICENSE' --exclude='*' "$here/lib/" "$dest/lib/"
rsync -a --delete --include='*.lua' --exclude='*' "$here/maps/" "$dest/maps/"
cp "$here/TapGroove.lua" "$dest/"
rm -rf "$dest/img"
cp "$here/Effects/TapGroove/TapGroove Player.jsfx" "$res/Effects/TapGroove/"
echo "Installed in $dest"
