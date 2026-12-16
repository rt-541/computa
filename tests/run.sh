#!/bin/bash
# Runs the Computa tests under Lua 5.1 in Docker against the Lua installed on the server.
# Usage: GAME=<game install> sudo -E bash tests/run.sh [suite...]      (suite = test_core, core or test_core.lua; none = every test_*.lua)
# Mounts: /h = tests, /mod = Contents/mods/Computa, /van = the game's media/lua, /src = this mod folder
# (read-only, for grep tests). COMPUTA_OVERRIDE=<path> also mounts that file at /override.json (read-only).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -z "${GAME:-}" ]; then
  echo "usage: GAME=<path to the Project Zomboid dedicated server install, the folder holding media/lua> sudo -E bash tests/run.sh [suite...]" >&2
  exit 2
fi
if [ ! -d "$GAME/media/lua" ]; then echo "run.sh: $GAME/media/lua not found (set GAME to the game install)" >&2; exit 2; fi
MOD="$HERE/../Contents/mods/Computa"
SRC=$(cd "$HERE/.." && pwd)

suites=()
if [ "$#" -gt 0 ]; then
  for s in "$@"; do
    s=${s%.lua}
    [ -f "$HERE/$s.lua" ] || s="test_${s#test_}"
    if [ ! -f "$HERE/$s.lua" ]; then echo "run.sh: no such suite: $s" >&2; exit 2; fi
    suites+=("$s.lua")
  done
else
  for f in "$HERE"/test_*.lua; do suites+=("$(basename "$f")"); done
fi

extra=()
if [ -n "${COMPUTA_OVERRIDE:-}" ]; then extra+=(-v "$COMPUTA_OVERRIDE":/override.json:ro); fi

docker run --rm -v "$HERE":/h:ro -v "$MOD":/mod:ro -v "$GAME/media/lua":/van:ro -v "$SRC":/src:ro \
  "${extra[@]}" alpine:3.20 sh -c '
apk add -q lua5.1 >/dev/null && cd /h
rc=0
for s in "$@"; do lua5.1 "$s" || rc=1; echo; done
exit $rc' sh "${suites[@]}"
