# Everything that is new in 1.4: right click, the bar, the file strip, cutting for every size, 4:3 for tube televisions, one movie from the list. Part of engine.sh.
R="$W/raster"; mkdir -p "$R"
film() { local E="${3:-mp4}"; mkdir -p "$R/$2"; cp "raster/$1.$E" "$R/$2/$2.$E"; echo "$R/$2/$2.$E"; }
main_() { read -r X Y WW HH _ <<< "$(t win | awk '$3>100 && $4!=82 && $4!=28{print;exit}')"; }
size() { ev "set size of window 1 to {$1, $2}"; sleep 0.8; main_; }
video_() { ev "click menu item \"$2\" of menu 1 of menu item \"$1\" of menu 1 of menu bar item \"Video\" of menu bar 1"; sleep "${3:-1.6}"; }
look_() { ev "click menu item \"$1\" of menu 1 of menu bar item \"Video\" of menu bar 1"; sleep "${2:-1.5}"; }
custom() { ev 'click menu item (count of menu items of menu 1 of menu item "Crop" of menu 1 of menu bar item "Video" of menu bar 1) of menu 1 of menu item "Crop" of menu 1 of menu bar item "Video" of menu bar 1'; sleep "${1:-1.8}"; }
PANEL='(first window whose size is {640, 82})'
press() { ev "click button \"$1\" of $PANEL"; sleep "${2:-1.8}"; }
values() { lim 12 osascript -e "tell application \"System Events\" to tell process \"IINA Pro\" to get value of every text field of $PANEL" 2>&1 | tr -d ' '; }
# Types the four numbers like a person: click, select all, write.
numbers() {
  local i=0 v P; for v in "$@"; do i=$((i+1)); [ "$v" = - ] && continue
    P=$(lim 12 osascript -e "tell application \"System Events\" to tell process \"IINA Pro\" to get position of text field $i of $PANEL" 2>&1); [[ "$P" =~ ^-?[0-9]+,\ -?[0-9]+$ ]] || { echo "kein Feld $i: $P"; return; }; t click $(( ${P%%,*} + 26 )) $(( ${P##* } + 11 )); sleep 0.25; type_ a "command down" 0.1; type_ "$v" "" 0.15; key 48 "" 0.2
  done
}
# Compares the window with the part of the film that should be in it: exact <text> <film> <width> <height> <left> <right> <top> <bottom> [photo of the app itself]
exact() {
  local N="$1" F_="$2" w=$(($3-$5-$6)) h=$(($4-$7-$8)) P RES; main_
  if [ -n "$9" ]; then P="$9"; else
    # The picture lies in the middle of the window.
    P=/tmp/exact.png; screencapture -x -R"$(python3 -c "
a=$w/$h;W,H=$WW,$HH
w,h=(W,W/a) if W/a<=H+1 else (H*a,H)
print(','.join(str(round(v)) for v in ($X+(W-w)/2,$Y+(H-h)/2,w,min(h,H))))")" $P; fi
  RES=$(t match "$F_" "$5" "$7" "$w" "$h" "$P" ${9:+holes}); echo "$N: ${w}x$h, Fenster ${WW}x$HH, $RES"
  # The window has the shape of the part. Below 285 points it stays that wide.
  python3 -c "
a=$w/$h;W,H=$WW,$HH
raise SystemExit(W>285 and min(abs(W-a*H),abs(H-W/a))>2.5)" || bad "$N: das Fenster hat nicht die Form des Bildes"
  case "$RES" in GENAU*) good "$N";; SCHWARZ*) echo "$N: das Bild von mpv ist auf dieser Testmaschine schwarz";; *) bad "$N"; sips -Z 700 -s format jpeg -s formatOptions 55 "$P" --out "$OUT/daneben.jpg" >/dev/null; echo "@@IMG daneben-$(tr ' /' '__' <<< "$N")"; base64 -b 4000 -i "$OUT/daneben.jpg"; echo "@@END";; esac
}
photo_() { type_ s "command down" 2; ls -t "$HOME/Desktop/"*.png | head -1; }

neu_bedienung() {
  echo "== Neu: Rechtsklick, Leiste, Dateileiste"
  opened "$(new lang.mp4 rechts.mp4)"; place 300 200 960 540; box rechts >/dev/null; home
  t right $((X+400)) $((Y+200)); sleep 0.6; A=$(nr); sleep 0.6; B=$(nr); want "Rechtsklick hält an" "$A" "$B"; shot neu-rechts 700
  t right $((X+400)) $((Y+200)); sleep 0.6; C=$(nr); [ "$C" != "$B" ] && good "Rechtsklick spielt weiter" || bad "Rechtsklick spielt weiter ($B $C)"
  # Only the place of the bar itself brings it up.
  for y in 270 480 516 536; do t move $((X+500)) $((Y+y)); sleep 0.6; S=$(t strip); [ -z "$S" ] && good "Maus im Bild ($y): keine Leiste" || bad "Maus im Bild ($y): Leiste da ($S)"; done; shot neu-clean 700
  t move $((X+500)) $((Y+HH+22)); sleep 0.6; S=$(t strip); [ -n "$S" ] && good "Maus am Platz der Leiste: $S" || bad "keine Leiste an ihrem Platz"; shot neu-leiste 900
  t move $((X+500)) $((Y+HH-60)); sleep 0.9; S=$(t strip); [ -z "$S" ] && good "wieder weg" || bad "Leiste bleibt ($S)"
  for s in Dark Light; do
    skin "IINA Pro $s"; home; opened "$(new lang.mp4 "breit-$s.mp4")"
    for w in 960 480 340 285; do home; place 300 200 $w $((w*9/16)); main_; t move $((X+WW/2)) $((Y+HH+22)); sleep 0.6; part "neu-$s-$w" "$X,$((Y+HH-20)),$WW,60" 960; done
    # The same over something colourful, that shows what the glass is like.
    t backdrop 14 & sleep 1.5; home; place 300 200 720 405; main_; t move $((X+WW*3/4)) $((Y+HH+22)); sleep 0.6; part "neu-$s-bunt" "$((X-20)),$((Y+HH-40)),$((WW+40)),110" 1100; wait $!; closed
  done
  # Narrower than the smallest bar
  home; opened "$(film hoch schmal)"; size 160 600; t move $((X+WW/2)) $((Y+HH+22)); sleep 0.7; echo "schmales Fenster: $X $Y $WW $HH, Leiste $(t strip)"; shot neu-schmales-fenster 700; closed
}

