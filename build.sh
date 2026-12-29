#!/bin/sh
set -eu
cd "$(dirname "$0")"
name="International BBC Radio HomePod Player.app"
stage=$(mktemp -d)
app="$stage/$name"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Radio4</string>
<key>CFBundleName</key><string>International BBC Radio HomePod Player</string>
<key>CFBundleDisplayName</key><string>International BBC Radio HomePod Player</string>
<key>CFBundleIdentifier</key><string>local.barry.radio4</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSLocalNetworkUsageDescription</key><string>Find AirPlay speakers on your network.</string>
</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
cp sender.py stations.json "$app/Contents/Resources/"
echo "${RADIO_RUNTIME:-$PWD/.venv/bin/python}" > "$app/Contents/Resources/runtime"
swiftc -module-cache-path "$TMPDIR/radio4-cache" main.swift -o "$app/Contents/MacOS/Radio4"
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify "$app"
ditto --noextattr --norsrc "$app" "$name"
