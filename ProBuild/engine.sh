# Apple's engine and mpv: which one plays what, and do both obey in the same way? Part of smoke.sh.
# Every clip has a folder of its own, so that nothing follows it.
F="$W/formate"; rm -rf "$F"; for i in formate/*.*; do B=$(basename "$i"); [ "$B" = mpv.json ] || { mkdir -p "$F/$B"; cp "$i" "$F/$B/$B"; }; done
clip() { echo "$F/$1/$1"; }
defaults write $ID enableAdvancedSettings -bool true; defaults write $ID enableLogging -bool true
logs() { cat "$HOME/Library/Logs/$ID"/*/iina.log 2>/dev/null; }
mark() { MARK=$(logs | wc -l); }
since() { logs | tail -n +$((MARK+1)); }
said() { since | grep -o "Apple plays this file\|Apple goes on\|mpv plays this file.*\|mpv takes over.*" | sed 's/ plays this file//' | tr '\n' ';'; }
# The whole log of the app, to be read later.
story() { echo "@@LOG $1"; logs | xz -9e | base64 -b 4000; echo "@@END"; }
# How long every round of a loop took, by the clock of the log.
rounds() { since | grep "Next round" | sed 's/ .*//' | awk -F: '{t=$1*3600+$2*60+$3; if(p) printf "%.3f ", t-p; p=t}'; }
seen() { t look "$X" "$Y" "$WW" "$HH"; }
nr() { seen | sed 's/.*F//'; }
# A copy under a new name, which the app has never seen. It remembers place, A and B for every film.
new() { mkdir -p "$F/$2"; cp "$(clip $1)" "$F/$2/$2"; echo "$F/$2/$2"; }
opened() { mark; local n i; n=$(basename "$1" | sed 's/\.[^.]*$//'); open -a "$APP" "$@"; for i in $(seq 1 24); do sleep 0.2; t win "$n" | grep -q . && break; done; box "$n" >/dev/null; }
closed() { type_ w "command down" 0.5; local L; L=$(t win | awk '$3>200' | head -2); [ -z "$L" ] || { sleep 1; L=$(t win | awk '$3>200' | head -2); [ -z "$L" ] || { echo "noch offen: $L"; type_ w "command down" 0.8; }; }; }

full() {
  echo "== Engine: Vollbild"
  # The film makes room for the bar. On some test machines the Dock never hides, so it is switched off.
  launchctl bootout "gui/$(id -u)/com.apple.Dock.agent" 2>&1; sleep 2; pgrep -x Dock >/dev/null && echo "Dock läuft noch"
  defaults write $ID useLegacyFullScreen -bool true
  opened "$(new lang.mp4 voll.mp4)"; box voll; OLD="$X $Y $WW $HH"; type_ f "control down, command down" 2.5; t move 700 400; sleep 3; shot engine-voll 700; SH=$(t win voll | awk '{print $4}'); t move 760 $((SH-14)); sleep 1.4; shot engine-voll-leiste 1100
  t move 760 $((SH-30)); sleep 0.7; shot engine-voll-tropfen 1100; t move 700 300; sleep 1.8; shot engine-voll-ohne 700; type_ f "control down, command down" 2.5; box voll; want "Fenster nach dem Vollbild" "$X $Y $WW $HH" "$OLD"; closed
  # The same with mpv, for comparison
  opened "$(new h264.mkv vollmpv.mkv)"; type_ f "control down, command down" 2.5; t move 760 $((SH-14)); sleep 1.4; shot engine-voll-mpv 1100; type_ f "control down, command down" 2.5; closed; fresh; defaults delete $ID useLegacyFullScreen
}
# Questions of the system about default apps would take the keyboard away.
(while sleep 3; do killall CoreServicesUIAgent; done) >/dev/null 2>&1 &
case "$TITLE" in *"[voll]"*) full; return 0;; *"[original]"*) . ./control.sh; return 0;; *"[neu]"*) . ./neu.sh; return 0;; *"[effekte]"*) . ./effekte.sh; return 0;; esac

