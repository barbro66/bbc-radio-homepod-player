#!/bin/sh
# Builds the self-contained app and a disk image in release/.
set -eu
cd "$(dirname "$0")"
name="BBC Radio HomePod Player"
sh freeze.sh
RADIO_BUNDLE=1 sh build.sh
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto --noextattr --norsrc "$name.app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
mkdir -p release
rm -f "release/$name.dmg"
hdiutil create -quiet -volname "$name" -srcfolder "$stage" -format UDZO "release/$name.dmg"
echo "Made release/$name.dmg"