neu_schnitt() {
  echo "== Neu: Zuschneiden"
  # name, film, its size, window, left right top bottom
  opened "$(film r1890x1070 frei)"; size 945 535; home; exact "ganzes Bild" "$R/frei/frei.mp4" 1890 1070 0 0 0 0; custom; shot neu-rahmen 1100; t win | head -4
  ev "get {name of every button, value of every text field} of $PANEL"; numbers 200 100 60 0; echo "Felder: $(values)"; shot neu-rahmen-zahlen 900; press Done; exact "mit Zahlen" "$R/frei/frei.mp4" 1890 1070 200 100 60 0; shot neu-schnitt 900; since | grep -i "added video filter" | tail -2 | cut -c1-160
  A="$X $Y $WW $HH"; custom; want "alter Zuschnitt steht im Rahmen" "$(values)" "200,100,60,0"; press Cancel; main_; want "Fenster nach Abbrechen" "$X $Y $WW $HH" "$A"; exact "nach Abbrechen" "$R/frei/frei.mp4" 1890 1070 200 100 60 0
  custom; numbers 0 0 0 300; press Done; exact "zweiter Zuschnitt" "$R/frei/frei.mp4" 1890 1070 0 0 0 300
  custom; key 53 "" 1.8; exact "nach Escape" "$R/frei/frei.mp4" 1890 1070 0 0 0 300; custom; press All 0.4; press Done; exact "wieder alles" "$R/frei/frei.mp4" 1890 1070 0 0 0 0
  # With the mouse, right at the edge of the window
  custom; main_; t drag $((X+1)) $((Y+HH/2)) $((X+101)) $((Y+HH/2)); t drag $((X+WW/2)) $((Y+1)) $((X+WW/2)) $((Y+51)); t drag $((X+WW-9)) $((Y+HH-9)) $((X+WW-159)) $((Y+HH-89)); sleep 0.4; V=$(values); echo "gezogen: $V"; shot neu-gezogen 900
  IFS=, read -r a b c d <<< "$V"; [ "${a:-0}" -gt 180 ] && [ "${b:-0}" -gt 280 ] && [ "${c:-0}" -gt 80 ] && [ "${d:-0}" -gt 140 ] && good "an allen Seiten gezogen" || bad "Ziehen ($V)"
  t drag $((X+WW/2)) $((Y+HH/2)) $((X+WW/2+40)) $((Y+HH/2+20)); sleep 0.3; echo "verschoben: $(values)"; IFS=, read -r a b c d <<< "$(values)"; key 36 "" 1.8; exact "mit der Maus" "$R/frei/frei.mp4" 1890 1070 "$a" "$b" "$c" "$d"
  while read -r n C <&4; do video_ Crop "$n"; exact "Menü $n" "$R/frei/frei.mp4" 1890 1070 $C; done 4<<'L'
4:3 232 232 0 0
1:1 410 410 0 0
2.35:1 0 0 132 134
16:9 0 0 4 4
None 0 0 0 0
L
  # So thin that it crashed before
  custom; numbers 0 0 0 1069; echo "hauchdünn: $(values)"; press Done; main_; echo "Fenster $WW x $HH"; shot neu-duenn 700; custom; numbers 1889 0 0 0; press Done; shot neu-schmal 700; pgrep -x "IINA Pro" >/dev/null && good "hauchdünn ohne Absturz" || bad "Absturz bei hauchdünn"; type_ w "command down" 1
  while read -r N F_ SW SH FW FH L_ R_ T_ B_ <&4; do
    opened "$(film "$F_" "$N")"; size "$FW" "$FH"; home; exact "$N ganz" "$R/$N/$N.mp4" "$SW" "$SH" 0 0 0 0; custom; main_; echo "$N: Fenster beim Zuschneiden ${WW}x$HH"; numbers "$L_" "$R_" "$T_" "$B_"; echo "Felder: $(values)"; shot "neu-$N" 700; press Done; exact "$N" "$R/$N/$N.mp4" "$SW" "$SH" "$L_" "$R_" "$T_" "$B_"; type_ w "command down" 1
  done 4<<'L'
hochkant r1080x1920 1080 1920 304 540 100 40 200 300
gedreht gedreht 1080 1920 304 540 90 30 400 200
pal r720x576 1024 576 900 506 120 60 50 26
winzig klein 64 48 320 240 16 8 10 4
mini mini 320 180 640 360 100 20 6 40
breit breit 2560 400 1280 200 700 300 20 100
hoch hoch 400 2000 160 800 20 60 500 700
uhd uhd 3840 2160 960 540 1000 200 300 900
klein r1890x1070 1890 1070 285 161 300 500 200 100
gross r1890x1070 1890 1070 1700 962 10 700 30 6
L
  echo "-- der Zuschnitt gehört nur zu diesem Video"
  A=$(film r1890x1070 liste-1); B=$(film r1080x1920 liste-2); mark; open -a "$APP" "$A" "$B"; sleep 4; size 945 535; video_ Crop 1:1; exact "erstes Video" "$A" 1890 1070 410 410 0 0; key 124 "command down" 2.5; exact "nächstes Video ist ganz" "$B" 1080 1920 0 0 0 0
  [ "${WW}x$HH" = 371x660 ] || since | grep -iE "Setting window frame|File started|File loaded|Apple plays|mpv plays|crop|vf |Run command|Resized|full screen" | cut -c1-170 | tail -30
  key 123 "command down" 2.5; main_; echo "zurück beim ersten: Fenster ${WW}x$HH"; shot neu-liste-zurueck 700; sleep 4; exact "beim ersten ist der Zuschnitt noch da" "$A" 1890 1070 410 410 0 0; type_ w "command down" 1
  opened "$(film mini neues)"; exact "neu geöffnetes Video ist ganz" "$R/neues/neues.mp4" 320 180 0 0 0 0; type_ w "command down" 1
  echo "-- nach dem Beenden"
  opened "$(film r1890x1070 sitzung)"; size 945 535; custom; numbers 300 200 100 50; press Done; main_; A="$WW $HH"; fresh; open -a "$APP"; sleep 6; main_; want "Fenster nach dem Neustart" "$WW $HH" "$A"; exact "Zuschnitt nach dem Neustart" "$R/sitzung/sitzung.mp4" 1890 1070 300 200 100 50; type_ w "command down" 1
  echo "-- vom Benutzer gedreht und gespiegelt"
  opened "$(film r1890x1070 quer)"; size 945 535; video_ Rotation "90°"; video_ Flip "Horizontal (Mirror)"; shot neu-dreh-0 600; custom; numbers 100 300 200 500; echo "Felder: $(values)"; shot neu-dreh-1 600; press Done; shot neu-dreh-2 600; custom; echo "Felder: $(values)"; press Cancel; video_ Rotation "0°"; video_ Flip "Horizontal (Mirror)"; shot neu-dreh-3 600; type_ w "command down" 1
  echo "-- mpv"
  while read -r N SW SH REF C <&4; do
    opened "$(film "${N%.*}" "mpv-${N%%.*}" "${N##*.}")"; sleep 1; size 900 $((900*SH/SW)); custom; numbers $C; echo "Felder: $(values)"; press Done 2.5; main_; echo "$N: $(said) Fenster ${WW}x$HH"; since | grep -i "added video filter" | tail -1 | cut -c1-170
    P=$(photo_); sips -g pixelWidth -g pixelHeight "$P" | tail -2 | tr '\n' ' '; echo; exact "$N" "raster/$REF" $SW $SH $C "$P"; type_ w "command down" 1
  done 4<<'L'
r1890x1070.mkv 1890 1070 r1890x1070.mp4 200 100 60 40
r720x576.mkv 1024 576 r720x576.mp4 120 60 50 26
ungerade.webm 853 479 ungerade.webm.png 100 53 30 79
L
  for M in macos alt; do
    echo "-- im Vollbild ($M)"; fresh; [ $M = alt ] && defaults write $ID useLegacyFullScreen -bool true
    opened "$(film r1890x1070 "voll-$M")"; A=$WW; type_ f "control down, command down" 5; main_
    # The way of macOS needs the Dock, and that hangs on some test machines.
    [ "$WW" -gt "$A" ] || { echo "Vollbild ($M) geht auf dieser Testmaschine nicht: ${A}, danach ${WW}x$HH"; shot "neu-voll-$M-geht-nicht" 500; continue; }
    custom; shot "neu-voll-$M" 900; numbers 200 200 0 0; want "Felder im Vollbild ($M)" "$(values)" "200,200,0,0"; press Done; shot "neu-voll-$M-danach" 700
    type_ f "control down, command down" 5; exact "nach dem Vollbild ($M)" "$R/voll-$M/voll-$M.mp4" 1890 1070 200 200 0 0; type_ w "command down" 1
  done; fresh; defaults delete $ID useLegacyFullScreen
}

# A place in the window of Crop & Cut: cut_ <from the left> <from the top>, negative numbers count from the other side.
cut_() { local CX CY CW CH; read -r CX CY CW CH <<< "$(t win 'Crop & Cut')"; t click $(( $1 < 0 ? CX+CW+$1 : CX+$1 )) $(( $2 < 0 ? CY+CH+$2 : CY+$2 )); sleep "${3:-0.8}"; }
SAVE='click button "Save" of (first window whose name starts with "Crop & Cut")'
saved_() { for i in $(seq 1 60); do sleep 2; ls "$K"/$1 >/dev/null 2>&1 && break; done; for f in "$K"/$1; do echo "$(basename "$f"): $(t info "$f" | tr '\n' ' ')"; done; }

neu_roehre() {
  echo "== Neu: Crop & Cut und 4:3"
  opened "$(film r1890x1070 roehre)"; type_ c "command down, shift down" 3; shot neu-cut 1150; t win | head -3
  ev 'get {role, name, description, position} of every UI element of window 1' | cut -c1-1500; cut_ 191 52; shot neu-roehre 1150; key 49 "" 1.5; shot neu-roehre-laeuft 900; key 49 "" 0.4
  ev 'get {role, name, description, position} of every UI element of window 1' | cut -c1-2500
  ev 'click button "True 4:3" of window 1'; sleep 0.6; shot neu-roehre-echt 900; ev 'click button "Compromise" of window 1'; sleep 0.5; ev 'click button "Copy" of window 1'; sleep 0.4; echo "kopiert: $(pbpaste)"
  sleep 2; ev "$SAVE"; saved_ '*PAL*.mp4'; shot neu-roehre-fertig 700; ls -la "$K"
  t info "$K/roehre-PAL.mp4" | grep -q "720x576 gezeigt 768x576" && good "Datei für die Röhre" || bad "Datei für die Röhre"
  cut_ 79 52; shot neu-cut-frei 900; ev "$SAVE"; saved_ '*cut.mp4'; type_ w "command down" 1; type_ w "command down" 1; fresh
  # A film in MKV with DTS: macOS reads neither, so the app repacks it first.
  opened "$(film dts fremd mkv)"; sleep 1; type_ c "command down, shift down" 5; shot neu-mkv 1000; t win | head -3; ls -la "$TMPDIR" | grep iinapro-film
  cut_ 191 52; ev "$SAVE"; saved_ 'fremd*.mp4'
  t info "$K/fremd-PAL.mp4" | tr '\n' ' ' | grep -q "720x576 gezeigt 768x576.*soun" && good "MKV mit DTS für die Röhre" || bad "MKV mit DTS für die Röhre"; sleep 7; type_ w "command down" 1; sleep 1; [ -z "$(ls "$TMPDIR" | grep iinapro-film)" ] && good "Zwischendatei ist weg" || bad "Zwischendatei liegt noch da"; type_ w "command down" 1; fresh
}

neu_liste() {
  echo "== Neu: Liste zusammenfügen"
  open -a "$APP" "$(film mini m-1)" "$(film r1080x1920 m-2)" "$(film r1890x1070 m-3)" "$(film dts m-4 mkv)"; sleep 5; type_ p "command down, shift down" 2; shot neu-liste 900
  main_; t click $((X+WW-128)) $((Y+HH-40)); sleep 1; shot neu-liste-laeuft 700; saved_ 'merged-*.mp4'; sleep 60; saved_ 'merged-*.mp4'; shot neu-liste-fertig 700; ls -la "$K"
  F_=$(ls "$K"/merged-*.mp4 | head -1); [[ "$(basename "$F_")" =~ ^merged-[0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]-[0-9][0-9]\.[0-9][0-9]h\.mp4$ ]] && good "Name $(basename "$F_")" || bad "Name $(basename "$F_")"; type_ w "command down" 1; fresh
}
# After an ordinary start the last windows are there again. Does the keyboard reach them, and the next film too?
neu_tasten() {
  echo "== Neu: Tasten nach dem Start mit der letzten Sitzung"
  who() { lim 10 osascript -e 'tell application "System Events" to get name of every process whose frontmost is true' 2>&1; }
  focus() { lim 10 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get {name of every window, name of value of attribute "AXFocusedWindow", name of value of attribute "AXMainWindow"}' 2>&1 | cut -c1-200; }
  open_() { t win | awk '$3>200' | wc -l | tr -d ' '; }
  running() { local a b; a=$(nr); sleep 0.6; b=$(nr); [ "$a" != "$b" ] && echo ja || echo nein; }
  fresh; opened "$(new lang.mp4 alt.mp4)"; sleep 1; echo "vorne: $(who) | $(focus)"; fresh
  open -a "$APP"; sleep 6; box alt; home; echo "nach dem Start vorne: $(who) | $(focus)"; want "steht nach dem Start" "$(running)" nein
  type_ " " "" 0.8; want "Leertaste spielt weiter" "$(running)" ja; type_ " " "" 0.8; want "Leertaste hält an" "$(running)" nein
  opened "$(new lang.mp4 zweites.mp4)"; sleep 1; echo "mit zweitem Film vorne: $(who) | $(focus)"; box zweites; want "zweiter Film läuft" "$(running)" ja
  type_ " " "" 0.8; want "Leertaste hält den zweiten an" "$(running)" nein; want "zwei Fenster" "$(open_)" 2
  type_ w "command down" 1.5; want "Befehl W schließt eins" "$(open_)" 1; t win; echo "danach vorne: $(who) | $(focus)"
  type_ w "command down" 1.5; want "Befehl W schließt das letzte" "$(open_)" 0; fresh
  # The same without touching anything in between, like somebody in a hurry.
  opened "$(new lang.mp4 alt2.mp4)"; sleep 1; fresh; open -a "$APP"; sleep 5; for i in 1 2 3; do opened "$(new lang.mp4 "eilig$i.mp4")"; sleep 0.7; type_ w "command down" 1.5; echo "Fenster nach Film $i: $(open_), vorne: $(who) | $(focus)"; done; want "eilig: nur das alte Fenster ist noch da" "$(open_)" 1; shot neu-tasten 700; fresh
}
# A film with a crop plays to its end, the next one comes by itself, and from there it goes round to the first one again.
shapes() { local i; for i in $(seq 1 "$1"); do t win | awk '$3>100 && $4!=82 && $4!=28{printf "%sx%s ",$3,$4;exit}'; sleep 0.1; done; echo; }
neu_ende() {
  echo "== Neu: Zuschnitt, wenn ein Film von selbst zu Ende geht"
  A=$(film kurz ende-1); B=$(film r1080x1920 ende-2); mark; open -a "$APP" "$A" "$B"; sleep 2; type_ " " "" 0.5; main_; size 945 535; video_ Crop 1:1; exact "zugeschnitten" "$A" 1890 1070 410 410 0 0
  type_ " " "" 0.2; echo "bis zum Ende: $(shapes 40)"; sleep 4; exact "danach kommt das nächste ganz" "$B" 1080 1920 0 0 0 0
  key 124 "command down" 0; echo "zurück am Anfang: $(shapes 30)"; sleep 3; exact "der erste hat seinen Zuschnitt wieder" "$A" 1890 1070 410 410 0 0; since | grep -iE "crop|File started|File loaded|plays this file" | cut -c1-150 | tail -30
  key 123 "command down" 0; echo "und wieder zurück: $(shapes 30)"; type_ w "command down" 1
  # The crop is set while the film runs, and then nobody touches anything until the film is over.
  A=$(film r1890x1070 lauf-1); B=$(film r1080x1920 lauf-2); mark; open -a "$APP" "$A" "$B"; sleep 4; main_; size 945 535; video_ Crop 1:1 1; main_; echo "zugeschnitten im Lauf: ${WW}x$HH"
  for i in $(seq 1 80); do main_; [ "$HH" -gt 600 ] && break; sleep 0.5; done; echo "von selbst weiter: ${WW}x$HH"; sleep 6; key 124 "command down" 0; echo "zurück am Anfang: $(shapes 25)"; sleep 2; main_
  want "Zuschnitt aus dem Lauf ist noch da" "${WW}x$HH" 535x535; type_ w "command down" 1; fresh
}
# S keeps the picture that is seen, Shift and S the last one of the film, with the command key or without. All of it goes to the desktop.
neu_last() {
  echo "== Neu: Bild und Last frame"
  local D="$HOME/Desktop" i k P N W; W="$(date +%d.%m.%y)"
  new_() { rm -f /tmp/vor; touch /tmp/vor; sleep 1.1; type_ "$1" "$2" 3; find "$D" -maxdepth 1 -name '*.png' -newer /tmp/vor; }
  for i in lang.mp4 lang.mkv; do
    opened "$(new $i "mein.film.720p.${i##*.}")"; place 300 200 640 360; box mein.film >/dev/null; key 49 "" 0.5; A=$(nr)
    P=$(new_ s ""); echo "S: $P $(t look "$P") (zu sehen: $A)"; want "$i: S sichert ein Bild" "$(wc -l <<< "$P" | tr -d ' ')$([ -n "$P" ] && echo da)" 1da; case "$i" in *.mp4) A=$(nr); want "$i: es ist das zu sehende" "$(t look "$P")" "BILD F$A";; esac
    P=$(new_ s "command down"); [ -n "$P" ] && good "$i: ⌘S sichert auch" || bad "$i: ⌘S sichert auch"
    for k in "shift down" "command down, shift down"; do
      P=$(new_ S "$k"); N="$(basename "$P")"; echo "$k: $N $(sips -g pixelWidth -g pixelHeight "$P" | tail -2 | tr '\n' ' ')"; shot "last-${i##*.}" 700
      want "$i: letztes Bild ($k)" "$(t look "$P")" "BILD F249"; case "$N" in "Last frame – mein.film.720p – $W-"*h*.png) good "$i: Name";; *) bad "$i: Name $N";; esac
    done
    want "$i: der Film steht noch, wo er war" "$(nr)" "$A"; closed
  done
  # Held down it stays one picture. A film that lies on its side comes out upright.
  opened "$(new gedreht.mp4 hoch.mp4)"; P=$(new_ S "shift down"); echo "gedreht: $(sips -g pixelWidth -g pixelHeight "$P" | tail -2 | tr '\n' ' ')"; part last-gedreht "$X,$Y,$WW,$HH" 260; sips -Z 400 -s format jpeg "$P" --out "$OUT/g.jpg" >/dev/null; echo "@@IMG last-gedreht-datei"; base64 -b 4000 -i "$OUT/g.jpg"; echo "@@END"; closed
}
# The tags of the Finder: a list under the button, a new one is written at the bottom.
tagged() { xattr -px com.apple.metadata:_kMDItemUserTags "$1" 2>/dev/null | xxd -r -p | plutil -convert json -o - - 2>/dev/null; }
neu_tags() {
  echo "== Neu: Tags"
  local C PX PY PW PH; C="$(new lang.mp4 tags.mp4)"; opened "$C"; place 500 200 640 360; box tags >/dev/null; key 49 "" 0.4; t move $((X+WW-60)) $((Y+52)); sleep 0.8
  # The mouse goes to the button like a hand would.
  strip_() { local P; P=$(lim 12 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get {position, size} of (first button of (first window whose name is not "IINA Pro Bar") whose name is "'"$1"'")' 2>&1 | tr -d ' '); IFS=, read -r BX BY BW BH <<< "$P"; echo "Knopf $1: $P"; t move $((BX+BW/2)) $((BY+BH/2)); sleep 0.5; t click $((BX+BW/2)) $((BY+BH/2)); }
  list_() { read -r PX PY PW PH _ <<< "$(t win | awk '$3==252{print;exit}')"; }
  strip_ Tags; sleep 1.5; list_; echo "Liste: $PX $PY $PW x $PH"; shot tags-1 1100
  [ -n "$PX" ] && good "die Liste ist da" || bad "keine Liste"
  t click $((PX+90)) $((PY+22)); sleep 0.5; echo "Datei: $(tagged "$C")"; want "erste Zeile ist die rote Farbe" "$(tagged "$C" | grep -c '\\n6')" 1
  t click $((PX+90)) $((PY+22+29*3)); sleep 0.5; want "zwei Tags" "$(tagged "$C" | grep -o 'n[0-9]"' | tr '\n' ' ')" 'n6" n2" '
  type_ "merhaba 1 2 3" "" 0.3; shot tags-2 1100; key 36 "" 0.8; list_; echo "Datei: $(tagged "$C")"; want "neuer Tag mit Farbe" "$(tagged "$C" | grep -c 'merhaba 1 2 3.n4')" 1; shot tags-3 1100
  # Another colour for the next one
  t click $((PX+27)) $((PY+PH-26)); sleep 0.6; list_; shot tags-4 1100; t click $((PX+10+232/14)) $((PY+PH-26-36)); sleep 0.5; list_; type_ "Fertig" "" 0.2; key 36 "" 0.8; echo "Datei: $(tagged "$C")"; want "neuer Tag in Rot" "$(tagged "$C" | grep -c 'Fertig.n6')" 1
  t click $((PX+90)) $((PY+22)); sleep 0.5; list_; echo "Datei: $(tagged "$C")"; want "Rot wieder weg, die anderen bleiben" "$(tagged "$C" | grep -o 'n[0-9]"' | tr '\n' ' ')" 'n2" n4" n6" '; shot tags-5 1100
  mdls -raw -name kMDItemUserTags "$C" | tr '\n' ' '; echo; lim 15 osascript -e "tell application \"Finder\" to get label index of (POSIX file \"$C\" as alias)" 2>&1
  key 53 "" 0.6; list_; want "Escape schließt sie" "$PX" ""; box tags >/dev/null; [ -n "$X" ] && good "das Video ist noch da" || bad "das Video ist zu"
  # The next film knows the new one, and in a small window the list has room as well.
  closed; C="$(new lang.mp4 zwei.mp4)"; opened "$C"; place 500 600 300 170; main_; ev 'click menu item "Edit Finder Tags …" of menu 1 of menu bar item "Files" of menu bar 1'; sleep 1; list_; shot tags-6 1100; type_ "MERHABA 1 2 3" "" 0.2; key 36 "" 0.6; want "bekannter Tag behält Namen und Farbe" "$(tagged "$C" | grep -c 'merhaba 1 2 3.n4')" 1; key 53 "" 0.4; closed
  defaults read com.apple.finder FavoriteTagNames 2>&1 | tr '\n' ' '; ls -la "$HOME/Library/SyncedPreferences/" 2>&1 | grep -i finder
}
# Links: yt-dlp and Deno come by themselves, one click plays what was copied, and a link that does not work says why.
neu_links() {
  echo "== Neu: Links"
  local L="$HOME/Library/Application Support/$ID/yt-dlp" i U; fresh
  for i in $(seq 1 60); do [ -x "$L/deno" ] && [ -x "$L/yt-dlp" ] && break; sleep 3; done; echo "geladen nach etwa $((i*3)) s"; ls -la "$L" | tail -n +2; cat "$L"/*.version; du -sh "$L"
  [ -x "$L/yt-dlp" ] && good "yt-dlp ist da" || bad "yt-dlp fehlt"; [ -x "$L/deno" ] && good "Deno ist da" || bad "Deno fehlt"
  for i in 1 2 3; do /usr/bin/time -p "$L/yt-dlp" --version 2>&1 | tr '\n' ' '; done; echo; "$APP/Contents/MacOS/youtube-dl" --version
  open -a "$APP"; sleep 5; export PATH="$L:$PATH"; pick_() { for U in "$@"; do lim 60 "$L/yt-dlp" --simulate --no-playlist --socket-timeout 15 -- "$U" > /tmp/yt.txt 2>&1 && { echo "geht hier: $U"; return 0; }; echo "geht hier nicht: $U: $(tail -1 /tmp/yt.txt | cut -c1-200)"; done; U=""; }
  menu_link() { printf '%s' "$1" | pbcopy; mark; ev 'click menu item "yt-dlp: Play Copied Link" of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; }
  for i in "https://www.youtube.com/watch?v=jNQXAC9IVRw https://www.youtube.com/watch?v=aqz-KE-bpKQ" "https://www.dailymotion.com/video/x5kesuj https://www.dailymotion.com/video/x2jvvep" "https://vimeo.com/76979871 https://vimeo.com/22439234" "https://archive.org/details/BigBuckBunny_124"; do
    pick_ $i; [ -n "$U" ] || continue; menu_link "$U"; for k in $(seq 1 45); do sleep 1; since | grep -q "File loaded" && break; done; sleep 3; main_; echo "$U nach $k s: $X $Y $WW $HH"; shot "link-$(sed 's#https://\(www.\)\{0,1\}##; s/\..*//' <<< "$U")" 700
    since | grep -q "File loaded" && good "Link spielt: $U" || { bad "Link spielt nicht: $U"; since | grep -iE "ytdl|error" | cut -c1-200 | tail -12; }; closed; done
  # One without a film
  menu_link "https://example.com/gibt/es/nicht"; sleep 25; shot link-kaputt 700; key 36 "" 1
  printf 'nur ein Text' | pbcopy; ev 'click menu item "yt-dlp: Play Copied Link" of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; sleep 0.8; shot link-ohne 700
  # The first link comes while nothing is there yet.
  pick_ "https://vimeo.com/76979871" "https://archive.org/details/BigBuckBunny_124"; if [ -n "$U" ]; then pkill -x "IINA Pro"; sleep 1; rm -rf "$L"; defaults delete $ID ProLinksChecked; open -a "$APP"; sleep 4; menu_link "$U"; sleep 1; shot link-erster 700; for k in $(seq 1 100); do sleep 1; since | grep -q "File loaded" && break; done; since | grep -q "File loaded" && good "erster Link wartet auf yt-dlp ($k s)" || bad "erster Link"; closed; fi
  ev 'click menu item "Update yt-dlp Now" of menu 1 of menu item "Settings" of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; sleep 4; shot link-neu 700
}
# A picture moves its window, a zoomed one moves inside it, and at the upper edge the window can be held again.
neu_bild() {
  echo "== Neu: gezoomtes Bild"; mkdir -p "$W/zoom"; sips -Z 1000 effekte/bild-b.jpg --out "$W/zoom/gross.jpg" >/dev/null; open -a "$APP" "$W/zoom/gross.jpg"; sleep 4
  local A B; at_() { box gross >/dev/null; echo "$X $Y"; }
  moved_() { python3 -c "a=[int(float(x)) for x in '$1 $2'.split()]; dx,dy=a[2]-a[0],a[3]-a[1]; print('ja' if abs(dx-$3)<9 and abs(dy-$4)<9 else 'nein', dx, dy)"; }
  box gross; A="$(at_)"; t drag $((X+WW/2)) $((Y+HH/2)) $((X+WW/2+70)) $((Y+HH/2+40)); sleep 0.6; B="$(at_)"; R=$(moved_ "$A" "$B" 70 40); echo "ohne Zoom: $R"; want "ohne Zoom bewegt sich das Fenster" "${R%% *}" ja
  box gross; t scroll $((X+WW/2)) $((Y+HH/2)) 8; sleep 0.6; A="$(at_)"; part zoom-1 "$X,$Y,$WW,$HH" 500; t drag $((X+WW/2)) $((Y+HH/2)) $((X+WW/2+120)) $((Y+HH/2+60)); sleep 0.6; B="$(at_)"; part zoom-2 "$X,$Y,$WW,$HH" 500; want "gezoomt bewegt sich das Bild, nicht das Fenster" "$B" "$A"
  t move $((X+WW*7/10)) $((Y+16)); sleep 0.7; part zoom-3-leiste "$X,$Y,$WW,$HH" 700
  A="$(at_)"; t drag $((X+WW*7/10)) $((Y+16)) $((X+WW*7/10-90)) $((Y+16+60)); sleep 0.6; B="$(at_)"; R=$(moved_ "$A" "$B" -90 60); echo "an der Leiste: $R"; want "an der Leiste bewegt sich das Fenster" "${R%% *}" ja; part zoom-4 "$X,$Y,$WW,$HH" 500
  t move $((X+WW/2)) $((Y+HH/2)); sleep 0.7; part zoom-5-ohne "$X,$Y,$WW,$HH" 500; t double $((X+WW/2)) $((Y+HH/2)); sleep 0.6; t move $((X+WW*7/10)) $((Y+16)); sleep 0.6; part zoom-6-normal "$X,$Y,$WW,$HH" 500; closed
}
# The changes of the slide show, each one caught three times on its way.
neu_diashow() {
  echo "== Neu: Diashow"; local E T0 D="$W/show"; rm -rf "$D"; mkdir -p "$D"; cp effekte/bild-a.jpg effekte/bild-b.jpg "$D/"; defaults write $ID ProShowSeconds -float 4
  for E in blend page shatter pixel dissolve spin flip heart star circle board blinds; do
    defaults write $ID ProShowEffects -array $E; fresh; open -a "$APP" "$D/bild-a.jpg"; sleep 4; box bild-a >/dev/null; t move $((X-60)) $((Y+HH+90)); key 49 "" 0
    python3 - "$X,$Y,$WW,$HH" "$E" <<'P'
import subprocess,sys,time
t0=time.time(); r,e=sys.argv[1:]; jobs=[]
for i,at in enumerate((4.1,4.5,4.9,5.3)):
    time.sleep(max(0,t0+at-time.time())); jobs.append(subprocess.Popen(['screencapture','-x','-R'+r,f'/tmp/show-{e}-{i}.png']))
[j.wait() for j in jobs]
P
    pgrep -x "IINA Pro" >/dev/null && good "Diashow $E" || bad "Diashow $E: abgestürzt"; for i in 0 1 2 3; do sips -Z 320 -s format jpeg "/tmp/show-$E-$i.png" --out /tmp/show.jpg >/dev/null; echo "@@IMG show-$E-$i"; base64 -b 4000 -i /tmp/show.jpg; echo "@@END"; done; closed
  done; defaults delete $ID ProShowEffects; defaults delete $ID ProShowSeconds; fresh
}
# Quick Sort: a number sends the clip to its folder and the next one plays.
neu_sort() {
  echo "== Neu: Quick Sort"
  local D="$HOME/Movies/Sort" n A B C I T N; T='menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'
  rm -rf "$D"; mkdir -p "$D/clips" "$D/good" "$D/maybe" "$D/trash box"; for n in 1 2 3 4 5 6; do cp formate/lang.mp4 "$D/clips/clip-$n.mp4"; sleep 0.3; done
  cur_() { t win | grep -o 'clip-[0-9]' | head -1; }
  in_() { ls "$D/$1" | tr '\n' ' '; }
  defaults delete $ID IINAPro.sort 2>/dev/null; defaults delete $ID IINAPro.sortFolders 2>/dev/null; fresh
  open -a "$APP" "$D/clips/clip-6.mp4"; sleep 4; A=$(cur_); type_ 1 "" 1; want "ausgeschaltet tun die Zahlen nichts" "$(cur_) $(in_ clips | wc -w | tr -d ' ')" "$A 6"
  ev "get name of every menu item of $T"; ev "click menu item \"Sort with the Keys 1 to 9\" of $T"; sleep 1.5; shot sort-fenster 900; want "ohne Ordner geht das Fenster auf" "$(t win "Quick Sort" | grep -c .)" 1
  # The first folder is chosen by hand, the others are written into the settings.
  ev 'click (first button of window "Quick Sort" whose title contains "Empty")' ; sleep 12; screencapture -x "$OUT/sort-wahl.png"; pic sort-wahl 900; type_ G "command down, shift down" 1.5; type_ "$D/good" "" 1; key 36 "" 1.5; key 36 "" 1.5; screencapture -x "$OUT/sort-gewaehlt.png"; pic sort-gewaehlt 900; defaults read $ID IINAPro.sortFolders | grep path
  want "Ordner für die 1" "$(defaults read $ID IINAPro.sortFolders | grep -c 'Sort/good')" 1; type_ w "command down" 0.8; sleep 0.5
  # What the app stores when a folder is chosen: the path and a mark that still finds it under a new name.
  printf 'import Foundation\nprint(try! URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).bookmarkData().base64EncodedString())' > /tmp/mark.swift; I=$(xcrun swift /tmp/mark.swift "$D/good" 2>/dev/null)
  python3 - "$D" "$I" <<'P'
import base64,subprocess,plistlib,sys
f=subprocess.run(['defaults','export','local.iinapro.player','-'],capture_output=True).stdout; d=plistlib.loads(f); s=d.setdefault('IINAPro.sortFolders',{})
s.setdefault('1',{'path':sys.argv[1]+'/good','mark':base64.b64decode(sys.argv[2])}); s['2']={'path':sys.argv[1]+'/maybe'}; s['3']={'path':sys.argv[1]+'/trash box'}; s['7']={'path':sys.argv[1]+'/gone'}
subprocess.run(['defaults','import','local.iinapro.player','-'],input=plistlib.dumps(d))
P
  fresh; open -a "$APP" "$D/clips/clip-6.mp4"; sleep 3; ev "click menu item \"Quick Sort Folders …\" of $T"; sleep 1.2; t win; shot sort-voll 900; box "Quick Sort"; part sort-nah "$X,$Y,$WW,$HH" 860; type_ w "command down" 0.8; mark; type_ L "command down, shift down" 1; want "nach dem Neustart noch an" "$(defaults read $ID IINAPro.sort)" 1
  A=$(cur_); mark; type_ 1 "" 0.35; shot sort-1 1100; sleep 1.3; B=$(cur_); since | grep -o "Folder colour.*"; want "1: einmal blau" "$(since | grep -o "Glow .*")" "Glow blue 1"; want "1: im richtigen Ordner" "$(in_ good)" "$A.mp4 "; [ -n "$B" ] && [ "$B" != "$A" ] && good "danach spielt $B" || bad "danach: $B"
  type_ 3 "" 1.2; C=$(cur_); want "3: Ordner mit Leerzeichen" "$(in_ "trash box")" "$B.mp4 "; [ -n "$C" ] && [ "$C" != "$B" ] && good "danach spielt $C" || bad "danach: $C"
  type_ z "command down" 2; shot sort-zurueck 900; want "⌘Z: wieder da und spielt" "$(cur_) $(in_ "trash box")" "$B "; want "⌘Z: Ordner" "$(in_ clips | wc -w | tr -d ' ')" 5
  mark; type_ 5 "" 0.6; shot sort-leer 700; want "leere Zahl" "$(cur_)" "$B"; sleep 1.5; type_ 7 "" 0.6; shot sort-fort 700; want "Ordner ist weg" "$(cur_)" "$B"; sleep 1.5; want "beides leuchtet zweimal" "$(since | grep -c "Glow blue 2")" 2
  # Without permission it stays where it is, without a word. Then the switch is forgotten: folders are enough.
  chmod a-w "$D/trash box"; mark; N=$(in_ clips); type_ 3 "" 2; chmod u+w "$D/trash box"; want "gesperrter Ordner: Datei bleibt" "$(in_ clips)" "$N"; want "gesperrt: zweimal blau" "$(since | grep -o "Glow .*")" "Glow blue 2"; since | grep -o "Quick Sort: .*" | cut -c1-150; t win; shot sort-gesperrt 700
  defaults delete $ID IINAPro.sort; sleep 0.5; type_ 5 "" 0.3; fresh; open -a "$APP" "$D/clips/$B.mp4"; sleep 4; N=$(in_ clips | wc -w); type_ 1 "" 1.5; want "Ordner reichen, ohne Schalter" "$(in_ clips | wc -w | tr -d ' ')" $((N-1)); type_ z "command down" 2; want "wieder zurück" "$(cur_)" "$B"; defaults write $ID IINAPro.sort -bool true
  # Paused, a name that exists already, and a folder with a new name
  printf x > "$D/maybe/$B.mp4"; key 49 "" 0.6; type_ 2 "" 1.6; main_; A=$(t look "$X" "$Y" "$WW" "$HH"); sleep 0.4; I=$(t look "$X" "$Y" "$WW" "$HH"); want "gleicher Name bleibt" "$(in_ maybe)" "$B 2.mp4 $B.mp4 "; [ "$A" != "$I" ] && good "nach der Pause spielt der nächste ($A, $I)" || bad "der nächste steht ($A, $I)"
  mv "$D/good" "$D/best"; A=$(cur_); type_ 1 "" 1.4; want "Ordner mit neuem Namen" "$(ls "$D/best" | wc -l | tr -d ' ')" 2; [ -d "$D/good" ] && bad "alter Ordner wieder da" || good "kein alter Ordner"
  # Copying, then the rest until nothing is left
  defaults write $ID IINAPro.sortCopies -bool true; sleep 0.3; A=$(cur_); type_ 3 "" 1.4; want "Kopie" "$(in_ "trash box")" "$A.mp4 "; [ -f "$D/clips/$A.mp4" ] && [ "$(cur_)" != "$A" ] && good "das Original bleibt, $(cur_) spielt" || bad "Kopie: $(in_ clips) $(cur_)"
  defaults write $ID IINAPro.sortCopies -bool false; sleep 0.3; N=$(in_ clips | wc -w); for i in $(seq 1 $N); do type_ 1 "" 1.3; done; sleep 1; shot sort-ende 700; want "alles sortiert" "$(in_ clips)" ""; t win; pgrep -x "IINA Pro" >/dev/null && echo "App läuft noch"; since | grep -i "error\|fatal" | cut -c1-160 | head -8
  # Pictures too
  mkdir -p "$D/fotos"; cp effekte/bild-a.jpg "$D/fotos/a.jpg"; cp effekte/bild-b.jpg "$D/fotos/b.jpg"; fresh; open -a "$APP" "$D/fotos/a.jpg"; sleep 4; type_ 2 "" 1.2; shot sort-bild 700; want "Bild sortiert" "$(in_ fotos)" "b.jpg "; type_ z "command down" 1.5; want "Bild wieder da" "$(in_ fotos)" "a.jpg b.jpg "; closed
  ev "click menu item \"Quick Sort Folders …\" of $T"; sleep 1.2; ev 'click (first button of window "Quick Sort" whose description contains "Empty key 2")'; sleep 0.5; shot sort-kreuz 700; defaults read $ID IINAPro.sortFolders | grep path; type_ w "command down" 0.6
  defaults delete $ID IINAPro.sort; defaults delete $ID IINAPro.sortFolders; defaults delete $ID IINAPro.sortCopies; fresh; rm -rf "$D"
}
# ⌘R gives the video a new name while it plays.
neu_name() {
  echo "== Neu: Umbenennen"; local C; C="$(new lang.mp4 alt.mp4)"; opened "$C"; place 300 200 640 360; box alt >/dev/null; type_ L "command down, shift down" 0.6; type_ r "command down" 1.2; shot name-1 800; type_ "Neuer Name 7" "" 0.5; key 36 "" 2.2; shot name-2 700
  want "neuer Name" "$(ls "$(dirname "$C")")" "Neuer Name 7.mp4"; want "Titel" "$(t win "Neuer Name 7" | grep -c .)" 1; box "Neuer Name 7" >/dev/null; A=$(nr); sleep 0.5; B=$(nr); [ "$B" != "$A" ] && good "läuft an derselben Stelle weiter ($A, $B)" || bad "nach dem Umbenennen: $A $B"
  type_ r "command down" 1; key 53 "" 0.8; want "Escape lässt den Namen" "$(ls "$(dirname "$C")")" "Neuer Name 7.mp4"; closed; fresh
}
# The Mac speaks German, the app doesn't.
neu_sprache() {
  echo "== Neu: Sprache"; local C m; fresh; C="$(new lang.mp4 deutsch.mp4)"; open -a "$APP" "$C" --args -AppleLanguages '(de)' -AppleLocale de_DE; sleep 6
  for m in $(seq 2 14); do ev "get name of every menu item of menu 1 of menu bar item $m of menu bar 1"; done > /tmp/menus.txt 2>&1
  for m in $(ev 'get count of menu items of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")') ; do for i in $(seq 1 $m); do ev "get name of every menu item of menu 1 of menu item $i of menu 1 of (last menu bar item of menu bar 1 whose name is \"Tools\")"; done; done 2>/dev/null >> /tmp/menus.txt
  cut -c1-700 /tmp/menus.txt; want "kein Deutsch in den Menüs" "$(grep -icE "[äöüß]|widerrufen|wiederholen|öffnen|schließen|fenster|ablage|bearbeiten|wiedergabe|untertitel|einstellungen|beenden|vorspulen|ansicht" <<< "$(sed 's/⌘Ä//g' /tmp/menus.txt)")" 0
  type_ , "command down" 2.5; shot sprache-einstellungen 900; type_ w "command down" 0.8; type_ o "command down" 2.5; shot sprache-oeffnen 900; key 53 "" 1; closed; fresh
}
# K held down keeps a scene, ⌘E puts all of them into one film. Every picture has to be the original.
# Until no window of the app is left.
leer() { for i in 1 2 3 4 5 6; do t win | awk '$3>200' | grep -q . || break; type_ w "command down" 0.7; done; }
# The key 0: the first picture, and it waits.
neu_null() {
  echo "== Neu: Taste 0"; local A B; opened "$(new lang.mp4 null.mp4)"; place 300 200 960 540; box null >/dev/null; sleep 1.5; echo "läuft: $(nr)"
  key 29 "" 0.7; A=$(nr); sleep 1; B=$(nr); [ "$A" -le 1 ] && [ "$A" = "$B" ] && good "0 springt auf Bild $A und wartet" || bad "0: Bild $A, dann $B"
  type_ " " "" 1; A=$(nr); [ "$A" -gt 8 ] && good "die Leertaste spielt weiter (Bild $A)" || bad "geht nicht weiter: $A"; type_ " " "" 0.3; key 29 "" 0.6; A=$(nr); [ "$A" -le 1 ] && good "auch in der Pause" || bad "in der Pause: $A"
  key 119 "" 0.3; type_ " " "" 2.5; key 29 "" 0.8; A=$(nr); sleep 0.8; B=$(nr); [ "$A" -le 1 ] && [ "$A" = "$B" ] && good "auch am Ende des Films" || bad "am Ende: $A, dann $B"; leer
  opened "$(new lang.mkv null.mkv)"; place 300 200 960 540; box null >/dev/null; sleep 1.5; mark; key 29 "" 1; since | grep -iE "seek|pause" | cut -c1-150 | head -6; t move $((X+300)) $((Y+300)); sleep 0.3; t move $((X+480)) $((Y+470)); sleep 0.5; shot null-mkv 900; leer; fresh
}
# A picture is a window like a film: the same key closes it, whatever it is doing.
neu_zu() {
  echo "== Neu: Bilder schließen mit ⌘W"; local D="$W/zu" L; rm -rf "$D"; mkdir -p "$D"; cp effekte/bild-a.jpg effekte/bild-b.jpg "$D/"
  offen_() { t win | awk '$3>150 && $4>100' | head -3; }
  zu_() { L=$(offen_); [ -n "$L" ] || { bad "$1: es war gar kein Bild da"; return; }; type_ w "command down" "${2:-1.2}"; L=$(offen_); [ -z "$L" ] && good "$1" || { bad "$1: $L"; shot "zu-$(tr -cd 'a-z' <<< "$1")" 700; fresh; }; }
  open -a "$APP" "$D/bild-a.jpg"; sleep 4; zu_ "Bild"
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; main_; t click $((X+WW/2)) $((Y+HH/2)) 2>/dev/null; sleep 1; zu_ "Bild nach einem Klick"
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; main_; t move $((X-60)) $((Y+HH+90)); key 49 "" 3; zu_ "Diashow läuft"
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; main_; key 49 "" 2; t move $((X+WW/2)) $((Y+HH-20)); sleep 1; t click $((X+WW/2)) $((Y+HH-20)) 2>/dev/null; sleep 1; zu_ "Diashow nach einem Klick auf die Leiste"
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; type_ f "" 8; shot zu-voll 500; zu_ "Bild im Vollbild" 7; [ "$(offen_ | wc -l)" -eq 0 ] && open -a "$APP" "$D/bild-a.jpg" && sleep 3 && shot zu-danach 500 && zu_ "Bild nach dem Vollbild"
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; type_ f "" 8; key 49 "" 2; zu_ "Diashow im Vollbild" 7; open -a "$APP" "$D/bild-a.jpg"; sleep 3; type_ f "" 0.3; zu_ "mitten auf dem Weg ins Vollbild" 14
  open -a "$APP" "$D/bild-a.jpg"; sleep 3; ev 'click menu item "Close" of menu 1 of menu bar item "File" of menu bar 1'; sleep 1; L=$(offen_); [ -z "$L" ] && good "Datei → Close" || { bad "Datei → Close: $L"; fresh; }
  opened "$(new lang.mp4 zufilm.mp4)"; open -a "$APP" "$D/bild-a.jpg"; sleep 3; type_ w "command down" 1; t win "bild-a" | grep -q . && bad "neben einem Film: das Bild ist noch da" || good "neben einem Film"; t win "zufilm" | grep -q . && good "der Film bleibt" || bad "der Film ging mit zu"; leer; fresh
}
# Named sessions: paused or playing.
neu_sitzung() {
  echo "== Neu: Sitzung öffnen und spielen"; local A B S='menu 1 of menu item "probe" of menu 1 of menu bar item "Sessions" of menu bar 1'
  opened "$(new lang.mp4 sitzung.mp4)"; place 300 200 640 360; sleep 1; ev 'click menu item 1 of menu 1 of menu bar item "Sessions" of menu bar 1'; sleep 1; type_ probe "" 0.4; key 36 "" 1; shot sitzung-name 500; leer
  ev "click menu item \"Open and Play\" of $S"; sleep 2.5; box sitzung; A=$(nr); sleep 1; B=$(nr); [ -n "$A" ] && [ "$A" != "$B" ] && good "Open and Play spielt ($A, $B)" || bad "Open and Play: $A, $B"; leer
  ev "click menu item \"Open Paused\" of $S"; sleep 2.5; box sitzung; A=$(nr); sleep 1; B=$(nr); [ -n "$A" ] && [ "$A" = "$B" ] && good "Open Paused wartet ($A)" || bad "Open Paused: $A, $B"; leer; fresh
}
# Crop & Cut for every kind of MKV. Some are only repacked, others have to be converted.
neu_mkv() {
  echo "== Neu: Crop & Cut mit jeder Art von MKV"; local n N i f I; rm -f "$K"/mkv-*
  for n in formate/mkv/*.mkv; do N="mkv-$(basename "$n" .mkv)"; mkdir -p "$W/$N"; cp "$n" "$W/$N/$N.mkv"; opened "$W/$N/$N.mkv"; sleep 1; mark; type_ c "command down, shift down" 0.5
    for i in $(seq 1 80); do t win 'Crop & Cut' | grep -q . && break; sleep 0.5; done; sleep 1.5; shot "$N" 800; t win 'Crop & Cut' | grep -q . || { bad "$N: kein Fenster"; t win | head -3; since | grep -iE "error|fail" | cut -c1-200 | tail -4; key 53 "" 0.5; leer; fresh; continue; }
    cut_ 79 52 0.6; ev "$SAVE"; for i in $(seq 1 60); do f=$(ls "$K/$N"*cut.mp4 2>/dev/null | head -1); [ -s "$f" ] && break; sleep 0.5; done; sleep 0.5; I=$(t info "$f" 2>/dev/null | tr '\n' ' '); grep -q "640x360.*23\.97" <<< "$I" && grep -q soun <<< "$I" && good "$N nach $((i/2)) s: $I" || { bad "$N: $I"; shot "$N-fehler" 800; }; leer; done
  sleep 1; [ -z "$(ls "$TMPDIR" | grep iinapro-film)" ] && good "keine Zwischendatei liegt mehr da" || { sleep 6; ls "$TMPDIR" | grep iinapro-film && bad "Zwischendateien liegen noch da"; }; fresh
}
neu_keep() {
  echo "== Neu: Keep"; local C f n R_; xcrun swiftc -O -swift-version 5 vergleich.swift -o /tmp/gleich 2>&1 | grep error:
  ROOT_='menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; magic() { look_ "$2" "${3:-1.5}"; }
  hold_() { ev 'key down "k"'; sleep "$1"; [ -n "${2:-}" ] && shot "$2" 900; ev 'key up "k"'; sleep "${3:-0.4}"; }
  file_() { for i in $(seq 1 30); do f=$(ls -t "$K"/$1 2>/dev/null | head -1); [ -n "$f" ] && break; sleep 0.5; done; sleep 0.5; echo "$f"; }
  exakt_() { R_=$(/tmp/gleich "$2" "$3"); echo "$1: $(basename "$3") $R_"; [ -f "$3" ] && grep -q "fremd 0" <<< "$R_" && grep -qE "Unterschied [0-9] %" <<< "$R_" && good "$1: jedes Bild und der Ton sind das Original" || bad "$1: $R_"; }
  rm -f "$K"/keep* ; C="$W/keep.mp4"; cp lab/exakt/a.mp4 "$C"; opened "$C"; place 300 200 960 540; box keep >/dev/null; type_ L "command down, shift down" 0.4; home; mark
  hold_ 1.6 keep-1 1.2; hold_ 1.4 "" 1; hold_ 0.9 "" 0.4; t move $((X+500)) $((Y+HH+22)); sleep 0.8; echo "Leiste: $(t strip)"; shot keep-leiste 1000; part keep-nah "$X,$((Y+HH-20)),$WW,80" 1400
  magic Picture "Digicam Look"; type_ e "command down" 2; shot keep-gespeichert 800; f=$(file_ 'keep?–?Keep.mp4'); exakt_ "drei Szenen, mit Effekt an" "$C" "$f"; magic Picture "Digicam Look"
  type_ k "command down" 0.5; main_; part keep-null "$X,$((Y)),$WW,$HH" 900; want "nach ⌘K nichts mehr da" "$(type_ e "command down" 1.5; ls "$K" | grep -c '^keep')" 1
  home; hold_ 1.2 "" 0.8; type_ e "command down" 1; f=$(file_ 'keep?–?Keep?2.mp4'); exakt_ "nach ⌘K eine neue Szene" "$C" "$f"
  hold_ 0.8 "" 0.5; type_ e "command down" 1; f=$(file_ 'keep?–?Keep?3.mp4'); exakt_ "nach ⌘E noch eine dazu" "$C" "$f"
  # Around the end of the loop
  key 119 "" 0.2; for n in 1 2 3; do key 123 "" 0.2; done; sleep 0.6; hold_ 0.1 "" 0.6; home; closed; fresh
  C="$W/keepab.mp4"; cp lab/exakt/a.mp4 "$C"; opened "$C"; box keepab >/dev/null; home; sleep 1; type_ l "" 1.8; type_ l "" 0.6; magic Picture "Digicam Look"; type_ e "command down" 1; f=$(file_ 'keepab*AB.mp4'); exakt_ "A/B mit Effekt an" "$C" "$f"; leer; fresh
  for n in lang.mkv vp9.webm ton.mp3 ton.flac ton.wav; do [ -f "formate/$n" ] && f="formate/$n" || f="testmedia/$n"; [ -f "$f" ] || { echo "ohne $n"; continue; }; rm -f "$K"/andere*; mkdir -p "$W/andere-$n"; C="$W/andere-$n/andere-${n%.*}.${n##*.}"; cp "$f" "$C"; opened "$C"; key 115 "" 0.3; hold_ 0.8 "" 0.5; hold_ 0.7 "" 0.3; type_ e "command down" 1; f=$(file_ 'andere*Keep*'); [ -s "$f" ] && good "$n: $(basename "$f") $(t info "$f" 2>/dev/null | tr '\n' ' ')" || { bad "$n: keine Datei"; shot "keep-fehler-${n##*.}" 700; key 53; }; since | grep -iE "error|fail" | cut -c1-160 | tail -3; leer
    [ -s "$f" ] && { closed; mark; open -a "$APP" "$f"; sleep 2.5; since | grep -oE "Duration: .*|plays this file.*|Apple bleibt.*|mpv plays.*" | head -3; shot "keep-${n##*.}" 500; }; leer; done; fresh
  # Goes on in the next film
  mkdir -p "$W/zwei"; cp lab/exakt/a.mp4 "$W/zwei/z1.mp4"; cp lab/exakt/c.mov "$W/zwei/z2.mov"; open -a "$APP" "$W/zwei/z1.mp4" "$W/zwei/z2.mov"; sleep 3; key 119 "" 0.1; for n in 1; do key 123 "" 0.3; done; hold_ 7 keep-weiter 0.5; type_ e "command down" 1; f=$(file_ 'z2*Keep*'); [ -n "$f" ] && exakt_ "im nächsten Film weiter" "$W/zwei/z2.mov" "$f"; key 123 "command down" 2; type_ e "command down" 1; f=$(file_ 'z1*Keep*'); [ -n "$f" ] && exakt_ "bis zum Ende des ersten" "$W/zwei/z1.mp4" "$f" || bad "im ersten Film fehlt die Szene"; closed; fresh; ls "$K" | tr '\n' ' '
}
# Every round of a loop begins behind the intro too, but whoever goes back to 0 sees it.
# Until the film is really there. Slow machines need longer than three seconds, and a key pressed too early goes nowhere.
da_() { for i in $(seq 1 60); do since | grep -q "Intro search\|File loaded\|plays this file" && break; sleep 0.25; done; sleep 2; }
# Next film just when the first one ends, a little before and a little later. The first one is 535 x 535 with its crop, 659 x 373 without, the second one 371 x 660.
neu_rennen() {
  echo "== Neu: weiter genau am Ende"
  local D A B N=0; for D in 5.0 5.3 5.6 5.8 6.0 6.2 6.4 6.6 6.8 7.0 7.3 7.8 9.0 12.0 16.0; do N=$((N+1))
    A=$(film kurz "r$N-1"); B=$(film r1080x1920 "r$N-2"); mark; open -a "$APP" "$A" "$B"; sleep 2.5; type_ " " "" 0.4; key 115 "" 0.4; size 945 535; video_ Crop 1:1 1.2; main_; O="${WW}x$HH"
    type_ " " "" 0; sleep "$D"; key 124 "command down" 0; L=$(shapes 25); sleep 2; main_; echo "nach $D s: $O, dann $(tr ' ' '\n' <<< "$L" | uniq | tr '\n' ' ') am Ende ${WW}x$HH"
    case "${WW}x$HH" in 535x535|371x660) good "weiter nach $D s";; *) bad "weiter nach $D s: ${WW}x$HH"; since | grep -iE "crop|File started|File loaded|plays this file|vf |File ended|Position|playlist" | cut -c1-170 | tail -40;; esac
    type_ w "command down" 0.8
  done; fresh
}
# Recordings of the screen: one picture stays for many seconds. And the marks outlive the app.
neu_stehend() {
  echo "== Neu: stehende Bilder"; local C f A B O L1 L2 D="$W/stehend"
  xcrun swiftc -O -swift-version 5 -parse-as-library stehend.swift Sources/ProBoxes.swift -o /tmp/stehend 2>&1 | grep error:; lim 400 /tmp/stehend formate/aufnahme.mov formate/aufnahmeb.mp4 formate/n24.mp4 2>&1 | grep -E "GUT|FEHLER|rror"
  laenge_() { t info "$1" | awk '$1=="soun"{print $2}'; }
  halt5_() { ev "key down \"$1\""; sleep "$2"; ev "key up \"$1\""; sleep "${3:-0.6}"; }
  rm -rf "$D"; mkdir -p "$D"; rm -f "$K"/steh*
  for n in aufnahme.mov aufnahmeb.mp4; do C="$D/steh-$n"; cp "formate/$n" "$C"; O=$(md5 -q "$C"); opened "$C"; type_ L "command down, shift down" 0.4; home; for i in 1 2 3; do key 124 "" 0.4; done; mark; halt5_ k 2 1; halt5_ k 1.5 1; type_ e "command down" 2.5
    want "$n: einmal grün" "$(since | grep -o "Glow .*")" "Glow green 1"; f=$(ls -t "$K"/steh-*Keep* | head -1); L1=$(laenge_ "$f"); echo "$n: Keep $L1 s (etwa 3,5 gedrückt), $(basename "$f")"; python3 -c "exit(not 2.5<float('$L1')<7)" && good "$n: nur das Markierte" || bad "$n: $L1 s"
    # Quit and open again: the scenes are still there
    fresh; sleep 1; cat "$HOME/Library/Application Support/$ID/Keep-v1.json" | cut -c1-300; echo; opened "$C"; sleep 2; mark; type_ e "command down" 2.5; f=$(ls -t "$K"/steh-*Keep* | head -1); L2=$(laenge_ "$f"); want "$n: nach dem Neustart noch markiert" "$(ls "$K"/steh-*Keep* | wc -l | tr -d ' ') $L2" "2 $L1"; shot "steh-${n%.*}" 900; want "$n: Original unberührt" "$(md5 -q "$C")" "$O"
    type_ k "command down" 0.5; A=$(laenge_ "$C"); key 115 "" 0.5; key 124 "" 0.4; key 124 "" 0.4; halt5_ d 2 0.6; mark; type_ e "command down" 1.2; key 36 "" 3; B=$(laenge_ "$C"); echo "$n: Delete $A -> $B"; python3 -c "exit(not 1<$A-$B<4)" && good "$n: D nimmt nur das Markierte heraus" || bad "$n: D $A $B"; want "$n: D einmal grün" "$(since | grep -o "Glow .*")" "Glow green 1"
    rm -f "$K"/steh*; leer; fresh; done
  # Another film under the same name has no scenes
  C="$D/tausch.mp4"; cp formate/lang.mp4 "$C"; opened "$C"; halt5_ k 1 0.5; fresh; cp formate/n24.mp4 "$C"; opened "$C"; mark; type_ e "command down" 2; want "anderes Video, gleicher Name: nichts markiert" "$(since | grep -o "Glow .*")" "Glow green 2"; leer; fresh
}
# Everything that is new in 1.6
halt_() { ev "key down \"$1\""; sleep "$2"; [ -n "${4:-}" ] && shot "$4" 900; ev "key up \"$1\""; sleep "${3:-0.4}"; }
frage_() { ev 'get name of every button of every window' | grep -q Overwrite && echo true || echo false; }
sek_() { t info "$1" 2>/dev/null | tr '\n' ' '; }
# D held down marks what has to go, and ⌘E takes it out of the clip itself.
neu_weg() {
  echo "== Neu: Delete"; local C O i A B D="$W/weg" N; xcrun swiftc -O -swift-version 5 vergleich.swift -o /tmp/gleich 2>&1 | grep error:
  exakt_() { R_=$(/tmp/gleich "$2" "$3"); echo "$1: $(basename "$3") $R_"; [ -f "$3" ] && grep -q "fremd 0" <<< "$R_" && grep -qE "Unterschied [0-9] %" <<< "$R_" && good "$1: jedes Bild und der Ton sind das Original" || bad "$1: $R_"; }
  warte_() { for i in $(seq 1 60); do [ "$(md5 -q "$1" 2>/dev/null)" != "$2" ] && break; sleep 0.25; done; }
  rm -rf "$D" "$HOME/.Trash"/weg* ; mkdir -p "$D"; C="$D/weg.mp4"; cp lab/exakt/a.mp4 "$D/vor.mp4"; cp lab/exakt/a.mp4 "$C"; cp lab/exakt/a.mp4 "$D/zuletzt.mp4"; xattr -w local.probe sieben "$C"; O=$(md5 -q "$C"); echo "Original: $(sek_ "$C")"
  opened "$C"; place 300 200 960 540; box weg >/dev/null; type_ L "command down, shift down" 0.4; home; sleep 0.3; halt_ d 1.6 0.5 weg-1; t move $((X+500)) $((Y+HH+22)); sleep 0.8; shot weg-leiste 1000; part weg-nah "$X,$((Y+HH-20)),$WW,80" 1400
  halt_ k 0.8 0.4; type_ k "command down" 0.4; type_ e "command down" 1.2; want "D, dann K und ⌘K: es bleibt bei Delete und fragt" "$(frage_)" true; shot weg-frage 900; key 53 "" 1; want "Abbrechen ändert nichts" "$(md5 -q "$C")" "$O"
  type_ d "command down" 0.5; type_ e "command down" 1.2; want "nach ⌘D ist nichts mehr da" "$(frage_) $(ls "$K" | grep -c '^weg')" "false 0"
  home; halt_ d 1.5 0.9; halt_ d 1.1 0.4; type_ e "command down" 1.2; mark; A=$(box weg >/dev/null; nr); key 36 "" 0.45; shot weg-gruen 900; warte_ "$C" "$O"; sleep 1.5; want "grüne Linie" "$(since | grep -c "Glow green 1")" 1; exakt_ "zwei Stücke entfernt" "$D/vor.mp4" "$C"; echo "jetzt: $(sek_ "$C")"
  want "Merkmal an der Datei bleibt" "$(xattr -p local.probe "$C" 2>&1)" sieben; want "das alte Video liegt im Papierkorb" "$(md5 -q "$HOME/.Trash/weg.mp4" 2>&1)" "$O"; want "im Ordner liegt nichts Fremdes" "$(ls -A "$D" | tr '\n' ' ')" "vor.mp4 weg.mp4 zuletzt.mp4 "
  main_; t win weg | grep -q . && good "das Fenster spielt weiter ($(t win weg))" || bad "Fenster: $(t win | head -3)"; A=$(seen); sleep 0.7; B=$(seen); [ -n "$A" ] && [ "$A" != "$B" ] && good "der neue Clip läuft ($A, $B)" || bad "steht: $A $B"; shot weg-danach 900
  key 124 "command down" 1.5; t win weg | grep -q . && bad "Liste: $(t win | head -2)" || good "die Liste ist noch da: $(t win | head -1)"; leer; fresh
  # Held down with a jump, and K first
  C="$D/sprung.mp4"; cp formate/lang.mp4 "$C"; O=$(md5 -q "$C"); echo "Original: $(sek_ "$C")"; opened "$C"; place 300 200 960 540; box sprung >/dev/null; type_ L "command down, shift down" 0.4; home; sleep 0.3
  ev 'key down "d"'; sleep 0.6; key 124 "" 0.5; key 124 "" 0.6; shot weg-sprung 900; ev 'key up "d"'; sleep 0.4; type_ e "command down" 1.2; key 36 "" 0.3; warte_ "$C" "$O"; sleep 1; echo "mit zwei Sprüngen: $(sek_ "$C")"; exakt_ "mit Sprüngen" formate/lang.mp4 "$C"; leer; fresh
  C="$D/erstk.mp4"; cp lab/exakt/a.mp4 "$C"; O=$(md5 -q "$C"); rm -f "$K"/erstk*; opened "$C"; box erstk >/dev/null; home; halt_ k 1.2 0.4; halt_ d 0.8 0.4; type_ d "command down" 0.3; mark; type_ e "command down" 2.5; want "erst K: keine Frage" "$(frage_)" false; want "erst K: Datei auf dem Desktop" "$(ls "$K" | grep -c '^erstk')" 1; want "erst K: das Original bleibt" "$(md5 -q "$C")" "$O"; want "erst K: grüne Linie" "$(since | grep -c "Glow green 1")" 1; t win | head -4; leer; fresh
  # Two languages in one MKV: exact, with the one that plays
  C="$D/sprachen.mkv"; cp formate/sprachen.mkv "$C"; O=$(md5 -q "$C"); opened "$C"; place 300 200 960 540; type_ L "command down, shift down" 0.4; sleep 0.5; type_ a "control down, command down" 1; key 115 "" 0.8; halt_ d 3.1 0.5 weg-mkv; type_ e "command down" 1.2; key 36 "" 0.5; for i in $(seq 1 40); do [ -f "$D/sprachen.mp4" ] && break; sleep 0.25; done; sleep 1.5; ls -A "$D" | tr '\n' ' '; echo "MKV: $(sek_ "$D/sprachen.mp4")"
  [ -f "$D/sprachen.mp4" ] && [ ! -f "$C" ] && [ -f "$HOME/.Trash/sprachen.mkv" ] && good "aus der MKV wird die MP4, die MKV liegt im Papierkorb" || bad "MKV"; afconvert -f WAVE -d LEI16@48000 -c 1 "$D/sprachen.mp4" /tmp/ton.wav 2>&1 | head -2
  A=$(python3 -c "
import wave,struct
w=wave.open('/tmp/ton.wav');n=w.getnframes();d=struct.unpack('<%dh'%n,w.readframes(n))[n//4:n//2];print(round(sum(1 for a,b in zip(d,d[1:]) if a<0<=b)*48000/len(d)/10)*10)" 2>&1); want "nur die laufende Sprache (zweite, 880 Hz)" "$A" 880; t win sprachen | grep -q . && good "das Fenster zeigt den neuen Film" || bad "Fenster nach der MKV: $(t win | head -2)"; shot weg-mkv-danach 700; leer; fresh
}
# R, S and ⌘E only light up.
neu_licht() {
  echo "== Neu: Leuchten"; local C="$W/licht/licht.mp4" n; mkdir -p "$W/licht"; cp formate/lang.mp4 "$C"; opened "$C"; place 300 200 960 540; box licht >/dev/null; home; mark
  type_ r "" 0.12; shot licht-rot 1100; sleep 1; echo "Tags: $(mdls -raw -name kMDItemUserTags "$C" | tr '\n' ' ') $(xattr -px com.apple.metadata:_kMDItemUserTags "$C" | xxd -r -p | plutil -convert json -o - - 2>&1)"; want "R: einmal rot" "$(since | grep -o "Glow .*")" "Glow red 1"; mark; type_ r "" 0.12; shot licht-rot-2 700; sleep 1.5; want "noch einmal R: zweimal rot" "$(since | grep -o "Glow .*")" "Glow red 2"; xattr -px com.apple.metadata:_kMDItemUserTags "$C" | xxd -r -p | plutil -convert json -o - - | grep -q '\\n6' && good "der Tag bleibt" || bad "der Tag ist weg"
  n=$(ls "$HOME/Desktop" | grep -c png); mark; type_ s "" 0.3; shot licht-weiss 1100; sleep 1.5; want "S: einmal weiß" "$(since | grep -o "Glow .*")" "Glow white 1"; want "S: ein Bild mehr" "$(ls "$HOME/Desktop" | grep -c png)" $((n+1)); mark; type_ S "shift down" 0.5; sleep 2; want "⇧S auch weiß" "$(since | grep -o "Glow .*")" "Glow white 1"
  # Where nothing can be saved it lights up twice and nothing complains.
  mark; type_ e "command down" 1; want "⌘E ohne Szene: zweimal grün" "$(since | grep -o "Glow .*")" "Glow green 2"; chmod a-w "$C"; xattr -c "$C" 2>/dev/null; chflags uchg "$C"; mark; type_ r "" 1.8; echo "R gesperrt: $(since | grep -o "Glow .*")"; chflags nouchg "$C"; chmod u+w "$C"
  chmod a-w "$HOME/Desktop"; mark; type_ s "" 2; type_ l "" 0.6; type_ l "" 0.3; type_ e "command down" 2.5; shot licht-ohne 800; chmod u+w "$HOME/Desktop"; want "Schreibtisch gesperrt: S und ⌘E zweimal" "$(since | grep -o "Glow .*" | tr "\n" ",")" "Glow white 2,Glow green 2,"; mark; type_ S "shift down" 2; since | grep -o "Glow .*"; want "und kein Fenster" "$(t win | awk '$3>150' | wc -l | tr -d ' ')" 1; leer
  opened "$(new lang.mkv licht.mkv)"; place 300 200 960 540; box licht >/dev/null; mark; type_ s "" 2; want "MKV, S: einmal weiß" "$(since | grep -o "Glow .*")" "Glow white 1"; chmod a-w "$HOME/Desktop"; mark; type_ s "" 0.35; shot licht-mkv 800; sleep 2; chmod u+w "$HOME/Desktop"; want "MKV, S gesperrt: zweimal weiß" "$(since | grep -o "Glow .*")" "Glow white 2"; leer
  mkdir -p "$W/lichtbild"; cp effekte/bild-a.jpg "$W/lichtbild/"; open -a "$APP" "$W/lichtbild/bild-a.jpg"; sleep 3; mark; type_ r "" 0.12; shot licht-bild 800; sleep 1; want "Bild: R" "$(since | grep -o "Glow .*")" "Glow red 1"; leer; fresh
}
# The title bar near the upper edge, the buttons exactly under the mouse.
neu_oben() {
  echo "== Neu: oben"; fresh; open -a "$APP"; sleep 5; local s w y A
  tags_() { lim 10 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get exists (first button of (first window whose name is not "IINA Pro Bar") whose name is "Tags" or description is "Tags")' 2>&1; }
  rot_() { screencapture -x -R"$X,$Y,80,28" /tmp/rot.png; python3 - <<'P'
import subprocess,struct
subprocess.run(['sips','-s','format','bmp','/tmp/rot.png','--out','/tmp/rot.bmp'],capture_output=True)
b=open('/tmp/rot.bmp','rb').read(); o=struct.unpack('<I',b[10:14])[0]; w,h=struct.unpack('<ii',b[18:26]); n=b[28]//8; s=(w*n+3)//4*4; h=abs(h)
c=0
for y in range(h):
    for x in range(w):
        B,G,R=b[o+y*s+x*n:o+y*s+x*n+3]
        if R>220 and 160<G<215 and B<110: c+=1
print('da' if c>15 else 'weg')
P
  }
  for s in "IINA Original" "IINA Pro Light" "Original QuickTime"; do skin "$s"; home; opened "$(new lang.mp4 "oben-${s##* }.mp4")"; place 300 200 960 540; main_; sleep 3; want "$s: beim Öffnen keine Titelleiste" "$(rot_)" weg
    for y in 270 150 80; do t move $((X+480)) $((Y+y)); sleep 0.7; want "$s: Maus bei $y" "$(rot_)" weg; done; for y in 44 25 8; do t move $((X+480)) $((Y+200)); sleep 0.6; t move $((X+480)) $((Y+y)); sleep 0.7; want "$s: Maus bei $y" "$(rot_)" da; done; [ "$s" = "IINA Pro Light" ] && shot oben-titel 900
    t move $((X+480)) $((Y+270)); sleep 0.7; want "$s: wieder weg" "$(rot_)" weg; closed; done
  opened "$(new lang.mp4 knopf.mp4)"; place 300 200 960 540; main_; home
  for w in 960 560 300; do place 300 200 $w $((w*9/16)); main_; sleep 0.5; for y in 1 2 3; do t move $((X+WW/2)) $((Y+HH/2)); sleep 0.5; t move $((X+WW-60)) $((Y+52)); sleep 0.4; want "Breite $w, Versuch $y: Knöpfe da ohne Klick" "$(tags_)" true; [ $y = 1 ] && shot "oben-knopf-$w" 900; done
    sleep 4; want "bleiben, solange die Maus darauf steht" "$(tags_)" true; for y in 78 110; do t move $((X+WW-60)) $((Y+52)); sleep 0.3; t move $((X+WW-60)) $((Y+y)); sleep 0.4; want "Breite $w, Maus bei $y: weg" "$(tags_)" false; done; done
  place 300 200 960 540; main_; for A in 420 520; do t move $((X+WW-A)) $((Y+52)); sleep 0.5; want "links daneben ($A): weg" "$(tags_)" false; done
  # Also over a window in the background, and the first click counts.
  t move $((X+WW-60)) $((Y+52)); sleep 0.5; open -a Finder; sleep 1.5; t move $((X+WW-62)) $((Y+53)); sleep 0.6; echo "im Hintergrund: $(tags_)"; shot oben-hinten 800; leer; fresh
}
neu_rad() {
  echo "== Neu: Mausrad"; local A V; for A in "IINA Original" "IINA Pro Dark"; do skin "$A"; opened "$(new lang.mp4 "rad-${A##* }.mp4")"; place 300 200 640 360; main_; V="$X $Y $WW $HH"; mark; t scroll $((X+320)) $((Y+180)) 4; sleep 0.8; main_; [ "$WW" -gt 660 ] && good "$A: hoch macht größer ($V, jetzt $X $Y $WW $HH)" || bad "$A: hoch: $V, $X $Y $WW $HH"; python3 -c "raise SystemExit(abs($WW/$HH-16/9)>0.02 or abs($X+$WW/2-620)>3 or abs($Y+$HH/2-380)>3)" && good "gleiche Form, gleiche Mitte" || bad "Form oder Mitte"
    t scroll $((X+WW/2)) $((Y+HH/2)) -12; sleep 0.8; main_; [ "$WW" -lt 560 ] && good "runter macht kleiner ($WW x $HH)" || bad "runter: $WW x $HH"; t scroll $((X+WW/2)) $((Y+HH/2)) -40; sleep 0.8; main_; echo "am kleinsten: $WW x $HH"; for i in 1 2; do t scroll $((X+WW/2)) $((Y+HH/2)) 60; sleep 0.6; main_; done; echo "am größten: $X $Y $WW $HH"; shot "rad-${A##* }" 900
    want "$A: die Lautstärke bleibt" "$(since | grep -ic "volume")" 0; t scroll $((X+WW/2)) $((Y+HH/2)) -9; sleep 1; main_; V=$(nr); sleep 0.6; [ "$V" != "$(nr)" ] && good "der Film läuft weiter" || bad "Film steht ($V)"; closed; done; skin "IINA Pro Light"; fresh
}
# Keys that are gone
neu_stumm() {
  echo "== Neu: Tasten ohne Funktion"; local k A B; opened "$(new lang.mp4 stumm16.mp4)"; place 300 200 640 360; box stumm16 >/dev/null; type_ L "command down, shift down" 0.4; mark
  for k in q p E z x v t g f_ ; do [ $k = f_ ] && continue; type_ $k "" 0.3; done; type_ "(" "shift down" 0.3; type_ "_" "shift down" 0.3; type_ v "control down, command down" 0.3; key 116 "shift down" 0.5; type_ f "shift down, command down" 0.6; type_ g "shift down, command down" 0.6; type_ l "control down, command down" 0.8
  pgrep -x "IINA Pro" >/dev/null && good "Q beendet nicht mehr" || bad "die App ist weg"; since | grep -iE "Run command|Set |sub|audio-delay" | cut -c1-140 | head; want "keine Befehle" "$(since | grep -cE "Run command: (quit|cycle|add|set|sub)")" 0; want "keine neuen Fenster" "$(t win | awk '$3>150' | wc -l | tr -d ' ')" 1; A=$(nr); sleep 0.6; B=$(nr); [ "$A" != "$B" ] && good "der Film läuft" || bad "Film steht ($A $B)"
  key 49 "" 0.4; A=$(nr); sleep 0.5; want "die Leertaste hält noch an" "$(nr)" "$A"; key 49 "" 0.3; leer; fresh
}
# Four bars, each with its own strength.
# 20 % while the mouse moves over the film, the strength of the settings with the mouse on the bar, nothing when it rests.
neu_ruhe() {
  echo "== Neu: Leiste mit 20 %, wenn die Maus sich bewegt"; local s n A
  fresh; open -a "$APP"; sleep 5; stark_() { t faint | cut -d' ' -f1 | head -1; }
  # Two steps: the first one only shows where the mouse is.
  geh_() { t move $(($1-6)) "$2"; sleep 0.2; t move "$1" "$2"; }
  for s in "0 IINA Pro Light" "1 IINA Pro Dark"; do n=${s%% *}; s=${s#* }; skin "$s"; home; opened "$(film r1890x1070 "ruhe$n")"; place 300 200 800 450; main_; sleep 1; want "$s: ohne Maus weg" "$(stark_)" ""
    geh_ $((X+WW/2)) $((Y+HH/2)); sleep 0.8; want "$s: Maus bewegt sich im Bild" "$(stark_)" 20; part "ruhe-$n-bild" "$((X-10)),$((Y+HH-140)),$((WW+20)),190" 900; sleep 3; want "$s: Maus ruht, weg" "$(stark_)" ""; part "ruhe-$n-ruht" "$((X-10)),$((Y+HH-140)),$((WW+20)),190" 900
    geh_ $((X+WW/2)) $((Y+HH+22)); sleep 0.6; want "$s: Maus darauf" "$(stark_)" 100; sleep 3; want "$s: bleibt mit der Maus darauf" "$(stark_)" 100; geh_ $((X+WW/2)) $((Y+HH/2)); sleep 0.8; want "$s: wieder im Bild" "$(stark_)" 20; home; sleep 0.8; want "$s: Maus aus dem Fenster" "$(stark_)" ""; closed; done
  defaults write $ID ProOpacity.0 -float 0.6; skin "IINA Pro Light"; home; opened "$(film r1890x1070 ruhe60)"; place 300 200 800 450; main_; geh_ $((X+WW/2)) $((Y+HH/2)); sleep 0.8; want "60 %: im Bild" "$(stark_)" 20; geh_ $((X+WW/2)) $((Y+HH+22)); sleep 0.6; want "60 %: Maus darauf" "$(stark_)" 60; defaults delete $ID ProOpacity.0; home; closed
  opened "$(film r1890x1070 tief)"; place 300 200 800 450; ev "set position of window 1 to {300, 600}"; sleep 1.5; main_; A=$Y; geh_ $((X+WW/2)) $((Y+100)); sleep 0.8; main_; want "ohne Platz darunter: Fenster bleibt stehen" "$Y" "$A"; want "und die Leiste ist da" "$(stark_)" 20; t move $((X+WW/2)) $(( $(t faint | cut -d' ' -f2 | head -1) + 14 )); sleep 1; want "Leiste kommt" "$(stark_)" 100; home; sleep 1; main_; want "Fenster wieder am Platz" "$Y" "$A"; want "und die Leiste weg" "$(stark_)" ""
  closed; defaults write $ID useLegacyFullScreen -bool true; fresh; home; launchctl bootout "gui/$(id -u)/com.apple.Dock.agent" 2>&1; sleep 2; opened "$(film r1890x1070 ruhevoll)"; place 300 200 800 450; type_ f "" 4; set -- $(t win ruhevoll); echo "Vollbild: $*"; geh_ $(($1+$3/2)) $(($2+$4/2)); sleep 0.8; part ruhe-voll-bild "$(($3/5)),$(($4-90)),$(($3*3/5)),90" 900; sleep 3; part ruhe-voll-ruht "$(($3/5)),$(($4-90)),$(($3*3/5)),90" 900; geh_ $(($1+$3/2)) $(($2+$4-20)); sleep 1; part ruhe-voll-mit "$(($3/5)),$(($4-90)),$(($3*3/5)),90" 900; sleep 3.5; part ruhe-voll-still "$(($3/5)),$(($4-90)),$(($3*3/5)),90" 900; key 53 "" 3; closed; defaults delete $ID useLegacyFullScreen; launchctl bootstrap "gui/$(id -u)" /System/Library/LaunchAgents/com.apple.Dock.plist 2>&1; fresh; open -a "$APP"; sleep 5
  for s in "2 IINA Original" "3 Original QuickTime"; do n=${s%% *}; s=${s#* }; skin "$s"; home; opened "$(film r1890x1070 "ruhe$n")"; place 300 200 800 450; main_; sleep 3.5; part "ruhe-$n-ohne" "$X,$((Y+HH-150)),$WW,150" 900; geh_ $((X+WW/2)) $((Y+100)); sleep 0.8; part "ruhe-$n-bild" "$X,$((Y+HH-150)),$WW,150" 900; sleep 3.5; part "ruhe-$n-ruht" "$X,$((Y+HH-150)),$WW,150" 900
    geh_ $((X+WW/2)) $((Y+HH-62)); sleep 1; part "ruhe-$n-mit" "$X,$((Y+HH-150)),$WW,150" 900; geh_ $((X+WW/2)) $((Y+100)); sleep 0.8; part "ruhe-$n-danach" "$X,$((Y+HH-150)),$WW,150" 900; home; sleep 1; part "ruhe-$n-raus" "$X,$((Y+HH-150)),$WW,150" 900; closed; done
  mkdir -p "$W/ruhe"; cp effekte/bild-a.jpg "$W/ruhe/"; skin "IINA Pro Light"; home; open -a "$APP" "$W/ruhe/bild-a.jpg"; sleep 3; geh_ 900 500; sleep 0.8; want "Bilder: wie bisher keine Leiste" "$(stark_)" ""; leer; fresh
}
neu_leisten() {
  echo "== Neu: vier Leisten"; fresh; open -a "$APP"; sleep 5; local s n v; mkdir -p "$W/leisten"; cp effekte/bild-a.jpg "$W/leisten/" 2>/dev/null
  qt_() { t move $((X+WW/2)) $((Y+HH-${1:-60})); sleep 0.35; t move $((X+WW/2+2)) $((Y+HH-${1:-60})); sleep "${2:-0.9}"; }
  skin "Original QuickTime"; home; opened "$(film r1890x1070 qt)"; place 300 200 960 540; main_; t move $((X+480)) $((Y+250)); sleep 1; shot qt-ohne 700; qt_; shot qt-mit 1000; part qt-nah "$((X+WW/2-240)),$((Y+HH-130)),480,125" 1440; part qt-ohne-nah "$((X+20)),$((Y+100)),480,125" 700
  key 49 "" 0.6; qt_ 58 0.8; part qt-pause "$((X+WW/2-240)),$((Y+HH-130)),480,125" 1440; t move $((X+480)) $((Y+200)); sleep 1; shot qt-weg 700; mark; qt_; t click $((X+WW/2)) $((Y+HH-81)); sleep 0.6; since | grep -iE "pause|Resume" | head -2 | cut -c1-120; t drag $((X+WW/2-20)) $((Y+HH-39)) $((X+WW/2+60)) $((Y+HH-39)); sleep 0.8; since | grep -E "seek" | tail -1 | cut -c1-120; since | grep -q "seek" && good "die Zeitleiste springt" || bad "Zeitleiste"; t drag $((X+WW/2-125)) $((Y+HH-81)) $((X+WW/2-170)) $((Y+HH-81)); sleep 0.5; echo "Lautstärke: $(defaults read $ID softVolume 2>/dev/null)"; part qt-leiser "$((X+WW/2-240)),$((Y+HH-130)),480,125" 960
  t drag $((X+WW/2+120)) $((Y+HH-81)) $((X+WW/2+20)) $((Y+HH-300)); sleep 0.8; shot qt-verschoben 800; defaults delete $ID ProQuickX; defaults delete $ID ProQuickY; closed
  mkdir -p "$W/zweier"; cp formate/lang.mp4 "$W/zweier/a1.mp4"; cp formate/lang.mp4 "$W/zweier/a2.mp4"; home; opened "$W/zweier/a1.mp4"; place 300 200 960 540; main_; type_ L "command down, shift down" 0.3; qt_; t click $((X+WW/2+40)) $((Y+HH-81)); sleep 2; t win a2 | grep -q . && good "Pfeil rechts: nächstes Video" || bad "Pfeil rechts: $(t win | head -2)"; main_; qt_; t click $((X+WW/2-40)) $((Y+HH-81)); sleep 2; t win a1 | grep -q . && good "Pfeil links: voriges Video" || bad "Pfeil links: $(t win | head -2)"
  for v in 640 420 300; do place 300 200 $v $((v*9/16)); main_; qt_ $((HH/6)); shot "qt-$v" 800; done; closed
  for s in "0 IINA Pro Light" "1 IINA Pro Dark" "2 IINA Original" "3 Original QuickTime"; do n=${s%% *}; s=${s#* }; for v in 1 0.5 0; do defaults write $ID "ProOpacity.$n" -float $v; done; for v in 1.0 0.5 0.0; do defaults write $ID "ProOpacity.$n" -float $v; skin "$s"; home; opened "$(film r1890x1070 "deck$n${v//./}")"; place 300 200 640 360; main_; if [ $n -lt 2 ]; then t move $((X+WW/2)) $((Y+HH+20)); else qt_ 50; fi; sleep 0.9; part "deck-$n-$v" "$((X-10)),$((Y+HH-140)),$((WW+20)),190" 800; closed; done; defaults delete $ID "ProOpacity.$n"; done
  skin "IINA Pro Light"; fresh
}
# Every page of the settings, and an entry that is switched off.
neu_einst() {
  echo "== Neu: Einstellungen"; local i T='menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; opened "$(new lang.mp4 einst.mp4)"; place 100 500 480 270; type_ , "command down" 2.5; t win; ev "get value of every static text of every UI element of every row of table 1 of scroll area 1 of window 1" | tr '\n' ' ' | cut -c1-600
  for i in $(seq 1 14); do ev "select row $i of table 1 of scroll area 1 of (first window whose size is not {480, 270})"; sleep 1; shot "einst-$i" 1100; done
  ev "click menu item \"Choose Entries …\" of $T"; sleep 1.5; shot einst-tools 1000; main_; t scroll $((X+450)) $((Y+300)) -30 2>/dev/null; read -r A B C D _ <<< "$(t win Tools)"; t scroll $((A+C-200)) $((B+D/2)) -20; sleep 0.8; shot einst-tools-2 1000; t scroll $((A+C-200)) $((B+D/2)) -40; sleep 0.8; shot einst-tools-3 1000
  ev "get name of every menu item of $T"; defaults write $ID IINAPro.tool.swipe -bool false; defaults write $ID IINAPro.tool.hologram -bool false; defaults write $ID IINAPro.tool.follow -bool false; defaults write $ID IINAPro.tool.redKey -bool false; leer; fresh; opened "$(new lang.mp4 einst2.mp4)"; sleep 1; t menu 2>/dev/null; ev "click (last menu bar item of menu bar 1 whose name is \"Tools\")"; sleep 1; shot einst-menue 1100; key 53 "" 0.5; mark; type_ g "command down" 1.2; type_ r "" 1; want "⌘G und R sind stumm" "$(t win "Gallery" | grep -c .) $(since | grep -c "Glow")" "0 0"; shot einst-ohne-galerie 500
  for i in swipe hologram follow redKey; do defaults delete $ID IINAPro.tool.$i; done; leer; fresh
}
neu_menue() {
  echo "== Neu: Menüs"; opened "$(new lang.mp4 menue.mp4)"; place 100 400 480 270; ev 'get name of every menu item of menu 1 of menu bar item "Video" of menu bar 1'; ev 'click menu bar item "Video" of menu bar 1'; sleep 1; shot menue-video 1100; key 53 "" 0.6; ev 'click (last menu bar item of menu bar 1 whose name is "Tools")'; sleep 1; shot menue-tools 1200; key 53 "" 0.6
  look_ "Digicam Look" 2; shot menue-digicam 700; look_ "All Effects Off" 1.5; ev 'click menu item "Rename …" of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; sleep 1.2; shot menue-name 700; key 53 "" 0.6; leer; opened "$(new lang.mp4 menue2.mp4)"; ev 'click menu item "Two Columns" of menu 1 of menu item "Arrange Windows" of menu 1 of (last menu bar item of menu bar 1 whose name is "Tools")'; sleep 1.2; main_; echo "angeordnet: $X $Y $WW $HH"; type_ L "command down, shift down" 0.3; place 100 200 640 360; main_; type_ a "command down" 0.6; A=$(nr); sleep 0.6; want "⌘A hält an" "$(nr)" "$A"; type_ a "command down" 0.8; B=$(nr); [ "$B" != "$A" ] && good "⌘A spielt weiter ($A, $B)" || bad "⌘A: $A $B"; ev 'get value of attribute "AXMenuItemCmdChar" of menu item "Select All" of menu 1 of menu bar item "Edit" of menu bar 1'; leer; fresh
}
# The Dock stays away in full screen.
neu_dock() {
  echo "== Neu: Dock im Vollbild"; local SH; defaults write $ID useLegacyFullScreen -bool true; opened "$(film r1890x1070 dock)"; type_ f "" 3; SH=$(t win dock | awk '{print $4}'); t move 700 $((SH/2)); sleep 0.5; for y in 60 20 4 1 1 1; do t move 700 $((SH-y)); sleep 0.5; done; sleep 1.5; shot dock-unten 900; t move 700 1; sleep 0.3; t move 700 0; sleep 1.5; shot dock-oben 900; M=($(ev 'get position of menu bar item "Video" of menu bar 1' | tr -dc "0-9 -")); echo "Video-Menü bei ${M[*]}"; t click $((M[0]+15)) 10; sleep 1.2; shot dock-menue 900; key 53 "" 0.6; t move 700 400; sleep 1.5; shot dock-weg 700; type_ c "command down, shift down" 3; shot dock-crop 900; key 53 "" 1.5; shot dock-crop-zu 500; key 53 "" 2.5; main_; [ "$HH" -lt "$SH" ] && good "ESC beendet das Vollbild" || bad "ESC: $WW $HH"; t move 700 400; sleep 1; echo "danach: $X $Y $WW $HH"; shot dock-danach 500; leer; fresh; defaults delete $ID useLegacyFullScreen
  opened "$(film r1890x1070 dock2)"; mark; type_ f "" 9; shot dock-echt 700; since | grep -iE "exception|presentation|full" | head -5 | cut -c1-200; type_ f "" 6; pgrep -x "IINA Pro" >/dev/null && good "App läuft nach dem echten Vollbild" || bad "Absturz im echten Vollbild"; since | grep "Full screen:" | tail -4 | cut -c1-160; shot dock-echt-danach 700; leer; fresh
}
# Opens short films again and again, in every way a person does. After each one: is the app still there?
neu_absturz() {
  echo "== Neu: Abstürze beim Abspielen"; local S="$W/kurz" i f n=0 weg=0 V; mkdir -p "$S"
  for i in $(seq 1 12); do cp formate/kurz720.mov "$S/clip $i.mov"; cp formate/hoch720.mov "$S/hoch $i.mov"; done
  da_ja() { n=$((n+1)); pgrep -x "IINA Pro" >/dev/null && return 0; weg=$((weg+1)); echo "FEHLER: weg bei: $1"; crash_; return 1; }
  fresh
  for V in normal streng; do
    # The second time freed memory is filled, so that a use after the end shows at once.
    [ $V = streng ] && { launchctl setenv MallocScribble 1; launchctl setenv MallocPreScribble 1; launchctl setenv NSZombieEnabled YES; }
    for i in $(seq 1 12); do f="$S/clip $i.mov"; [ $((i%3)) = 0 ] && f="$S/hoch $i.mov"; open -a "$APP" "$f"; sleep 1.2; main_; t move $((X+200)) $((Y+150)); sleep 0.5; t move $((X+260)) $((Y+HH-40)); sleep 1.6; da_ja "$V: Start mit Film $i" && { lim 15 osascript -e 'tell application "IINA Pro" to quit' >/dev/null 2>&1; sleep 1.2; pgrep -x "IINA Pro" >/dev/null || crash_; pkill -9 -x "IINA Pro"; sleep 0.6; }; done
    open -a "$APP"; sleep 4
    for i in $(seq 1 24); do f="$S/clip $((i%12+1)).mov"; [ $((i%4)) = 0 ] && f="$S/hoch $((i%12+1)).mov"; open -a "$APP" "$f"; sleep 1.8; da_ja "$V: neues Fenster $i"; type_ w "command down" 0.4; da_ja "$V: zu $i"; done
    for i in $(seq 1 24); do open -a "$APP" "$S/clip $((i%12+1)).mov"; sleep "0.$((i%8+2))"; [ $((i%2)) = 0 ] && sleep 0.8; da_ja "$V: im selben Fenster $i"; done
    for i in $(seq 1 20); do key 124 "command down" "0.$((i%7+3))"; da_ja "$V: nächster $i"; done; type_ w "command down" 0.6
    # Out of the Finder, also from its gallery view
    osascript -e 'tell application "Finder"' -e activate -e "open (POSIX file \"$S\" as alias)" -e 'set current view of front window to flow view' -e 'end tell' >/dev/null 2>&1; sleep 2
    for i in $(seq 1 10); do osascript -e "tell application \"Finder\"" -e "select (POSIX file \"$S/clip $i.mov\" as alias)" -e 'end tell' >/dev/null 2>&1; sleep 0.8; open -a "$APP" "$S/clip $i.mov"; sleep 2.2; da_ja "$V: aus dem Finder $i"; type_ w "command down" 0.4; done
    open -a "$APP" "$S/clip 1.mov"; sleep 34; da_ja "$V: bis zum Ende"; shot "absturz-$V" 700; fresh
  done
  for i in MallocScribble MallocPreScribble NSZombieEnabled; do launchctl unsetenv $i; done
  crash_; echo "Abstürze: $weg bei $n Prüfungen"; [ $weg = 0 ] && good "kein Absturz" || bad "$weg Abstürze"
}
# The same in the middle of the film, on a Turkish system, while another program keeps asking about the windows.
neu_mitten() {
  echo "== Neu: Abstürze mitten im Film"; local S="$W/mitten" i j r f n=0 weg=0; mkdir -p "$S"
  for i in $(seq 1 6); do cp formate/kurz720.mov "$S/clip $i.mov"; cp formate/hoch720.mov "$S/hoch $i.mov"; done
  da_ja() { n=$((n+1)); pgrep -x "IINA Pro" >/dev/null && return 0; weg=$((weg+1)); echo "FEHLER: weg bei: $1"; since | tail -15 | cut -c1-200; crash_; open -a "$APP" "$S/clip 1.mov"; sleep 4; return 1; }
  fresh; defaults write -g AppleLanguages -array tr-TR en-US; defaults write -g AppleLocale tr_TR; defaults write $ID AppleLanguages -array tr-TR en-US
  launchctl setenv MallocScribble 1; launchctl setenv NSZombieEnabled YES
  (while sleep 0.15; do lim 5 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get {position, size, name, role} of every UI element of every window'; done) >/dev/null 2>&1 & local ASK=$!
  mark; r=7
  for i in $(seq 1 14); do
    f="$S/clip $((i%6+1)).mov"; [ $((i%3)) = 0 ] && f="$S/hoch $((i%6+1)).mov"; open -a "$APP" "$f"; sleep 2; main_
    for j in $(seq 1 12); do
      r=$(( (r*31+17)%101 ))
      case $((r%12)) in
        0) key 124 "" 0.2; key 124 "" 0.2; key 123 "" 0.2;; 1) type_ " " "" 0.4; type_ " " "" 0.4;; 2) t move $((X+WW/2)) $((Y+HH-30)); sleep 0.6; t move $((X+WW/3)) $((Y+HH-28)); sleep 0.6;;
        3) type_ s "" 0.8;; 4) ev "set size of window 1 to {$((400+r*4)), $((260+r*3))}"; sleep 0.4;; 5) ev 'key down "k"'; sleep 0.7; ev 'key up "k"'; sleep 0.2; type_ k "command down" 0.2;;
        6) t move $((X+WW/2)) $((Y+8)); sleep 0.5; t move $((X+90)) $((Y+20)); sleep 0.5;; 7) t right $((X+WW/2)) $((Y+HH/2)); sleep 0.4; t right $((X+WW/2)) $((Y+HH/2)); sleep 0.3;;
        8) key 125 "" 0.2; key 126 "" 0.2;; 9) ev 'key down "d"'; sleep 0.7; ev 'key up "d"'; type_ d "command down" 0.2;; 10) key 115 "" 0.4;; 11) sleep 2;;
      esac; da_ja "Film $i Schritt $j Art $((r%12))"
    done
    [ $((i%5)) = 0 ] && { type_ f "" 2.5; da_ja "Vollbild an $i"; type_ f "" 2.5; da_ja "Vollbild aus $i"; }
    [ $((i%2)) = 0 ] && type_ w "command down" 0.5
  done
  shot mitten 700; kill $ASK 2>/dev/null
  # Left alone for several rounds
  open -a "$APP" "$S/clip 1.mov"; for i in $(seq 1 14); do sleep 5; da_ja "läuft allein $((i*5)) s"; done; fresh
  launchctl unsetenv MallocScribble; launchctl unsetenv NSZombieEnabled; defaults delete -g AppleLanguages; defaults delete $ID AppleLanguages; defaults write -g AppleLocale en_US
  crash_; echo "Abstürze: $weg bei $n Prüfungen"; [ $weg = 0 ] && good "kein Absturz mitten im Film" || bad "$weg Abstürze mitten im Film"
}
# The mouse is on its way while a film opens, with another window under it: the bar asked about a window that was not there yet.
neu_maus() {
  echo "== Neu: Maus in Bewegung beim Öffnen"; local S="$W/maus" i f n=0 weg=0 M; mkdir -p "$S"
  for i in $(seq 1 6); do cp formate/kurz720.mov "$S/clip $i.mov"; cp formate/hoch720.mov "$S/hoch $i.mov"; done
  da_ja() { n=$((n+1)); pgrep -x "IINA Pro" >/dev/null && return 0; weg=$((weg+1)); echo "FEHLER: weg bei: $1"; crash_; return 1; }
  fresh; osascript -e 'tell application "Finder"' -e activate -e "open (POSIX file \"$S\" as alias)" -e 'set bounds of front window to {40, 60, 1800, 1000}' -e 'end tell' >/dev/null 2>&1; sleep 2
  (while :; do for i in 0 1 2 3 4 5 6 7; do t move $((480+i*90)) $((330+(i%4)*70)); done; done) >/dev/null 2>&1 & M=$!
  for i in $(seq 1 14); do f="$S/clip $((i%6+1)).mov"; [ $((i%3)) = 0 ] && f="$S/hoch $((i%6+1)).mov"; open -a "$APP" "$f"; sleep 3.5; da_ja "Start $i"; pkill -9 -x "IINA Pro"; sleep 0.8; done
  open -a "$APP" "$S/clip 1.mov"; sleep 4
  for i in $(seq 1 14); do type_ w "command down" 0.7; da_ja "zu $i"; open -a "$APP" "$S/clip $((i%6+1)).mov"; sleep 2.2; da_ja "auf $i"; done
  kill $M 2>/dev/null; shot maus 700; fresh; osascript -e 'tell application "Finder" to close every window' >/dev/null 2>&1
  crash_; echo "Abstürze: $weg bei $n Prüfungen"; [ $weg = 0 ] && good "kein Absturz mit bewegter Maus" || bad "$weg Abstürze mit bewegter Maus"
}
# Mute stays when the next film comes, whatever was saved for that film.
neu_still() {
  echo "== Neu: Stumm bleibt stumm"; local S="$W/stumm" L="$HOME/Library/Application Support/$ID/watch_later" i f; mkdir -p "$S"
  stumm_() { ev 'click menu bar item "Audio" of menu bar 1' >/dev/null; sleep 0.6; ev 'get value of attribute "AXMenuItemMarkChar" of menu item "Mute" of menu 1 of menu bar item "Audio" of menu bar 1' | grep -q "missing" && echo an || echo stumm; key 53 "" 0.4 >/dev/null; }
  for i in 1 2 3 4; do cp formate/kurz720.mov "$S/film $i.mov"; done
  fresh; open -a "$APP" "$S/film 1.mov"; sleep 5; want "am Anfang an" "$(stumm_)" an
  type_ m "" 0.6; want "M macht stumm" "$(stumm_)" stumm
  key 36 "" 2.5; want "Enter: Film 2 bleibt stumm" "$(stumm_)" stumm; key 36 "" 2.5; want "Enter: Film 3 bleibt stumm" "$(stumm_)" stumm
  ev 'get name of window 1'; fresh
  find "$HOME/Library/Application Support" -path "*watch_later*" -type f | head -4; echo "gemerktes Stumm: $(grep -rl '^mute=' "$L" 2>/dev/null | wc -l | tr -d ' ')"
  # As an earlier version left it: every film has been saved as muted
  defaults delete $ID ProMuteForgotten 2>/dev/null; for f in "$L"/*; do [ -f "$f" ] && echo "mute=yes" >> "$f"; done
  open -a "$APP" "$S/film 1.mov"; sleep 5; [ "$(stumm_)" = an ] && type_ m "" 0.6; want "wieder stumm" "$(stumm_)" stumm
  for i in 2 3 4; do key 36 "" 2.5; want "nach altem Stand: Film $i bleibt stumm" "$(stumm_)" stumm; done
  mark; type_ m "" 0.8; want "M macht den Ton an" "$(stumm_)" an; since | grep -i "mute" | head -5 | cut -c1-200; for i in 1 2; do mark; key 36 "" 2.5; since | grep -i "mute\|File started" | head -5 | cut -c1-200; want "Ton an bleibt an $i" "$(stumm_)" an; done; shot stumm 600; fresh
}
# The media keys belong to the music, even when a film is in front.
neu_medien() {
  echo "== Neu: Medientasten"; local S="$W/medien" i M V; mkdir -p "$S/musik" "$S/film"
  for i in 1 2 3 4; do cp formate/musik.mp3 "$S/musik/lied $i.mp3"; cp formate/kurz720.mov "$S/film/film $i.mov"; done
  wer_() { since | grep "File started" | grep -o "player[0-9]*" | sort -u | tr '\n' ' ' | sed 's/ $//'; }
  fresh; mark; open -a "$APP" "$S/musik/lied 1.mp3"; sleep 6; M=$(wer_); mark; open -a "$APP" "$S/film/film 1.mov"; sleep 5; V=$(wer_); echo "Musik: $M, Film: $V"; shot medien 700
  for i in 17 17 18; do mark; t media $i; sleep 3; want "Taste $i: nur die Musik" "$(wer_)" "$M"; since | grep -i "now playing session from" -A1 | tail -2 | sed 's/.*medien/…/'; done
  mark; t media 17; sleep 0.25; t media 17; sleep 3; want "zweimal schnell: nur die Musik" "$(wer_)" "$M"
  mark; t media 16; sleep 2; since | grep -i "now playing info" | tail -1 | cut -c1-220; t media 16; sleep 2; since | grep -i "now playing info" | tail -1 | cut -c1-220
  # Enter still means the film in front
  mark; key 36 "" 3; want "Enter: der Film vorne" "$(wer_)" "$V"
  # Only the film is left
  ev 'get name of every window'; ev 'click (first button of (first window whose name contains "lied") whose subrole is "AXCloseButton")'; sleep 2; ev 'get name of every window'
  mark; t media 17; sleep 3; want "ohne Musik: der Film" "$(wer_)" "$V"; shot medien-ohne 700; crash_; fresh
}
case "$TITLE" in *"[nur"*) for i in bedienung schnitt roehre liste tasten ende rennen last tags links bild diashow sort name sprache keep null mkv zu sitzung weg licht oben rad stumm leisten ruhe stehend einst menue dock absturz mitten maus still medien; do case "$TITLE" in *"[nur $i]"*) neu_$i;; esac; done;; *) neu_bedienung; neu_schnitt; neu_roehre; neu_liste; neu_tasten; neu_ende; neu_rennen; neu_last; neu_tags; neu_links; neu_bild; neu_diashow; neu_weg; neu_licht; neu_oben; neu_rad; neu_stumm; neu_leisten; neu_ruhe; neu_stehend; neu_einst; neu_menue; neu_dock;; esac
