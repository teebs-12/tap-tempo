#!/bin/sh
# Run the offline unit tests (plain Lua, no REAPER) with Lua 5.3 and 5.4, and syntax-check every file.
# Interpreters: $LUA53 / $LUA54, else lua5.3 / lua5.4 on PATH.
here=$(cd "$(dirname "$0")/.." && pwd)
LUA53=${LUA53:-lua5.3}
LUA54=${LUA54:-lua5.4}
rc=0
for lua in "$LUA53" "$LUA54"; do
  if ! command -v "$lua" >/dev/null 2>&1; then echo "skip: $lua not found"; continue; fi
  for f in "$here"/TapGroove.lua "$here"/lib/*.lua "$here"/maps/*.lua; do
    [ -f "$f" ] || continue
    "$lua" -e "assert(loadfile('$f'))" || { echo "SYNTAX: $f ($lua)"; rc=1; }
  done
  for t in "$here"/tests/unit_*.lua; do
    out=$(cd "$here" && "$lua" "$t" 2>&1)
    if [ $? -eq 0 ]; then echo "ok   $(basename "$t") ($lua)"; else echo "FAIL $(basename "$t") ($lua)"; echo "$out"; rc=1; fi
  done
done
exit $rc
