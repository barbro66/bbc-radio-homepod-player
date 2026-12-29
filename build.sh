#!/bin/sh
# Builds the app into this folder. With RADIO_BUNDLE=1 the app carries its own
# helper and FFmpeg (run freeze.sh first) and needs nothing else installed.
set -eu
cd "$(dirname "$0")"
name="BBC Radio HomePod Player.app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/$name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>BBCRadioPlayer</string>
<key>CFBundleName</key><string>BBC Radio HomePod Player</string>
<key>CFBundleDisplayName</key><string>BBC Radio HomePod Player</string>
<key>CFBundleIdentifier</key><string>local.barry.radio4</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>1.0.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Find AirPlay speakers and connect to Apple Home on your network.</string>
<key>NSBonjourServices</key><array><string>_raop._tcp</string><string>_airplay._tcp</string><string>_hap._tcp</string></array>
</dict></plist>
PLIST
cache="${TMPDIR:-/tmp}/bbc-radio-cache"
swiftc -parse-as-library -module-cache-path "$cache" make-icon.swift Artwork.swift -o "$stage/make-icon"
mkdir "$stage/AppIcon.iconset"
"$stage/make-icon" "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp stations.json "$app/Contents/Resources/"
if [ "${RADIO_BUNDLE:-0}" = 1 ]; then
    helper=.pyibuild/dist/RadioHelper
    test -x $helper/RadioHelper && test -x $helper/ffmpeg || { echo "Run freeze.sh first." >&2; exit 1; }
    test $helper/RadioHelper -nt sender.py || { echo "sender.py changed. Run freeze.sh again." >&2; exit 1; }
    ditto --noextattr --norsrc $helper "$app/Contents/Resources/RadioHelper"
    codesign --force --sign - "$app/Contents/Resources/RadioHelper/ffmpeg"
else
    cp sender.py "$app/Contents/Resources/"
    echo "${RADIO_RUNTIME:-$PWD/.venv/bin/python}" > "$app/Contents/Resources/runtime"
fi
swiftc -O -target arm64-apple-macos13.0 -module-cache-path "$cache" main.swift GistUpdates.swift PlayerUI.swift Artwork.swift -o "$app/Contents/MacOS/BBCRadioPlayer"
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --deep "$app"
rm -rf "$name"
ditto --noextattr --norsrc "$app" "$name"
echo "Built $name"
