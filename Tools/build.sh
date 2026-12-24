#!/usr/bin/env bash
# Build "build/Driftlight Tools.app": Vorssaint's tools (GPL-3.0-or-later, upstream/) packed for Driftlight.
# upstream/ is fetched once, at the exact commit below, and stays as downloaded; all changes are in patch.py and DriftlightHost.swift. For a new version: change the two lines below and delete upstream/.
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
version=v3.4.7 commit=2ae34b78335ac67be9c3488a503aab13477e8551
[ -d upstream ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/vorssaint/vorssaint-utils.git upstream
[ "$(git -C upstream rev-parse HEAD)" = "$commit" ] || { echo "tools: upstream/ is not $version ($commit)"; exit 1; }
app="build/Driftlight Tools.app"; want=$(cat patch.py DriftlightHost.swift PadEngine.swift PadRunner.swift ../Sources/Driftlight/Shared/{UnifiedSidebar,Pad,PadPicture,PadTemplates,Knock}.swift icons.swift build.sh <(git -C upstream rev-parse HEAD) | shasum | cut -d' ' -f1)
if [ -d "$app" ] && [ "$(cat build/stamp 2>/dev/null)" = "$want" ]; then echo "tools: up to date"; exit 0; fi
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ && !f {print $2; f=1}')
team=none
[ -n "$id" ] && team=$(security find-certificate -a -c "Apple Development" -Z -p | awk -v id="$id" '/SHA-1/{k=($NF==id)} k&&/BEGIN/{p=1} p{print} /END/{if(p)exit}' | openssl x509 -noout -subject -nameopt multiline | awk -F' = ' '/organizationalUnitName/{print $2; exit}')
mkdir -p build
rsync -a --delete --exclude .git --exclude /build upstream/ work/  # keeps work/build, so only changed files compile again
python3 patch.py work "$team"
(cd work && ./build.sh)
stage="work/build/stage/Driftlight Tools.app"; res="$stage/Contents/Resources"
swift icons.swift "$res/MenuBarIcon.png" "$res/MenuBarIcon@2x.png" "$res/BrandMark.png"
cp ../Resources/AppIcon.icns "$res/AppIcon.icns"; rm -f "$res/Assets.car"; /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$stage/Contents/Info.plist"
cp upstream/LICENSE "$res/LICENSE.txt"
printf 'Driftlight Tools is a modified build of Vorssaint %s (commit %s), copyright 2026 Vorssaint, GPL-3.0-or-later.\nSource: https://github.com/vorssaint/vorssaint-utils\nChanges: name, icon and identifiers; started, ended and updated by Driftlight; no self update, login item or self uninstall.\nIt is not an official Vorssaint release.\n' "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$stage/Contents/Info.plist")" "$(git -C upstream rev-parse --short HEAD)" > "$res/NOTICE.txt"
rm -rf "$app"; ditto --noextattr --noqtn "$stage" "$app"; rm -rf "$stage"  # one copy only, or macOS lists both
sign() { codesign --force --strip-disallowed-xattrs --sign "${id:--}" "$@"; }
ext="$app/Contents/PlugIns/VorssaintFinderNewFile.appex"
sign --entitlements "$ext/Contents/Resources/Signing.entitlements" "$ext"
sign --identifier dev.driftlight.tools.fan-control "$app/Contents/Library/LaunchServices/dev.driftlight.tools.fan-control"
sign --identifier dev.driftlight.tools.now-playing "$app/Contents/Frameworks/libVorssaintNowPlaying.dylib"
sign --entitlements "$app/Contents/Resources/Signing.entitlements" "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/DriftlightTools" --selftest
echo "$want" > build/stamp
echo "built $app"
