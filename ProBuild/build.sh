#!/bin/bash
set -euo pipefail
# The number of the app. The disk image gets its name from it too. Something big: 1.3 to 1.4, something small: 1.3 to 1.3.1.
V=1.6.8
cd "$(dirname "$0")"
ROOT="$PWD"
# A version for trying things out says so in its name.
T=""
if grep -q 'static let test = true' Sources/ProMagic.swift; then T="-Test"; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
  git clone --branch v1.4.1 --depth 1 https://github.com/iina/iina.git "$TMP/iina"
  test "$(git -C "$TMP/iina" rev-parse HEAD)" = 1b144c5cf3aa29f84819da3a80b21ac0ccee6e75
git -C "$TMP/iina" submodule update --init --recursive
cd "$TMP/iina"
git apply --check "$ROOT/IINA-Pro.patch"
git apply "$ROOT/IINA-Pro.patch"
cp "$ROOT"/Sources/*.{swift,c,h} iina/
cp -R "$ROOT/IconPro.icon" iina/
cp -R "$ROOT/Assets/ProGlasDunkel.imageset" iina/Assets.xcassets/
python3 "$ROOT/verify.py" .
[[ -z "${LAB:-}" ]] || bash "$ROOT/lab/haken.sh" "$ROOT"
xcrun clang -std=c11 -Wall -Werror -Iiina "$ROOT/test_logic.c" -o "$TMP/check-pro"
"$TMP/check-pro"
python3 "$ROOT/testpages.py" "$ROOT/testmedia" "$TMP/pages"
CORE=ok
[[ -n "${FAST:-}" ]] || { xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos12.0" "$ROOT/Sources/ProCore.swift" "$ROOT/Sources/ProFormat.swift" "$ROOT/Sources/ProMovies.swift" "$ROOT/Sources/ProBoxes.swift" "$ROOT/test_core.swift" -o "$TMP/check-core" &&
  "$TMP/check-core" "$ROOT/testmedia" "$TMP/pages" "$ROOT/formate" "$ROOT/raster"; } || CORE=failed
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    sips -Z "$((size * scale))" "$ROOT/Icon-voll.png" --out "iina/Assets.xcassets/AppIcon.appiconset/icon_${size}x${size}${suffix}.png"
  done
done
xcrun swiftc -frontend -parse iina/{PlaylistViewController,MenuController,MainMenuActions,MainWindow,MainWindowController,PlayerCore,AutoFileMatcher,MPVController,PlayerWindowController,AppDelegate,Preference}.swift iina/Pro*.swift
# Three trained networks. Two of them are fetched here: who is in the picture (Robust Video Matting, GPL 3.0) and how far away everything is (Depth Anything V2 Small, Apache 2.0, as Apple offers it).
mkdir -p "$TMP/net/ProDepth.mlpackage/Data/com.apple.CoreML/weights"
curl -fsSL --retry 3 https://github.com/PeterL1n/RobustVideoMatting/releases/download/v1.0.0/rvm_mobilenetv3_1280x720_s0.375_fp16.mlmodel -o "$TMP/net/ProMatte.mlmodel"
HF=https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/main/DepthAnythingV2SmallF16.mlpackage
for part in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do curl -fsSL --retry 3 "$HF/$part" -o "$TMP/net/ProDepth.mlpackage/$part"; done
(cd "$TMP/net" && shasum -a 256 -c -) <<'S'
b1b60ff93d57ba4c3c0eeedd1d38590ccbd498144d4ddcdaf8624dbe69e901ad  ProMatte.mlmodel
2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7  ProDepth.mlpackage/Manifest.json
44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042  ProDepth.mlpackage/Data/com.apple.CoreML/model.mlmodel
fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed  ProDepth.mlpackage/Data/com.apple.CoreML/weights/weight.bin
S
xcrun coremlcompiler compile "$TMP/net/ProMatte.mlmodel" "$TMP/net" --platform macos --deployment-target 12.0
xcrun coremlcompiler compile "$TMP/net/ProDepth.mlpackage" "$TMP/net" --platform macos --deployment-target 14.0
# The third one makes pictures larger (Real-ESRGAN, BSD 3-Clause), netz.py says where it comes from.
xcrun coremlcompiler compile "$ROOT/netz/ProFein.mlpackage" "$TMP/net" --platform macos --deployment-target 13.0
mkdir -p deps/lib deps/executable "$TMP/mount"
curl -fsSL --retry 3 https://github.com/iina/iina/releases/download/v1.4.1/IINA.v1.4.1.dmg -o "$TMP/upstream.dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$TMP/mount" "$TMP/upstream.dmg"
trap 'hdiutil detach "$TMP/mount" || true; rm -rf "$TMP"' EXIT
SOURCE="$TMP/mount/IINA.app/Contents"
codesign --verify --deep --strict "$TMP/mount/IINA.app"
for lib in "$SOURCE/Frameworks/"*.dylib; do
  case "${lib##*/}" in libswift*) continue ;; esac
  cp -L "$lib" deps/lib/
done
hdiutil detach "$TMP/mount"
trap 'rm -rf "$TMP"' EXIT
grep -oE 'deps/lib/[^ ";]+[.]dylib' iina.xcodeproj/project.pbxproj | sort -u > "$TMP/required"
while read -r required; do
  test -f "$required" || { echo "Missing dependency: $required"; exit 1; }
