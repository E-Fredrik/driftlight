#!/usr/bin/env bash
# Build build/Driftlight.app (signed with your Apple Development certificate if there is one, else ad-hoc).
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
Notch/build.sh  # the notch, packed inside this app
Tools/build.sh  # Vorssaint's tools, packed too (the first time downloads their source, later runs are quick)
.build/release/Driftlight --test-glyphs  # stops the build if any lyric letter is cut
.build/release/Driftlight --test-rhyme  # stops the build if the rhyme matcher breaks
.build/release/Driftlight --test-scenes
.build/release/Driftlight --test-video
.build/release/Driftlight --test-workshop
.build/release/Driftlight --test-screens
.build/release/Driftlight --test-storage
.build/release/Driftlight --test-pad
.build/release/Driftlight --test-knock
.build/release/Driftlight --test-vinyl
app=build/Driftlight.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Driftlight "$app/Contents/MacOS/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/Vinyl "$app/Contents/Resources/"  # the vinyl room, made by scripts/vinyl-room.py
mkdir -p "$app/Contents/Helpers"
for helper in Notch/build/Halo.app "Tools/build/Driftlight Tools.app"; do  # each keeps its own signature
  ditto "$helper" "$app/Contents/Helpers/$(basename "$helper")"
done
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.driftlight.app</string>
<key>CFBundleName</key><string>Driftlight</string>
<key>CFBundleExecutable</key><string>Driftlight</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Reads the current track and position from Spotify or Music to sync lyrics.</string>
<key>NSAudioCaptureUsageDescription</key><string>Draws a frequency wave and measures the tempo of the music playing in Spotify or Music. In karaoke mode it also plays that sound back with the vocals reduced. Nothing is recorded or sent.</string>
</dict></plist>
EOF
# An ad-hoc signature changes on every build, so macOS takes each build for a different app.
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ && !f {print $2; f=1}')
codesign --force --sign "${id:--}" "$app"
echo "built $app"