echo "== Engine: Formate"
# Not an empty start: the last session could come back in full screen, and some test machines never get out of that.
opened "$(new lang.mp4 start.mp4)"; sleep 3; closed
while read -r NAME WANT <&3; do
  opened "$(clip $NAME)"; sleep 0.7; A=$(seen); sleep 0.6; B=$(seen); S=$(said); echo "$NAME: $S ${WW}x$HH $A / $B"
  case "$S" in $WANT*) good "$NAME: $WANT";; *) bad "$NAME: $S statt $WANT";; esac
  [ "$NAME" = untertitel.mp4 ] && part engine-untertitel "$X,$Y,$WW,$HH" 200
  if [ "$NAME" != gedreht.mp4 ]; then [[ "$A" == BILD* && "$B" == BILD* ]] && [ "${A##*F}" != "${B##*F}" ] && good "$NAME: Bild läuft" || bad "$NAME: Bild $A / $B"; else part engine-gedreht "$X,$Y,$WW,$HH" 200; fi
  closed; BAD=$(since | grep -c "\[e\]\|deadlock"); [ "$BAD" = 0 ] || since | grep "\[e\]" | head -5 | cut -c1-250
done 3<<'L'
h264.mp4 Apple
stumm.mp4 Apple
hvc1.mp4 Apple
hev1.mp4 mpv
hev1-stumm.mp4 mpv
dts.mp4 mpv
aac-und-dts.mp4 mpv
zwei-ton.mp4 Apple
mjpeg.avi Apple
xvid.avi mpv
divx.avi mpv
h264.ts Apple
mp2-ton.ts mpv
hevc.ts mpv
ac3.m2ts Apple
truehd.mp4 mpv
high10.mp4
h264.mkv mpv
vp9.webm mpv
wmv.wmv mpv
mpeg2.mpg mpv
dvd.vob Apple
av1.mp4
vp9.mp4
prores.mov Apple
gedreht.mp4 Apple
falsche-endung.avi
ist-mkv.mp4 mpv
kapitel.mp4 Apple
untertitel.mp4 Apple
asp.mp4 Apple;mpv
L
fresh; story formate

