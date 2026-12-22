#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
  git clone --branch v1.4.1 --depth 1 https://github.com/iina/iina.git "$TMP/iina"
  test "$(git -C "$TMP/iina" rev-parse HEAD)" = 1b144c5cf3aa29f84819da3a80b21ac0ccee6e75
git -C "$TMP/iina" submodule update --init --recursive
cd "$TMP/iina"
git apply --check "$ROOT/IINA-Pro-06.patch"
git apply "$ROOT/IINA-Pro-06.patch"
cp "$ROOT"/Sources/*.swift iina/
python3 "$ROOT/verify.py" .
xcrun clang -std=c11 -Wall -Werror -Iiina "$ROOT/test_logic.c" -o "$TMP/check-pro"
"$TMP/check-pro"
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos12.0" "$ROOT/Sources/ProCore.swift" "$ROOT/test_core.swift" -o "$TMP/check-core"
"$TMP/check-core" "$ROOT/testmedia"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    sips -Z "$((size * scale))" "$ROOT/Midnight-Blue.png" --out "iina/Assets.xcassets/AppIcon.appiconset/icon_${size}x${size}${suffix}.png"
  done
done
xcrun swiftc -frontend -parse iina/{PlaylistViewController,MenuController,MainMenuActions,MainWindow,MainWindowController,PlayerCore,AutoFileMatcher,MPVController,PlayerWindowController,AppDelegate,Preference,ProCore,ProPromptUI,ProGallery}.swift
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
xcodebuild -project iina.xcodeproj -scheme iina -configuration Release -derivedDataPath "$TMP/out" MARKETING_VERSION=1.1 MACOSX_DEPLOYMENT_TARGET=12.0 CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
APP="$TMP/out/Build/Products/Release/IINA Pro.app"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = local.iinapro.player
lipo "$APP/Contents/MacOS/IINA Pro" -verify_arch arm64 x86_64
lipo -archs "$APP/Contents/MacOS/IINA Pro"
# Finder extension, built next to the Xcode project and embedded before signing.
EXT="$APP/Contents/PlugIns/IINA Pro Finder.appex"
mkdir -p "$EXT/Contents/MacOS"
cp "$ROOT/Finder/Info.plist" "$EXT/Contents/Info.plist"
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -parse-as-library -application-extension -module-name IINAProFinder -target "$arch-apple-macos12.0" \
    -framework Cocoa -framework FinderSync -Xlinker -e -Xlinker _NSExtensionMain "$ROOT/Finder/ProFinder.swift" -o "$TMP/finder-$arch"
done
lipo -create "$TMP/finder-arm64" "$TMP/finder-x86_64" -output "$EXT/Contents/MacOS/IINA Pro Finder"
codesign --force --deep --sign - "$APP"
codesign --force --sign - --entitlements "$ROOT/Finder/Finder.entitlements" "$EXT"
codesign --force --sign - "$APP"
codesign -d --entitlements - "$EXT" 2>&1 | grep -q app-sandbox
codesign --verify --deep --strict "$APP"
mkdir "$TMP/image"
ditto "$APP" "$TMP/image/IINA Pro.app"
ln -s /Applications "$TMP/image/Applications"
hdiutil create -volname 'IINA Pro 1.1' -srcfolder "$TMP/image" -format UDZO "$ROOT/IINA-Pro-1.1.dmg"
hdiutil verify "$ROOT/IINA-Pro-1.1.dmg"
shasum -a 256 "$ROOT/IINA-Pro-1.1.dmg"
