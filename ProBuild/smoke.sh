#!/bin/bash
# Opens the finished app on the build machine, uses the new features and prints small pictures into the log.
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
W="$HOME/IINATest"; rm -rf "$W"; mkdir -p "$W"; cp testmedia/* "$W/"
xcrun swiftc smoke_tool.swift -o /tmp/tool 2>/dev/null
hdiutil attach -nobrowse -mountpoint /tmp/pro IINA-Pro-1.1.dmg >/dev/null
ditto "/tmp/pro/IINA Pro.app" "/Applications/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null
APP="/Applications/IINA Pro.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
sleep 2
shot() { screencapture -x "$OUT/$1.png"; pgrep -x "IINA Pro" >/dev/null && echo "shot $1 alive" || echo "shot $1 APP NOT RUNNING"
  sips -s format jpeg -s formatOptions 55 -Z 1280 "$OUT/$1.png" --out "$OUT/$1.jpg" >/dev/null
  echo "@@IMG $1"; base64 -b 4000 -i "$OUT/$1.jpg"; echo "@@END"; }
ev() { osascript -e "tell application \"System Events\" to tell process \"IINA Pro\" to $1" || echo "failed: $1"; }
wins() { osascript -e 'tell application "System Events" to tell process "IINA Pro" to get {name, position, size} of every window'; }
pick() { sleep 2; ev 'keystroke "g" using {command down, shift down}'; sleep 2; ev "keystroke \"$1\""; sleep 1; ev 'key code 36'; sleep 2; ev 'key code 36'; sleep 3; }
pro() { ev "click menu item \"$1\" of menu 1 of menu bar item 13 of menu bar 1"; }
open "iinapro://prompt?path=$W/muster.mp4"; sleep 9
osascript -e 'tell application "System Events" to tell process "IINA Pro" to click button 1 of window "Highlights"' 2>&1; sleep 1
open "iinapro://prompt?path=$W/muster.mp4"; sleep 2; wins
osascript -e 'tell application "System Events" to tell process "IINA Pro" to get {name, position} of every button of window "Prompt · muster.mp4"'
printf 'Die Person aus image1 geht durch den Raum, Bewegung wie in video1.\nWeiches Licht am Morgen.' | pbcopy
ev 'keystroke "v" using command down'; sleep 1
ev 'click (first button of window "Prompt · muster.mp4" whose name is "Hinzufügen …")'; pick "$W/bild.png"
ev 'click (first button of window "Prompt · muster.mp4" whose name is "Hinzufügen …")'; pick "$W/bild2.png"
ev 'click (last button of window "Prompt · muster.mp4" whose name is "Hinzufügen …")'; pick "$W/one.mp4"
shot 1-prompt; ls -la "$HOME/Library/Application Support/local.iinapro.player/Prompts/blobs"
/tmp/tool drag 712 207 900 207; sleep 2; shot 1b-reordered
/tmp/tool drag 712 207 200 800; sleep 4; ls "$HOME/Desktop"; for f in "$HOME/Desktop/image1.png"; do cmp "$f" "$W/bild2.png" && echo "REORDER+DRAG OK"; done
/tmp/tool click 712 207; sleep 2; shot 1c-peek; ev 'keystroke "w" using command down'; sleep 1
ev 'keystroke "w" using command down'; sleep 1
/tmp/tool service "$W/one.mp4"; sleep 2
printf 'Die Person aus image1 geht durch den Garten, Bewegung wie in video1.\nHartes Licht am Morgen.' | pbcopy
ev 'keystroke "v" using command down'; sleep 2; ev 'keystroke "w" using command down'; sleep 1
open "iinapro://prompt?path=$W/ton.wav"; sleep 2; shot 2-audio; ev 'keystroke "w" using command down'; sleep 1
open -a "$APP" "$W/muster.mp4"; sleep 6; wins
osascript -e 'tell application "System Events" to tell process "IINA Pro" to click button 1 of window "Highlights"' 2>/dev/null
ev 'keystroke "l"'; sleep 2; ev 'keystroke "l"'; sleep 1; shot 3-loop
ev 'keystroke "e" using command down'; sleep 5; shot 4-export; ls "$HOME/Desktop"
pro "Prompts vergleichen …"; sleep 2; shot 5-compare; ev 'keystroke "w" using command down'; sleep 1
ev 'keystroke "g" using command down'; sleep 5; wins
P=$(osascript -e 'tell application "System Events" to tell process "IINA Pro" to get position of window "Galerie · IINATest"' | tr -d ' '); X=${P%,*}; Y=${P#*,}
ev 'click (first checkbox of window "Galerie · IINATest")' ; sleep 1
/tmp/tool click $((X+180)) $((Y+200)); sleep 1; /tmp/tool click $((X+500)) $((Y+200)); sleep 1; /tmp/tool click $((X+800)) $((Y+200)); sleep 2; shot 6-join
ev 'click button "Verbinden" of window "Galerie · IINATest"'; sleep 8; shot 7-joined; ls "$HOME/Desktop"
osascript -e 'tell application "IINA Pro" to quit'; sleep 3; pgrep -x "IINA Pro" && echo "still running"
osascript -e "tell application \"Finder\"" -e "activate" -e "open (POSIX file \"$W\" as alias)" -e "set current view of front window to list view" -e "set bounds of front window to {40, 60, 840, 560}" -e "end tell"; sleep 4
/tmp/tool click 330 172; sleep 1; /tmp/tool right 330 172; sleep 4; shot 8-finder
cp "$HOME/Library/Logs/DiagnosticReports/"*IINA* "$OUT/" 2>/dev/null && echo "CRASH REPORT"
exit 0
