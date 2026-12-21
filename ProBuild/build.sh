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
git apply --check "$ROOT/IINA-Pro-05.patch"
git apply "$ROOT/IINA-Pro-05.patch"
python3 "$ROOT/verify.py" .
xcrun clang -std=c11 -Wall -Werror -Iiina "$ROOT/test_logic.c" -o "$TMP/check-pro"
"$TMP/check-pro"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    sips -Z "$((size * scale))" "$ROOT/Midnight-Blue.png" --out "iina/Assets.xcassets/AppIcon.appiconset/icon_${size}x${size}${suffix}.png"
  done
done
xcrun swiftc -frontend -parse iina/{PlaylistViewController,MenuController,MainMenuActions,MainWindow,MainWindowController,PlayerCore,AutoFileMatcher,MPVController,PlayerWindowController,AppDelegate,Preference}.swift
BASE="https://iina.io/dylibs/1.4.1/universal"
mkdir -p deps/lib deps/executable
if ! curl -fsSL --retry 2 "$BASE/filelist.txt" -o "$TMP/list"; then
  BASE="https://iina.io/dylibs/universal"
  curl -fsSL --retry 2 "$BASE/filelist.txt" -o "$TMP/list"
fi
grep -oE 'deps/lib/[^ ";]+[.]dylib' iina.xcodeproj/project.pbxproj | cut -d/ -f3 | sort -u > "$TMP/required"
while read -r required; do
  grep -Fxq "$required" "$TMP/list" || { echo "Missing dependency: $required"; exit 1; }
done < "$TMP/required"
test -s "$TMP/list"
while IFS= read -r lib || [[ -n "$lib" ]]; do
  [[ -z "$lib" ]] && continue
  [[ "$lib" =~ ^[a-zA-Z0-9_+.-]+\.dylib$ ]] || exit 1
  printf '%s\n' "$lib"
done < "$TMP/list" > "$TMP/safe"
export BASE
xargs -P 6 -n 1 bash -ec 'curl -fsSL --retry 3 "$BASE/$1" -o "deps/lib/$1"' _ < "$TMP/safe"
curl -fsSL --retry 3 https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos -o deps/executable/youtube-dl
chmod +x deps/executable/youtube-dl
xcodebuild -project iina.xcodeproj -scheme iina -configuration Release -derivedDataPath "$TMP/out" MARKETING_VERSION=1.0 CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
APP="$TMP/out/Build/Products/Release/IINA Pro.app"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = local.iinapro.player
lipo -verify_arch arm64 x86_64 "$APP/Contents/MacOS/IINA Pro"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
mkdir "$TMP/image"
ditto "$APP" "$TMP/image/IINA Pro.app"
ln -s /Applications "$TMP/image/Applications"
hdiutil create -volname 'IINA Pro 1.0' -srcfolder "$TMP/image" -format UDZO "$ROOT/IINA-Pro-1.0.dmg"
hdiutil verify "$ROOT/IINA-Pro-1.0.dmg"
shasum -a 256 "$ROOT/IINA-Pro-1.0.dmg"
