#!/bin/bash
set -euo pipefail
# The number of the app. The disk image gets its name from it too. Something big: 1.3 to 1.4, something small: 1.3 to 1.3.1.
V=1.4
cd "$(dirname "$0")"
ROOT="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
  git clone --branch v1.4.1 --depth 1 https://github.com/iina/iina.git "$TMP/iina"
  test "$(git -C "$TMP/iina" rev-parse HEAD)" = 1b144c5cf3aa29f84819da3a80b21ac0ccee6e75
git -C "$TMP/iina" submodule update --init --recursive
cd "$TMP/iina"
git apply --check "$ROOT/IINA-Pro-12.patch"
git apply "$ROOT/IINA-Pro-12.patch"
cp "$ROOT"/Sources/*.{swift,c,h} iina/
cp -R "$ROOT/IconPro.icon" iina/
cp -R "$ROOT/Assets/ProGlasDunkel.imageset" iina/Assets.xcassets/
python3 "$ROOT/verify.py" .
xcrun clang -std=c11 -Wall -Werror -Iiina "$ROOT/test_logic.c" -o "$TMP/check-pro"
"$TMP/check-pro"
python3 "$ROOT/testpages.py" "$ROOT/testmedia" "$TMP/pages"
CORE=ok
{ xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos12.0" "$ROOT/Sources/ProCore.swift" "$ROOT/Sources/ProFormat.swift" "$ROOT/Sources/ProMovies.swift" "$ROOT/test_core.swift" -o "$TMP/check-core" &&
  "$TMP/check-core" "$ROOT/testmedia" "$TMP/pages" "$ROOT/formate" "$ROOT/raster"; } || CORE=failed
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    sips -Z "$((size * scale))" "$ROOT/Icon-voll.png" --out "iina/Assets.xcassets/AppIcon.appiconset/icon_${size}x${size}${suffix}.png"
  done
done
xcrun swiftc -frontend -parse iina/{PlaylistViewController,MenuController,MainMenuActions,MainWindow,MainWindowController,PlayerCore,AutoFileMatcher,MPVController,PlayerWindowController,AppDelegate,Preference,ProCore,ProPromptUI,ProGallery,ProBar,ProImages,ProSettings,ProFormat,ProEngine,ProMovies,ProCrop}.swift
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
find "$SOURCE" -name youtube-dl -type f -exec cp {} deps/executable/youtube-dl \;
hdiutil detach "$TMP/mount"
trap 'rm -rf "$TMP"' EXIT
grep -oE 'deps/lib/[^ ";]+[.]dylib' iina.xcodeproj/project.pbxproj | sort -u > "$TMP/required"
while read -r required; do
  test -f "$required" || { echo "Missing dependency: $required"; exit 1; }
done < "$TMP/required"
test -f deps/executable/youtube-dl || curl -fsSL --retry 3 https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos -o deps/executable/youtube-dl
chmod +x deps/executable/youtube-dl
ARCHS="arm64 x86_64" MORE=""
# A quick build for one kind of Mac while testing.
if [[ -n "${QUICK:-}" ]]; then ARCHS="$(uname -m)"; MORE="SWIFT_OPTIMIZATION_LEVEL=-Onone SWIFT_COMPILATION_MODE=singlefile"; fi
xcodebuild -project iina.xcodeproj -scheme iina -configuration Release -derivedDataPath "$TMP/out" MARKETING_VERSION=$V MACOSX_DEPLOYMENT_TARGET=12.0 CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO "ARCHS=$ARCHS" $MORE build
APP="$TMP/out/Build/Products/Release/IINA Pro.app"
test "$CORE" = ok || { echo "error: Kerntests nicht bestanden"; exit 1; }
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = local.iinapro.player
lipo "$APP/Contents/MacOS/IINA Pro" -verify_arch $ARCHS
lipo -archs "$APP/Contents/MacOS/IINA Pro"
plutil -p "$APP/Contents/Info.plist" | grep -i icon
ls -la "$APP/Contents/Resources" | grep -iE "icns|Assets.car"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
mkdir "$TMP/image"
ditto "$APP" "$TMP/image/IINA Pro.app"
ln -s /Applications "$TMP/image/Applications"
hdiutil create -volname "IINA Pro $V" -srcfolder "$TMP/image" -format UDZO "$ROOT/IINA-Pro-$V.dmg"
hdiutil verify "$ROOT/IINA-Pro-$V.dmg"
shasum -a 256 "$ROOT/IINA-Pro-$V.dmg"