echo "== Engine: Bedienung"
opened "$(new lang.mp4 pause.mp4)"; place 300 200 640 360; box pause >/dev/null; home
key 49 "" 0.6; A=$(nr); sleep 0.7; B=$(nr); want "Leertaste hält an" "$A" "$B"; warm "Apple in Pause"
key 124 "option down" 0.5; B=$(nr); key 124 "option down" 0.5; C=$(nr); want "ein Bild vor" "$C" "$((B+1))"; key 123 "option down" 0.5; key 123 "option down" 0.5; C=$(nr); want "zwei Bilder zurück" "$C" "$((B-1))"
key 49 "" 0.7; D=$(nr); [ "$D" != "$C" ] && good "Leertaste spielt weiter" || bad "Leertaste spielt weiter ($C $D)"
sleep 9; want "bleibt am letzten Bild stehen" "$(nr)" 249; key 49 "" 0.5; D=$(nr); [ "$D" -lt 40 ] && good "beginnt von vorn ($D)" || bad "beginnt von vorn ($D)"; closed
# A and B with the key L, then the loop for a while
opened "$(new lang.mp4 schleife.mp4)"; place 300 200 640 360; box schleife >/dev/null; type_ l "" 0.1; A=$(nr); sleep 0.5; type_ l "" 0.1; LOW=999; HIGH=0; for i in $(seq 1 14); do N=$(nr); [ "$N" -lt "$LOW" ] && LOW=$N; [ "$N" -gt "$HIGH" ] && HIGH=$N; sleep 0.12; done; low; shot engine-ab 700; echo "Schleife: Bilder $LOW bis $HIGH, Anfang bei $A, $(since | sed -n 's/.*itself: \(ab-loop-[ab]=[0-9.]*\)$/\1/p' | tr '\n' ' ')Runden: $(rounds)"
[ $((HIGH-LOW)) -lt 45 ] && [ "$LOW" -ge $((A-12)) ] && good "A-B-Schleife" || bad "A-B-Schleife $LOW $HIGH ($A)"
type_ e "command down" 4; ls "$K" | grep schleife | tr '\n' ' '; key 53; type_ l "" 0.3; sleep 9.5; want "Schleife ist aus" "$(nr)" 249; closed
# The loop on and off again and again, at any moment. The film must never stand still.
opened "$(new lang.mp4 oft.mp4)"; place 300 200 640 360; box oft >/dev/null; type_ L "command down, shift down" 0.1; STILL=0
for k in $(seq 1 14); do type_ l "" 0.05; type_ l "" "0.$((RANDOM%9))"; type_ l "" 0.1; A=$(nr); sleep 0.25; B=$(nr); [ "$A" = "$B" ] && { sleep 0.3; [ "$(nr)" = "$A" ] && { STILL=$((STILL+1)); echo "steht bei $A in Runde $k"; key 49 "" 0.3; }; }; done; want "Schleife oft an und aus, nie stehen geblieben" "$STILL" 0; type_ L "command down, shift down" 0.2; closed
# Twice as fast, back to normal; the whole file again and again
opened "$(new lang.mp4 tempo.mp4)"; place 300 200 640 360; box tempo >/dev/null; type_ "]" "command down" 0.2; A=$(nr); sleep 0.5; B=$(nr); echo "doppeltes Tempo: $((B-A)) Bilder in etwa 0.6 s"; type_ "\\\\" "command down" 0.3; closed
opened "$(new h264.mp4 runde.mp4)"; type_ L "command down, shift down" 0.3; sleep 15; A=$(nr); sleep 0.5; B=$(nr); R=$(rounds); echo "Datei wiederholen: Bilder $A und $B, Runden von 4.02 s: $R"
[ "$A" != "$B" ] && [ -n "$R" ] && good "Datei wiederholen" || bad "Datei wiederholen ($A $B $R)"; awk '{for(i=1;i<=NF;i++) if($i>4.12) x=1} END{exit x}' <<< "$R" && good "ohne Lücke" || bad "Lücke in der Schleife"; type_ L "command down, shift down" 0.3; closed
# What only mpv has: later sound. Then back again.
opened "$(new lang.mp4 wechsel.mp4)"; place 300 200 640 360; box wechsel >/dev/null; key 49 "" 0.4; A=$(nr); mark; type_ "(" "" 1.5; B=$(seen); echo "Tonversatz: $(said) Bild $A, danach $B"; want "mpv zeigt dasselbe Bild" "${B##*F}" "$A"; shot engine-mpv 700; type_ "_" "" 1.5; B=$(seen); echo "Tonversatz aus: $(said) $B"; B=${B##*F}; [ $((B-A)) -le 1 ] && [ $((A-B)) -le 1 ] && good "Apple zeigt dasselbe Bild" || bad "Apple zeigt dasselbe Bild (ist: $B, soll: $A)"
# Direction and shape, only by moving the picture
menu_() { ev "click menu item \"$2\" of menu 1 of menu item \"$1\" of menu 1 of menu bar item \"Video\" of menu bar 1"; sleep 1.2; }
menu_ Rotation "90°"; box wechsel; part engine-90 "$X,$Y,$WW,$HH" 260; menu_ Rotation "0°"; menu_ Flip "Horizontal (Mirror)"; box wechsel; echo "gespiegelt: $(seen)"; part engine-spiegel "$X,$Y,$WW,$HH" 260; menu_ Flip "Horizontal (Mirror)"
menu_ Crop "4:3"; box wechsel; part engine-43 "$X,$Y,$WW,$HH" 260; menu_ Crop None; menu_ "Aspect Ratio" "4:3"; box wechsel; part engine-form "$X,$Y,$WW,$HH" 260; menu_ "Aspect Ratio" Default; box wechsel; echo "wieder normal: $(seen), $(said)"
type_ s "command down" 2.5; P=$(ls -t "$HOME/Pictures/Screenshots/"* | head -1); echo "Foto: $P $(sips -g pixelWidth -g pixelHeight "$P" | tail -2 | tr '\n' ' ') $(t look "$P")"
ev 'click menu item "Inspector" of menu 1 of menu bar item "Window" of menu bar 1'; sleep 2; shot engine-info 900; type_ w "command down" 0.5; closed
# Where it was closed it goes on
opened "$(clip hvc1.mp4)"; place 300 200 640 360; box hvc1 >/dev/null; sleep 0.8; key 49 "" 0.5; A=$(nr); closed; sleep 1; opened "$(clip hvc1.mp4)"; sleep 0.2; B=$(nr); echo "gemerkt $A, wieder da $B"; [ "$B" -ge $((A-2)) ] && [ "$B" -le $((A+60)) ] && good "geht an der alten Stelle weiter" || bad "alte Stelle $A $B"; closed
# The same when the app quits, and when another film takes its window
near() { echo "$1: $2, wieder da $3"; [ "$3" -ge $(($2-3)) ] && [ "$3" -le $(($2+60)) ] && good "$1" || bad "$1 ($2, $3)"; }
C=$(new lang.mp4 ende.mp4); opened "$C"; place 300 200 640 360; key 124 "" 0.5; key 49 "" 0.5; box ende >/dev/null; A=$(nr); fresh; opened "$C"; sleep 0.2; near "Stelle nach dem Beenden" "$A" "$(nr)"; closed
defaults write $ID alwaysOpenInNewWindow -bool false; fresh; open -a "$APP"; sleep 4
C=$(new lang.mp4 selbes.mp4); opened "$C"; place 300 200 640 360; key 124 "" 0.5; key 49 "" 0.5; box selbes >/dev/null; A=$(nr); opened "$(new h264.mp4 anderes.mp4)"; sleep 0.6; echo "im selben Fenster: $(said) $(seen)"; opened "$C"; sleep 0.2; near "Stelle nach einem anderen Film im selben Fenster" "$A" "$(nr)"; closed
defaults delete $ID alwaysOpenInNewWindow; fresh
# Louder than 100 %
defaults write $ID maxVolume -int 200; defaults write $ID softVolume -int 180; opened "$(new lang.mp4 laut.mp4)"; sleep 1; A=$(nr); sleep 0.5; B=$(nr); [ "$A" != "$B" ] && good "über 100 % laut ($(said))" || bad "über 100 % laut ($A $B)"; closed; fresh; defaults delete $ID maxVolume; defaults delete $ID softVolume
# Only sound
for i in ton.mp3 ton.m4a ton.flac; do opened "$(clip $i)"; sleep 1.2; echo "$i: $(said) Fenster ${WW}x$HH $(seen)"; [[ "$(said)" == Apple* ]] && good "$i: Apple" || bad "$i: $(said)"; [ "$i" = ton.mp3 ] && shot engine-ton 700; closed; done
# One list with both engines
opened "$(clip h264.mp4)" "$(clip h264.mkv)" "$(clip xvid.avi)" "$(clip hvc1.mp4)" "$(clip vp9.webm)" "$(clip hev1.mp4)" "$(clip h264.ts)" "$(clip ton.mp3)" "$(clip mjpeg.avi)"; NAMES=""; for i in $(seq 1 48); do L=$(t win | awk '$3>200{print;exit}'); read -r X Y WW HH LAYER N <<< "$L"; S=$(seen); NAMES="$NAMES $N:${S/ /:}"; sleep 0.6; done; echo "Liste: $(said)"; echo "$NAMES" | tr ' ' '\n' | awk -F: 'NF{if($1!=l){printf "\n%s ",$1;l=$1}printf "%s%s ",($2=="BILD"?"":$2" "),$3}'; echo
want "Engines in der Liste" "$(said | sed 's/([^)]*)//g;s/: [^;]*//g')" "Apple;mpv;mpv;Apple;mpv;mpv;Apple;Apple;Apple;"; closed
# Picture in picture, quick change
opened "$(new lang.mp4 klein.mp4)"; place 300 200 640 360; type_ p "control down, command down" 2.5; shot engine-pip 900; type_ p "control down, command down" 2.5; box klein; echo "nach Bild in Bild: $(seen)"; closed
opened "$(clip h264.mp4)" "$(clip hvc1.mp4)" "$(clip h264.mkv)" "$(clip stumm.mp4)"; for i in 1 2 3 4 5 6 7 8 9; do key 124 "command down" 0.12; done; sleep 1.5; L=$(t win | awk '$3>200{print;exit}'); read -r X Y WW HH LAYER N <<< "$L"; echo "nach schnellem Blättern: $N $(seen) $(said)"; closed
fresh; logs | grep -i "\[e\]\|error" | grep -v "Cannot find\|ytdl" | sort | uniq -c | sort -rn | head -12; story bedienung

full
# The newest things have a run of their own ([engine] [neu]), together they would take too long for one machine.
case "$TITLE" in *"[alles]"*) . ./neu.sh;; esac

