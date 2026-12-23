# Is a wrong picture the fault of the app or of the test machine? The same steps with IINA as its makers publish it. Part of engine.sh.
echo "== Vergleich mit IINA ohne Änderungen"
for U in https://github.com/iina/iina/releases/download/v1.4.1/IINA.v1.4.1.dmg https://dl.iina.io/IINA.v1.4.1.dmg; do curl -fsSL -m 180 -o /tmp/iina.dmg "$U" && break; echo "nicht da: $U"; done
hdiutil attach -nobrowse -mountpoint /tmp/orig /tmp/iina.dmg >/dev/null; ditto /tmp/orig/IINA.app /Applications/IINA.app; hdiutil detach /tmp/orig >/dev/null
plutil -extract CFBundleShortVersionString raw /Applications/IINA.app/Contents/Info.plist; codesign -dv /Applications/IINA.app 2>&1 | grep "Authority\|TeamIdentifier\|Identifier="
OID=com.colliderli.iina
type calm >/dev/null 2>&1 && calm /Applications/IINA.app
ev_() { lim 12 osascript -e "tell application \"System Events\" to tell process \"$P\" to $1" 2>&1 | sed 's/^/ev: /'; }
key_() { ev_ "key code $1$(with "$2")"; sleep "${3:-0.6}"; }
char() { ev_ "keystroke \"$1\"$(with "$2")"; sleep "${3:-0.6}"; }
rect() { read -r X Y WW HH _ <<< "$(t wins "$P" | awk '$3>200' | head -1)"; }
# In full screen the picture lies in the middle.
wide() { rect; local H=$((WW*9/16)); Y=$((Y+(HH-H)/2)); HH=$H; }
looks() { local s=""; for i in 1 2 3; do s="$s$(seen) | "; sleep 0.7; done; echo "$P: $1: $s"; }
# Slow machines need a while until the window is there.
await() { for i in $(seq 1 40); do rect; [ -n "$WW" ] && break; sleep 0.25; done; sleep "$1"; rect; }
foto() { [ "$ROUND" = 1 ] || return; screencapture -x "$OUT/$1.png"; pic "$1" 620; }
end_() { lim 12 osascript -e "tell application \"$P\" to quit" >/dev/null 2>&1; sleep 2; pkill -9 -x "$P" && sleep 1; }
steps() {
  P="$1"; B="$2"; I="$3"; N="$4"; echo "-- Runde $ROUND, $P"
  defaults write $I useLegacyFullScreen -bool true; defaults write $I enableAdvancedSettings -bool true; defaults write $I enableLogging -bool true; defaults write $I receiveBetaUpdate -bool false; defaults write $I SUEnableAutomaticChecks -bool false
  # At its very first start the original shows its news.
  [ "$ROUND" = 1 ] && { open -a "$B"; sleep 6; foto "$N-start"; end_; }
  C=$(new lang.mkv "$N-lang$ROUND.mkv"); open -a "$B" "$C"; await 1.5; echo "$P: Fenster $X $Y $WW $HH"; t move 30 700; looks "läuft im Fenster"
  key_ 49 "" 0.8; looks "Pause im Fenster"; foto "$N-pause"
  ev_ "set size of window 1 to {480, 270}"; sleep 1; rect; looks "Pause, Fenster anders groß ($WW x $HH)"; foto "$N-pause-anders"
  key_ 124 "option down" 0.8; looks "ein Bild weiter"
  key_ 49 "" 0.8; looks "läuft weiter"
  char f "control down, command down" 2.5; wide; echo "$P: Vollbild $X $Y $WW $HH"; looks "Vollbild läuft oder am Ende"; foto "$N-voll"
  key_ 123 "" 0.6; key_ 123 "" 0.6; looks "Vollbild, zurück"; key_ 49 "" 0.8; looks "Vollbild, Leertaste"; foto "$N-voll-pause"
  key_ 49 "" 0.5; sleep 9; looks "Vollbild, am Ende"; foto "$N-voll-ende"
  char f "control down, command down" 2.5; rect; looks "Fenster, am Ende"; char w "command down" 1; end_
}
for ROUND in 1 2 3; do steps IINA /Applications/IINA.app $OID orig; steps "IINA Pro" "$APP" $ID pro; done
grep -a -h "software renderer\|Falling back" "$HOME/Library/Logs/$OID"/*/iina.log | sort | uniq -c | head -5
# What mpv takes over in pause
P="IINA Pro"
for ROUND in 1 2 3 4 5; do
C=$(new lang.mp4 pro-wechsel$ROUND.mp4); mark; open -a "$APP" "$C"; await 1.5; key_ 49 "" 0.8; looks "Apple in Pause"; char "(" "" 1.2; echo "$(said)"; looks "mpv übernimmt in Pause"; foto pro-wechsel
ev_ "set size of window 1 to {480, 270}"; sleep 1; rect; looks "danach Fenster anders groß"; foto pro-wechsel-anders; key_ 124 "option down" 0.8; looks "danach ein Bild weiter"; key_ 49 "" 0.8; looks "danach läuft es"; char w "command down" 1; fresh
done; ROUND=1
# Can QuickTime Player show Motion JPEG here?
C=$(new mjpeg.avi q-mjpeg.avi); mark; open -a "$APP" "$C"; sleep 5; echo "Motion JPEG: $(said)"; t photo "IINA Pro" "$OUT/q-pro.png"; pic q-pro 520; fresh
open -a "QuickTime Player" "$C"; sleep 7; foto q-start; t photo "QuickTime Player" "$OUT/q-qt.png"; pic q-qt 520; t look "$OUT/q-qt.png"; lim 10 osascript -e 'tell application "QuickTime Player" to close every document' 2>&1; pkill -x "QuickTime Player"
t film "$C" 7 & sleep 4; t photo tool "$OUT/q-av.png"; wait $!; pic q-av 520; t look "$OUT/q-av.png"
for i in $ID $OID; do defaults delete $i useLegacyFullScreen; done