done < "$TMP/required"
# yt-dlp as new as possible. The app renews its own copy every day, this one is only for the very first minute.
YT=https://github.com/yt-dlp/yt-dlp/releases/latest/download
curl -fsSL --retry 3 "$YT/yt-dlp_macos" -o deps/executable/youtube-dl
[[ "$(curl -fsSL --retry 3 "$YT/SHA2-256SUMS" | awk '$2=="yt-dlp_macos"{print $1}')" == "$(shasum -a 256 deps/executable/youtube-dl | cut -d' ' -f1)" ]] || { echo "error: yt-dlp"; exit 1; }
chmod +x deps/executable/youtube-dl
# The windows of a finished build, when the machines can't make new ones.
if ls "$ROOT"/fertig/*.dmg >/dev/null 2>&1; then
  hdiutil attach -readonly -nobrowse -mountpoint "$TMP/mount" "$(ls "$ROOT"/fertig/*.dmg | head -1)" >/dev/null
  ditto "$TMP/mount/IINA Pro.app" "$TMP/fertig.app"; hdiutil detach "$TMP/mount" >/dev/null
  echo "$TMP/fertig.app" > /tmp/iina-pro-nibs.path; echo "OK: fertige Fenster aus einem früheren Bau"
fi
ARCHS="${ONLY:-arm64 x86_64}" MORE=""
# A quick build for one kind of Mac while testing.
if [[ -n "${QUICK:-}" ]]; then ARCHS="${ONLY:-$(uname -m)}"; MORE="SWIFT_OPTIMIZATION_LEVEL=-Onone SWIFT_COMPILATION_MODE=singlefile -IDEBuildingContinueBuildingAfterErrors=YES"; fi
# On some build machines a helper of Xcode falls asleep for ever. If nothing is written and nothing is compiled for two minutes, the build starts again and goes on where it was.
# It is always ibtool, when several of them work at the same time. So from then on everything is done one after another.
make_app() {
  local log="$TMP/xcode.log" few="${1:-}" pid show size=0 old=0 idle=0 code=0 end=0
  : > "$log"
  xcodebuild -project iina.xcodeproj -scheme iina -configuration Release -derivedDataPath "$TMP/out" MARKETING_VERSION=$V MACOSX_DEPLOYMENT_TARGET=12.0 CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO "ARCHS=$ARCHS" "IBC_EXEC=$ROOT/ib/ibtool" $MORE $few build > "$log" 2>&1 &
  pid=$!
  tail -n +1 -f "$log" &
  show=$!
  while kill -0 $pid 2>/dev/null; do
    sleep 10
    size=$(stat -f %z "$log")
    if [[ "$size" == "$old" ]] && ! pgrep -x "swift-frontend|clang|ld|actool" >/dev/null; then idle=$((idle + 1)); else idle=0; fi
    old=$size
    if [[ $idle -ge 12 ]]; then
      echo "OK noch einmal: Xcode antwortet nicht mehr"; ps -Ao pid,etime,time,comm | grep -iE "ibtool|xcodebuild|SWB|actool|coreml" | head -12
      kill -9 $pid 2>/dev/null || true; killall -9 ibtoold ibtool SWBBuildService 2>/dev/null || true
      code=142; break
    fi
  done
  wait $pid || end=$?
  [[ $code != 0 ]] || code=$end
  sleep 2; kill $show 2>/dev/null || true; wait $show 2>/dev/null || true
  return $code
}
# The parts from the internet first. Their server does not always answer at once.
for again in 1 2 3 4 5 6; do xcodebuild -resolvePackageDependencies -project iina.xcodeproj -scheme iina -derivedDataPath "$TMP/out" >/dev/null 2>&1 && break; echo "OK noch einmal: Pakete"; sleep 15; done
MADE=0; make_app || MADE=$?
for again in 1 2 3 4 5 6 7 8; do [[ $MADE == 142 || $MADE == 74 ]] || break; MADE=0; make_app "-jobs 1" || MADE=$?; done
[[ $MADE == 0 ]] || { echo "error: Xcode $MADE"; exit "$MADE"; }
[[ ! -f /tmp/iina-pro-nibs.txt ]] || echo "OK: $(sort -u /tmp/iina-pro-nibs.txt | wc -l) Fenster übernommen"
APP="$TMP/out/Build/Products/Release/IINA Pro.app"
test "$CORE" = ok || { echo "error: Kerntests nicht bestanden"; exit 1; }
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = local.iinapro.player
lipo "$APP/Contents/MacOS/IINA Pro" -verify_arch $ARCHS
lipo -archs "$APP/Contents/MacOS/IINA Pro"
plutil -p "$APP/Contents/Info.plist" | grep -i icon
ls -la "$APP/Contents/Resources" | grep -iE "icns|Assets.car"
for net in ProMatte ProDepth ProFein; do ditto "$TMP/net/$net.mlmodelc" "$APP/Contents/Resources/$net.mlmodelc"; done
# One language for everything, whatever the Mac speaks. Otherwise half of the menus would be translated and the other half not.
find "$APP/Contents" -type d -name "*.lproj" ! -name en.lproj ! -name Base.lproj -prune -exec rm -rf {} +
/usr/libexec/PlistBuddy -c 'Delete :CFBundleDevelopmentRegion' "$APP/Contents/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Add :CFBundleDevelopmentRegion string en' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :CFBundleLocalizations' "$APP/Contents/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Add :CFBundleLocalizations array' -c 'Add :CFBundleLocalizations:0 string en' "$APP/Contents/Info.plist"
echo "OK: Sprachen $(find "$APP/Contents" -type d -name "*.lproj" -exec basename {} \; | sort | uniq -c | tr '\n' ' ')"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
mkdir "$TMP/image"
ditto "$APP" "$TMP/image/IINA Pro.app"
ln -s /Applications "$TMP/image/Applications"
hdiutil create -volname "IINA Pro $V${T/-/ }" -srcfolder "$TMP/image" -format UDZO "$ROOT/IINA-Pro-$V$T.dmg"
hdiutil verify "$ROOT/IINA-Pro-$V$T.dmg"
shasum -a 256 "$ROOT/IINA-Pro-$V$T.dmg"
