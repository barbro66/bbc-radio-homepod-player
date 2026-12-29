#!/bin/sh
# Opens a copy of the self-contained app as if it were newly installed: no saved
# settings and no Apple Home pairing. The real app, its settings and its pairing
# are untouched, and both can run together. Run release.sh first.
set -eu
cd "$(dirname "$0")"
src="BBC Radio HomePod Player.app"
copy="${TMPDIR:-/tmp}/BBC Radio Fresh Test.app"
id=local.barry.radio4.freshtest
test -x "$src/Contents/Resources/RadioHelper/RadioHelper" || { echo "Run release.sh first." >&2; exit 1; }
pkill -f "$copy/Contents/MacOS/BBCRadioPlayer" 2>/dev/null || true
sleep 1
rm -rf "$copy" "$HOME/Library/Application Support/BBC Radio HomePod Player fresh test"
defaults delete "$id" 2>/dev/null || true
ditto --noextattr --norsrc "$src" "$copy"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $id" -c "Set :CFBundleName 'BBC Radio Fresh Test'" \
    -c "Set :CFBundleDisplayName 'BBC Radio Fresh Test'" "$copy/Contents/Info.plist"
codesign --force --sign - "$copy"
open "$copy"
echo "Opened the fresh test copy"
