#!/bin/bash
# Opens the finished app on the build machine and takes pictures of the new windows.
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
exec > >(tee "$OUT/smoke.log") 2>&1
W="$HOME/IINATest"; rm -rf "$W"; mkdir -p "$W"; cp testmedia/* "$W/"
hdiutil attach -nobrowse -mountpoint /tmp/pro IINA-Pro-1.1.dmg >/dev/null
ditto "/tmp/pro/IINA Pro.app" "/Applications/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null
APP="/Applications/IINA Pro.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
pluginkit -a "$APP/Contents/PlugIns/IINA Pro Finder.appex"; pluginkit -e use -i local.iinapro.player.finder; sleep 2
echo "--- extension"; pluginkit -m -v -i local.iinapro.player.finder
shot() { screencapture -x "$OUT/$1.png"; echo "shot $1"; pgrep -x "IINA Pro" >/dev/null && echo alive || echo "APP NOT RUNNING"; }
key() { osascript -e "tell application \"System Events\" to $1" || echo "key failed: $1"; }
open "iinapro://prompt?path=$W/muster.mp4"; sleep 9; shot 1-prompt
printf 'Die Person aus image1 geht durch den Raum, Bewegung wie in video1.\nWeiches Licht am Morgen.' | pbcopy
key 'keystroke "v" using command down'; sleep 2; shot 2-prompt-text
open "iinapro://prompt?path=$W/ton.wav"; sleep 3; shot 3-audio
key 'keystroke "w" using command down'; sleep 1
open "iinapro://prompt?path=$W/one.mp4"; sleep 2
printf 'Die Person aus image1 geht durch den Garten, Bewegung wie in video1.\nHartes Licht am Morgen.' | pbcopy
key 'keystroke "v" using command down'; sleep 2
key 'keystroke "w" using command down'; sleep 1
key 'keystroke "w" using command down'; sleep 1
echo "--- tags"; xattr -l "$W/muster.mp4" "$W/one.mp4"
open -a "$APP" "$W/muster.mp4"; sleep 6; shot 4-player
key 'keystroke "l"'; sleep 2; key 'keystroke "l"'; sleep 1
key 'keystroke "e" using command down'; sleep 5; shot 5-export; ls -la "$HOME/Desktop"
key 'keystroke "g" using command down'; sleep 5; shot 6-gallery
echo "--- menu"
osascript -e 'tell application "System Events" to tell process "IINA Pro" to click menu item "Prompts vergleichen …" of menu "IINA Pro" of menu bar item "IINA Pro" of menu bar 1' \
 || osascript -e 'tell application "System Events" to tell process "IINA Pro" to get name of every menu bar item of menu bar 1'
sleep 2; shot 7-compare
osascript -e 'tell application "System Events" to tell process "IINA Pro" to get name of every window'
ls -la "$HOME/Library/Application Support/local.iinapro.player/Prompts" "$HOME/Library/Application Support/local.iinapro.player/Prompts/records"
osascript -e 'tell application "IINA Pro" to quit'; sleep 3
pgrep -x "IINA Pro" && echo "still running"
ls -la "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null; cp "$HOME/Library/Logs/DiagnosticReports/"*IINA* "$OUT/" 2>/dev/null
exit 0