echo "== Engine: Vergleich mit QuickTime"
defaults write $ID pauseWhenOpen -bool true; rm -rf "$HOME/Library/Application Support/$ID/watch_later"
for N in farben hdr-pq hdr-hlg h264; do
  C=$(new $N.mp4 v-$N.mp4)
  mark; open -a "$APP" "$C"; sleep 4; t move 30 700; sleep 2.5; echo "$N: $(said) $(t photo "IINA Pro" "$OUT/v-$N-pro.png")"; closed; fresh
  open -a "QuickTime Player" "$C"; sleep 6; [ "$N" = farben ] && { shot v-qt-start 900; t wins "QuickTime Player"; }; t move 30 700; lim 10 osascript -e 'tell application "QuickTime Player" to set current time of document 1 to 0' 2>&1; sleep 3; echo "   QuickTime $(t photo "QuickTime Player" "$OUT/v-$N-qt.png")"; lim 10 osascript -e 'tell application "QuickTime Player" to close every document' 2>&1; sleep 1
  defaults write $ID ProOnlyMpv -bool true; open -a "$APP" "$C"; sleep 4; t move 30 700; sleep 2.5; t photo "IINA Pro" "$OUT/v-$N-mpv.png" >/dev/null; closed; fresh; defaults delete $ID ProOnlyMpv
  t film "$C" 7 & sleep 4; t photo tool "$OUT/v-$N-av.png" >/dev/null; wait $!
  echo "   Apple gegen AVPlayerView: $(t compare "$OUT/v-$N-pro.png" "$OUT/v-$N-av.png")"; echo "   mpv gegen AVPlayerView:   $(t compare "$OUT/v-$N-mpv.png" "$OUT/v-$N-av.png")"
  echo "   Apple gegen QuickTime: $(t compare "$OUT/v-$N-pro.png" "$OUT/v-$N-qt.png")"; echo "   mpv gegen QuickTime:   $(t compare "$OUT/v-$N-mpv.png" "$OUT/v-$N-qt.png")"
  for K_ in pro qt av mpv; do echo "   $K_ $(t colours "$OUT/v-$N-$K_.png")"; pic "v-$N-$K_" 520; done
done
pkill -x "QuickTime Player"; defaults delete $ID pauseWhenOpen; defaults write $ID enableLogging -bool false; defaults write $ID enableAdvancedSettings -bool false
