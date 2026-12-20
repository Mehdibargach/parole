#!/bin/bash
# Parole: one-command setup. Safe to run again (it skips what is already done).
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$HOME/.local/share/parole"
MODEL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"
MODEL_SHA256="394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
step() { printf "\n\033[1m▸ %s\033[0m\n" "$1"; }

step "Checking your Mac"
[ "$(uname -m)" = "arm64" ] || echo "  Note: this is not an Apple Silicon Mac. Parole will work, but transcription will be slow."
if ! xcode-select -p >/dev/null 2>&1; then
  echo "  Apple's developer tools are needed to build the speech engine."
  echo "  A window will open: click Install, wait for it to finish, then run ./setup.sh again."
  xcode-select --install; exit 1
fi
if ! command -v brew >/dev/null 2>&1; then
  echo "  Homebrew is needed (https://brew.sh). Installing it requires an administrator password."
  echo "  On a work computer, ask IT: see IT-REQUEST.md."; exit 1
fi

step "Installing the tools (Homebrew): sox (microphone), cmake (build), Hammerspoon (fn key + paste)"
brew list sox   >/dev/null 2>&1 || brew install sox
brew list cmake >/dev/null 2>&1 || brew install cmake
[ -d /Applications/Hammerspoon.app ] || brew install --cask hammerspoon

step "Building the speech engine (whisper.cpp + Parole's speed patch), about 3 minutes"
mkdir -p "$DIR/bin"
if [ ! -x "$DIR/bin/whisper-server" ]; then
  rm -rf "$DIR/src" && mkdir -p "$DIR/src" && cd "$DIR/src"
  git init -q && git remote add origin https://github.com/ggml-org/whisper.cpp.git
  git fetch -q --depth 1 origin "$(cat "$HERE/whisper-commit.txt")" && git checkout -q FETCH_HEAD
  git apply "$HERE/whisper-parole.patch"
  cmake -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON \
        -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_SDL2=OFF >/dev/null
  cmake --build build -j 8 --config Release --target whisper-server >/dev/null
  rm -f "$DIR/bin/whisper-server" && cp build/bin/whisper-server "$DIR/bin/"  # rm first, or macOS kills it
fi

step "Downloading the speech model (547 MB, once)"
MODEL="$DIR/ggml-large-v3-turbo-q5_0.bin"
if [ ! -f "$MODEL" ]; then
  curl -L --fail -o "$MODEL.part" "$MODEL_URL" || { echo "  Download failed: check your internet connection and run ./setup.sh again."; exit 1; }
  mv "$MODEL.part" "$MODEL"
fi
# fingerprint of the official file (as published by Hugging Face): refuse anything else
if [ "$(shasum -a 256 "$MODEL" | cut -d' ' -f1)" != "$MODEL_SHA256" ]; then
  echo "  The downloaded model does not match the official one. Deleted; run ./setup.sh again."
  rm -f "$MODEL"; exit 1
fi
echo "  Model verified."

step "Creating your personal settings"
if [ ! -f "$DIR/config.lua" ]; then
  cat > "$DIR/config.lua" <<'CFG'
-- Parole settings. After a change, click the Hammerspoon icon > Reload Config.
return {
  vocabulary = "",       -- names and words to spell right, e.g. "Alex, Acme Corp, Kubernetes."
  languages  = "en,fr",  -- the languages you speak; "" = any language
}
CFG
fi
echo "  $DIR/config.lua"

step "Installing Parole into Hammerspoon"
"$HERE/install.sh"

cat <<'NEXT'

✓ Parole is installed. Three one-time clicks left:
  1. Open Hammerspoon (Applications). In its window, click "Enable Accessibility" and turn it on.
     Tick "Launch Hammerspoon at login".
  2. System Settings > Keyboard > "Press 🌐 key to" > Do Nothing.
  3. Hold fn and say something. When macOS asks for the microphone, click Allow.

Then: hold fn to dictate, tap fn for hands-free. Your history is in the menu bar (microphone icon).
NEXT
