#!/bin/sh
set -eu
cd "$(dirname "$0")"
name="BBC Radio HomePod Player.app"
support="$HOME/Library/Application Support/BBC Radio HomePod Player"
for cmd in uv swiftc codesign; do
    command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 1; }
done
test -x /opt/homebrew/bin/ffmpeg || { echo "Install FFmpeg with Homebrew first." >&2; exit 1; }
if pgrep -x BBCRadioPlayer >/dev/null; then
    echo "Quit the radio player before installing." >&2
    exit 1
fi
mkdir -p "$support" "$HOME/Applications"
runtime="$support/runtime-$(shasum -a 256 requirements.txt | cut -c1-12)"
if [ ! -x "$runtime/bin/python" ]; then
    uv venv --python 3.13 "$runtime"
fi
uv pip install --python "$runtime/bin/python" -r requirements.txt
RADIO_RUNTIME="$runtime/bin/python" sh build.sh
ditto --noextattr --norsrc "$name" "$HOME/Applications/$name"
codesign --verify "$HOME/Applications/$name"
echo "Installed $HOME/Applications/$name"
