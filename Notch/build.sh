#!/usr/bin/env bash
# Build build/Halo.app (signed with your Apple Development certificate if there is one, else ad-hoc).
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
[ Models/bolt.png -nt Sources/Modeler/main.swift ] || .build/release/Modeler Models
.build/release/Halo --test
app=build/Halo.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS"
cp .build/release/Halo "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Resources/Models"; cp Models/*.png "$app/Contents/Resources/Models/"; cp Resources/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.halo.notch</string>
<key>CFBundleName</key><string>Halo</string>
<key>CFBundleDisplayName</key><string>Driftlight Notch</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Halo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Shows and controls the song in Spotify or Music, and lets a mood switch between dark and light.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Shows a download in the notch when it finishes. Only file names are read.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Shows your next event in the desktop widget. Nothing leaves this Mac.</string>
</dict></plist>
EOF
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ && !f {print $2; f=1}')
codesign --force --sign "${id:--}" "$app"
echo "built $app"
