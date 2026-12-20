#!/bin/bash
# Copies Parole into Hammerspoon's config and reloads it.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p ~/.hammerspoon
cp "$HERE/parole.lua" ~/.hammerspoon/parole.lua
cp "$HERE/parole_history.html" ~/.hammerspoon/parole_history.html
touch ~/.hammerspoon/init.lua
# Older Parole versions turned on Hammerspoon's command-line hook (hs.ipc). It lets any program
# on the Mac drive Hammerspoon, which has Accessibility + microphone access, so remove our line.
sed -i '' '/^require("hs.ipc") -- lets the `hs` command line talk to Hammerspoon$/d' ~/.hammerspoon/init.lua
if ! grep -q 'require("parole")' ~/.hammerspoon/init.lua; then
  printf '\n-- Parole (hold fn to dictate)\nparole = require("parole")\nparole.start()\n' >> ~/.hammerspoon/init.lua
fi
if pgrep -x Hammerspoon >/dev/null; then
  open -g "hammerspoon://parole-reload"   # handled by parole.lua: reloads the config
else
  open -g -a Hammerspoon
fi
echo "Parole installed."
