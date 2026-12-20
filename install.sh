#!/bin/bash
# Copies Parole into Hammerspoon's config and reloads it.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p ~/.hammerspoon
cp "$HERE/parole.lua" ~/.hammerspoon/parole.lua
cp "$HERE/parole_history.html" ~/.hammerspoon/parole_history.html
if ! grep -q 'require("hs.ipc")' ~/.hammerspoon/init.lua 2>/dev/null; then
  printf 'require("hs.ipc") -- lets the `hs` command line talk to Hammerspoon\n' | cat - ~/.hammerspoon/init.lua 2>/dev/null > "${TMPDIR:-/tmp}/parole_init.lua" || true
  mv "${TMPDIR:-/tmp}/parole_init.lua" ~/.hammerspoon/init.lua
fi
if ! grep -q "parole" ~/.hammerspoon/init.lua 2>/dev/null; then
  printf '\n-- Parole (hold fn to dictate)\nparole = require("parole")\nparole.start()\n' >> ~/.hammerspoon/init.lua
fi
open -g -a Hammerspoon
if pgrep -x Hammerspoon >/dev/null; then
  /Applications/Hammerspoon.app/Contents/Frameworks/hs/hs -c "hs.reload()" >/dev/null 2>&1 &
  RP=$!; sleep 3; kill $RP 2>/dev/null || true
fi
echo "Parole installed."
