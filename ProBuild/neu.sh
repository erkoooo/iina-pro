# Everything that is new in 1.4: right click, the bar, the file strip, cutting for every size, 4:3 for tube televisions, one movie from the list. Part of engine.sh.
R="$W/raster"; mkdir -p "$R"
film() { local E="${3:-mp4}"; mkdir -p "$R/$2"; cp "raster/$1.$E" "$R/$2/$2.$E"; echo "$R/$2/$2.$E"; }
main_() { read -r X Y WW HH _ <<< "$(t win | awk '$3>100 && $4!=82 && $4!=28{print;exit}')"; }
size() { ev "set size of window 1 to {$1, $2}"; sleep 0.8; main_; }
video_() { ev "click menu item \"$2\" of menu 1 of menu item \"$1\" of menu 1 of menu bar item \"Video\" of menu bar 1"; sleep "${3:-1.6}"; }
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
  # The strip with the files: nothing without a click, there after one click, gone with the next film.
  tags_() { lim 10 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get exists (first button of window 1 whose name is "Tags")' 2>&1; }
  files_() { t move $((X+WW-120)) $((Y+${1:-30})); sleep 0.8; tags_; }
  fresh; opened "$(new lang.mp4 datei.mp4)"; place 300 200 960 540; box datei >/dev/null; home; want "Dateileiste ohne Klick" "$(files_)" false; shot neu-datei-ohne 700
  t click $((X+300)) $((Y+300)); sleep 0.7; want "Dateileiste nach dem Klick" "$(files_)" true; shot neu-datei-mit 700; t move $((X+200)) $((Y+400)); sleep 1; want "Dateileiste geht wieder weg" "$(tags_)" false; closed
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
  local C PX PY PW PH; C="$(new lang.mp4 tags.mp4)"; opened "$C"; place 500 200 640 360; box tags >/dev/null; key 49 "" 0.4; t click $((X+300)) $((Y+200)); sleep 0.5; t move $((X+WW-120)) $((Y+30)); sleep 0.8
  list_() { read -r PX PY PW PH _ <<< "$(t win | awk '$3==252{print;exit}')"; }
  ev 'click (first button of window 1 whose name is "Tags")'; sleep 1.5; list_; echo "Liste: $PX $PY $PW x $PH"; shot tags-1 1100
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
  menu_link() { printf '%s' "$1" | pbcopy; mark; ev 'click menu item "yt-dlp: Play Copied Link" of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'; }
  for i in "https://www.youtube.com/watch?v=jNQXAC9IVRw https://www.youtube.com/watch?v=aqz-KE-bpKQ" "https://www.dailymotion.com/video/x5kesuj https://www.dailymotion.com/video/x2jvvep" "https://vimeo.com/76979871 https://vimeo.com/22439234" "https://archive.org/details/BigBuckBunny_124"; do
    pick_ $i; [ -n "$U" ] || continue; menu_link "$U"; for k in $(seq 1 45); do sleep 1; since | grep -q "File loaded" && break; done; sleep 3; main_; echo "$U nach $k s: $X $Y $WW $HH"; shot "link-$(sed 's#https://\(www.\)\{0,1\}##; s/\..*//' <<< "$U")" 700
    since | grep -q "File loaded" && good "Link spielt: $U" || { bad "Link spielt nicht: $U"; since | grep -iE "ytdl|error" | cut -c1-200 | tail -12; }; closed; done
  # One without a film
  menu_link "https://example.com/gibt/es/nicht"; sleep 25; shot link-kaputt 700; key 36 "" 1
  printf 'nur ein Text' | pbcopy; ev 'click menu item "yt-dlp: Play Copied Link" of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'; sleep 0.8; shot link-ohne 700
  # The first link comes while nothing is there yet.
  pick_ "https://vimeo.com/76979871" "https://archive.org/details/BigBuckBunny_124"; if [ -n "$U" ]; then pkill -x "IINA Pro"; sleep 1; rm -rf "$L"; defaults delete $ID ProLinksChecked; open -a "$APP"; sleep 4; menu_link "$U"; sleep 1; shot link-erster 700; for k in $(seq 1 100); do sleep 1; since | grep -q "File loaded" && break; done; since | grep -q "File loaded" && good "erster Link wartet auf yt-dlp ($k s)" || bad "erster Link"; closed; fi
  ev 'click menu item "Update yt-dlp Now" of menu 1 of menu item "Settings" of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'; sleep 4; shot link-neu 700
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
# After saving the box can be closed.
neu_kasten() {
  echo "== Neu: Kasten nach dem Speichern"; opened "$(new lang.mp4 kasten.mp4)"; place 300 200 640 360; box kasten >/dev/null; type_ l "" 0.8; type_ l "" 0.3; type_ e "command down" 2.2; shot kasten 700
  want "roter Knopf" "$(lim 10 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get enabled of (first button of window "Save A/B Range" whose subrole is "AXCloseButton")' 2>&1)" true
  ev 'click (first button of window "Save A/B Range" whose subrole is "AXCloseButton")'; sleep 0.6; want "der Kasten ist zu" "$(t win "Save A/B")" ""
  type_ e "command down" 2.2; main_; read -r BX BY BW BH _ <<< "$(t win "Save A/B")"; t move $((BX+60)) $((BY+60)); sleep 8; [ -n "$(t win "Save A/B")" ] && good "der Kasten bleibt unter der Maus" || bad "der Kasten ging unter der Maus weg"; shot kasten-knoepfe 1000; part kasten-nah "$BX,$BY,$BW,$BH" 840
  mark; ev 'click button "Play Now" of window "Save A/B Range"'; sleep 2.5; [ -n "$(t win "kasten – AB 2")" ] && [ -n "$(t win "kasten.mp4")" ] && good "Play Now spielt den neuen Clip im eigenen Fenster" || { bad "Play Now"; t win | head -5; }; shot kasten-spielt 900; want "danach ist der Kasten weg" "$(t win "Save A/B")" ""; leer; ls "$HOME/Desktop" | grep -c kasten
}
# Films with an intro begin behind it, all others at 0.
neu_intro() {
  echo "== Neu: Intro überspringen"
  local D="$W/intro" N SOLL A E T; rm -rf "$D"; mkdir -p "$D"
  go_() { rm -rf "$D/$1"; mkdir -p "$D/$1"; shift; }
  start_() { open -a "$APP" "$@"; for i in $(seq 1 "${WAIT:-20}"); do sleep 0.5; since | grep -q "Intro ends\\|answer 0.00" && break; done; sleep 0.7; since | grep "Intro search" | cut -c1-140 >&2; since | grep -o "Intro ends at [0-9.]*" | sed 's/.* //' | head -1; }
  for N in "logo.mp4 5.4" "logo.mkv 5.4" "blende.mp4 9.0" "schwarz.mp4 2.0" "hochkant.mp4 5.4" "frau.mp4 -" "laden.mp4 -" "dunkel.mp4 -"; do read -r N SOLL <<< "$N"; mkdir -p "$D/$N"; cp "intro/$N" "$D/$N/"
    mark; E=$(start_ "$D/$N/$N")
    # A slow machine may have the answer when the intro is over already. The film is known from then on.
    if [ -z "$E" ] && [ "$SOLL" != - ]; then echo "zu spät, noch einmal"; closed; mark; E=$(start_ "$D/$N/$N"); fi
    main_; part "intro-$N" "$X,$Y,$WW,$HH" 260; python3 -c "
e,s='${E:--}','$SOLL'
raise SystemExit(0 if (e==s=='-') or (e!='-' and s!='-' and abs(float(e)-float(s))<0.25) else 1)" && good "$N: ${E:-kein Intro}" || bad "$N: ${E:-kein Intro} statt $SOLL"
    if [ "$N" = logo.mp4 ]; then sleep 1; shot intro-meldung 700; key 115 "" 0.8; main_; part "intro-zurueck" "$X,$Y,$WW,$HH" 260; since | grep -c "Intro ends" ; fi; closed; done
  # Two films with the same opening, and two that only begin with the same clip.
  mkdir -p "$D/paar" "$D/gleich"; cp intro/paar-*.mp4 "$D/paar/"; cp intro/gleich-*.mp4 "$D/gleich/"
  mark; E=$(start_ "$D/paar/paar-a.mp4"); sleep 14; E=$(since | grep -o "Intro ends at [0-9.]*" | sed 's/.* //' | head -1); echo "gleicher Vorspann: $E"
  if [ -z "$E" ]; then echo "zu spät, noch einmal"; closed; defaults write $ID pauseWhenOpen -bool true; fresh; mkdir -p "$D/paar2"; for i in a b; do cp intro/paar-$i.mp4 "$D/paar2/neu-$i.mp4"; done; mark; open -a "$APP" "$D/paar2/neu-a.mp4"; for i in $(seq 1 160); do since | grep -q "Intro ends" && break; sleep 0.5; done; echo "angehalten, Antwort nach etwa $((i/2+2)) s"; E=$(since | grep -o "Intro ends at [0-9.]*" | sed 's/.* //' | head -1); echo "gleicher Vorspann: $E"; since | grep -i "intro\|playlist\|auto load\|media files" | cut -c1-150 | head -20; defaults delete $ID pauseWhenOpen; fi; main_; part "intro-paar" "$X,$Y,$WW,$HH" 260
  case "$E" in 8.[56]*) good "gleicher Vorspann in zwei Filmen";; *) bad "gleicher Vorspann in zwei Filmen: $E";; esac
  since | grep "Intro ends\|File loaded" | cut -c1-120; closed; mark; E=$(start_ "$D/gleich/gleich-a.mp4"); sleep 14; E=$(since | grep -c "Intro ends"); want "nur derselbe erste Clip: kein Intro" "$E" 0; closed
  # The next one in the list starts at the right place at once, and switched off nothing happens.
  mkdir -p "$D/liste"; cp intro/logo.mp4 "$D/liste/a.mp4"; cp intro/schwarz.mp4 "$D/liste/b.mp4"; mark; start_ "$D/liste/a.mp4" "$D/liste/b.mp4" >/dev/null; sleep 5; mark; key 124 "command down" 1.2; since | grep "File loaded\|Intro ends" | cut -c1-90; since | grep -q "Intro ends at 2" && good "das nächste gleich an der richtigen Stelle" || bad "das nächste"; closed
  defaults write $ID IINAPro.skipIntro -bool false; fresh; mark; E=$(WAIT=10 start_ "$D/logo.mp4/logo.mp4"); want "ausgeschaltet" "${E:-nichts}" nichts; closed; defaults delete $ID IINAPro.skipIntro; fresh
}
# Quick Sort: a number sends the clip to its folder and the next one plays.
neu_sort() {
  echo "== Neu: Quick Sort"
  local D="$HOME/Movies/Sort" n A B C I T N; T='menu 1 of menu item "Quick Sort" of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'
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
  fresh; open -a "$APP" "$D/clips/clip-6.mp4"; sleep 3; ev "click menu item \"Choose Folders …\" of $T"; sleep 1.2; t win; shot sort-voll 900; box "Quick Sort"; part sort-nah "$X,$Y,$WW,$HH" 860; type_ w "command down" 0.8; mark; type_ L "command down, shift down" 1; want "nach dem Neustart noch an" "$(defaults read $ID IINAPro.sort)" 1
  A=$(cur_); type_ 1 "" 1.4; B=$(cur_); shot sort-1 900; want "1: im richtigen Ordner" "$(in_ good)" "$A.mp4 "; [ -n "$B" ] && [ "$B" != "$A" ] && good "danach spielt $B" || bad "danach: $B"
  type_ 3 "" 1.2; C=$(cur_); want "3: Ordner mit Leerzeichen" "$(in_ "trash box")" "$B.mp4 "; [ -n "$C" ] && [ "$C" != "$B" ] && good "danach spielt $C" || bad "danach: $C"
  type_ z "command down" 2; shot sort-zurueck 900; want "⌘Z: wieder da und spielt" "$(cur_) $(in_ "trash box")" "$B "; want "⌘Z: Ordner" "$(in_ clips | wc -w | tr -d ' ')" 5
  type_ 5 "" 0.6; shot sort-leer 700; want "leere Zahl" "$(cur_)" "$B"; sleep 1.5; type_ 7 "" 0.6; shot sort-fort 700; want "Ordner ist weg" "$(cur_)" "$B"; sleep 1.5
  # Paused, a name that exists already, and a folder with a new name
  printf x > "$D/maybe/$B.mp4"; key 49 "" 0.6; type_ 2 "" 1.6; main_; A=$(t look "$X" "$Y" "$WW" "$HH"); sleep 0.4; I=$(t look "$X" "$Y" "$WW" "$HH"); want "gleicher Name bleibt" "$(in_ maybe)" "$B 2.mp4 $B.mp4 "; [ "$A" != "$I" ] && good "nach der Pause spielt der nächste ($A, $I)" || bad "der nächste steht ($A, $I)"
  mv "$D/good" "$D/best"; A=$(cur_); type_ 1 "" 1.4; want "Ordner mit neuem Namen" "$(ls "$D/best" | wc -l | tr -d ' ')" 2; [ -d "$D/good" ] && bad "alter Ordner wieder da" || good "kein alter Ordner"
  # Copying, then the rest until nothing is left
  defaults write $ID IINAPro.sortCopies -bool true; sleep 0.3; A=$(cur_); type_ 3 "" 1.4; want "Kopie" "$(in_ "trash box")" "$A.mp4 "; [ -f "$D/clips/$A.mp4" ] && [ "$(cur_)" != "$A" ] && good "das Original bleibt, $(cur_) spielt" || bad "Kopie: $(in_ clips) $(cur_)"
  defaults write $ID IINAPro.sortCopies -bool false; sleep 0.3; N=$(in_ clips | wc -w); for i in $(seq 1 $N); do type_ 1 "" 1.3; done; sleep 1; shot sort-ende 700; want "alles sortiert" "$(in_ clips)" ""; t win; pgrep -x "IINA Pro" >/dev/null && echo "App läuft noch"; since | grep -i "error\|fatal" | cut -c1-160 | head -8
  # Pictures too
  mkdir -p "$D/fotos"; cp effekte/bild-a.jpg "$D/fotos/a.jpg"; cp effekte/bild-b.jpg "$D/fotos/b.jpg"; fresh; open -a "$APP" "$D/fotos/a.jpg"; sleep 4; type_ 2 "" 1.2; shot sort-bild 700; want "Bild sortiert" "$(in_ fotos)" "b.jpg "; type_ z "command down" 1.5; want "Bild wieder da" "$(in_ fotos)" "a.jpg b.jpg "; closed
  ev "click menu item \"Choose Folders …\" of $T"; sleep 1.2; ev 'click (first button of window "Quick Sort" whose description contains "Empty key 2")'; sleep 0.5; shot sort-kreuz 700; defaults read $ID IINAPro.sortFolders | grep path; type_ w "command down" 0.6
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
  for m in $(ev 'get count of menu items of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")') ; do for i in $(seq 1 $m); do ev "get name of every menu item of menu 1 of menu item $i of menu 1 of (last menu bar item of menu bar 1 whose name is \"IINA Pro\")"; done; done 2>/dev/null >> /tmp/menus.txt
  cut -c1-700 /tmp/menus.txt; want "kein Deutsch in den Menüs" "$(grep -icE "[äöüß]|widerrufen|wiederholen|öffnen|schließen|fenster|ablage|bearbeiten|wiedergabe|untertitel|einstellungen|beenden|vorspulen|ansicht" <<< "$(sed 's/⌘Ä//g' /tmp/menus.txt)")" 0
  type_ , "command down" 2.5; shot sprache-einstellungen 900; type_ w "command down" 0.8; type_ o "command down" 2.5; shot sprache-oeffnen 900; key 53 "" 1; closed; fresh
}
# How long the way to the next film takes, with and without the search for an intro.
neu_wechsel() {
  echo "== Neu: Wechsel"; local A B W_ i T0 T1 N=0
  for W_ in an aus; do N=$((N+1)); [ $W_ = aus ] && defaults write $ID IINAPro.skipIntro -bool false || defaults delete $ID IINAPro.skipIntro 2>/dev/null; fresh
    A=$(film r1890x1070 "w$N-1"); B=$(film r1080x1920 "w$N-2"); open -a "$APP" "$A" "$B"; sleep 4; size 945 535; [ $N -le 2 ] && video_ Crop 1:1; mark; date +"Taste %H:%M:%S"; T0=$(python3 -c 'import time;print(time.time())')
    [ $N = 1 ] && { sample "IINA Pro" 3 -file /tmp/ganz.txt >/dev/null 2>&1 & SP=$!; sleep 0.4; }; key 124 "command down" 0; date +"Taste gesendet %H:%M:%S"
    for i in $(seq 1 80); do main_; [ "$HH" -gt $((WW*3/2)) ] && break; sleep 0.1; done; T1=$(python3 -c "import time;print(round(time.time()-$T0,1))"); echo "Skip Intro $W_, Zuschnitt $([ $N -le 2 ] && echo ja || echo nein): nach $T1 s Fenster ${WW}x$HH, Last $(ps -o %cpu= -p "$(pgrep -x "IINA Pro" | head -1)")"
    [ $N = 1 ] && { for i in $(seq 1 40); do kill -0 $SP 2>/dev/null || break; sleep 0.5; done; sed -n '/Call graph/,/Total number/p' /tmp/ganz.txt | grep -E "Thread_|^ {4,}.{0,60}[+!:|] +[0-9]{3,} " | cut -c1-170 | head -150; }
    since | grep -iE "Run command|File started|File loaded|Apple plays|Intro|playlist|Setting window frame|File ended" | cut -c1-150 | head -24; closed; done; defaults delete $ID IINAPro.skipIntro 2>/dev/null; fresh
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
# ⌘2: twice as large, in the upper left corner.
neu_ecke() {
  echo "== Neu: ⌘2 oben links"; local N
  for N in lang.mp4 lang.mkv; do opened "$(new $N "ecke-$N")"; place 700 400 480 270; box ecke >/dev/null; type_ 2 "command down" 1.5; box ecke; [ "$X" -le 2 ] && [ "$Y" -ge 20 ] && [ "$Y" -le 45 ] && [ "$WW" -eq 640 ] && good "⌘2 bei $N: $X $Y ${WW}x$HH" || bad "⌘2 bei $N: $X $Y ${WW}x$HH"; shot "ecke-${N##*.}" 500
    type_ 1 "command down" 1.5; box ecke; [ "$WW" -eq 320 ] && good "⌘1 bleibt, wie es war: $X $Y ${WW}x$HH" || bad "⌘1: ${WW}x$HH"; leer; done; fresh
}
# Named sessions: paused or playing.
neu_sitzung() {
  echo "== Neu: Sitzung öffnen und spielen"; local A B S='menu 1 of menu item "probe" of menu 1 of menu bar item "Sessions" of menu bar 1'
  opened "$(new lang.mp4 sitzung.mp4)"; place 300 200 640 360; sleep 1; ev 'click menu item 1 of menu 1 of menu bar item "Sessions" of menu bar 1'; sleep 1; type_ probe "" 0.4; key 36 "" 1; shot sitzung-name 500; leer
  ev "click menu item \"Open and Play\" of $S"; sleep 2.5; box sitzung; A=$(nr); sleep 1; B=$(nr); [ -n "$A" ] && [ "$A" != "$B" ] && good "Open and Play spielt ($A, $B)" || bad "Open and Play: $A, $B"; leer
  ev "click menu item \"Open Paused\" of $S"; sleep 2.5; box sitzung; A=$(nr); sleep 1; B=$(nr); [ -n "$A" ] && [ "$A" = "$B" ] && good "Open Paused wartet ($A)" || bad "Open Paused: $A, $B"; leer; fresh
}
# The key I and what the app learns by itself.
neu_lernen() {
  echo "== Neu: Intros lernen"; local D="$W/lernen" N E O="$HOME/Library/Application Support/$ID/openings"; rm -rf "$D"
  auf_() { mkdir -p "$D/$1"; cp "intro/$1.mp4" "$D/$1/"; mark; open -a "$APP" "$D/$1/$1.mp4"; for i in $(seq 1 "${2:-60}"); do sleep 0.25; since | grep -q "Intro ends\|answer 0.00" && break; done; sleep "${3:-1}"; since | grep "Intro search" | cut -c14-150; E=$(since | grep -o "Intro ends at [0-9.]*" | sed 's/.* //' | head -1); }
  auf_ lern-a; echo "vorher: ${E:-kein Intro}"; key 49 "" 0.4; key 29 "" 0.8; key 124 "" 0.8; key 49 "" 1.2; key 49 "" 0.3; type_ i "" 1; shot lernen-gelernt 700; for i in 1 2 3 4 5 6 7 8; do since | grep -q "Intro learned" && break; sleep 1; done; since | grep "Intro learned" | cut -c14-90; since | grep -q "Intro learned: [56]\.[09]" && good "Taste I lernt das Intro" || bad "Taste I"; leer; fresh
  for N in lern-b lern-c; do auf_ $N; case "$E" in 5.9*|6|6.0*) good "$N beginnt hinter dem gelernten Intro ($E)";; *) bad "$N: ${E:-kein Intro}";; esac; main_; part "lernen-$N" "$X,$Y,$WW,$HH" 300; [ $N = lern-c ] || leer; done
  ev 'click menu item "This Is Not an Intro" of menu 1 of menu item "Skip Intro" of menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'; sleep 3; shot lernen-nie 700; leer; fresh; auf_ lern-c 40; want "danach wird es nicht mehr übersprungen" "${E:-nichts}" nichts; leer
  auf_ selbst-a 60 5; want "das erste Mal kennt sie es nicht" "${E:-nichts}" nichts; leer; auf_ selbst-b 60 1; for i in $(seq 1 60); do since | grep -q "Intro ends" && break; sleep 0.5; done; E=$(since | grep -o "Intro ends at [0-9.]*" | sed 's/.* //' | head -1); [ -n "$E" ] || { echo "zu spät, noch einmal"; leer; auf_ selbst-b; }; case "$E" in 7*) good "von selbst gelernt ($E)";; *) bad "von selbst: ${E:-kein Intro}"; since | grep -i intro | cut -c1-140 | tail -5;; esac; leer
  ls -la "$O" | awk '{print $1,$5}' | tail -8; grep -lE "bplist|lern-|selbst-" "$O"/*.box >/dev/null 2>&1 && bad "lesbar auf der Platte" || good "alles verschlüsselt"; fresh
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
  ROOT_='menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'; magic() { ev "click menu item \"$2\" of menu 1 of menu item \"$1\" of $ROOT_"; sleep "${3:-1.5}"; }
  hold_() { ev 'key down "k"'; sleep "$1"; [ -n "${2:-}" ] && shot "$2" 900; ev 'key up "k"'; sleep "${3:-0.4}"; }
  file_() { for i in $(seq 1 30); do f=$(ls -t "$K"/$1 2>/dev/null | head -1); [ -n "$f" ] && break; sleep 0.5; done; sleep 0.5; echo "$f"; }
  exakt_() { R_=$(/tmp/gleich "$2" "$3"); echo "$1: $(basename "$3") $R_"; [ -f "$3" ] && grep -q "fremd 0" <<< "$R_" && grep -qE "Unterschied [0-9] %" <<< "$R_" && good "$1: jedes Bild und der Ton sind das Original" || bad "$1: $R_"; }
  rm -f "$K"/keep* ; C="$W/keep.mp4"; cp lab/exakt/a.mp4 "$C"; opened "$C"; place 300 200 960 540; box keep >/dev/null; type_ L "command down, shift down" 0.4; home; mark
  hold_ 1.6 keep-1 1.2; hold_ 1.4 "" 1; hold_ 0.9 "" 0.4; t move $((X+500)) $((Y+HH+22)); sleep 0.8; echo "Leiste: $(t strip)"; shot keep-leiste 1000; part keep-nah "$X,$((Y+HH-20)),$WW,80" 1400
  magic Picture "Digicam Look"; type_ e "command down" 2; shot keep-gespeichert 800; f=$(file_ 'keep?–?Keep.mp4'); exakt_ "drei Szenen, mit Effekt an" "$C" "$f"; magic Picture "Digicam Look"
  type_ k "shift down" 0.5; main_; part keep-null "$X,$((Y)),$WW,$HH" 900; want "nach ⇧K nichts mehr da" "$(type_ e "command down" 1.5; ls "$K" | grep -c '^keep')" 1
  home; hold_ 1.2 "" 0.8; type_ e "command down" 1; f=$(file_ 'keep?–?Keep?2.mp4'); exakt_ "nach ⇧K eine neue Szene" "$C" "$f"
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
neu_runde() {
  echo "== Neu: Intro in der Schleife"
  local D="$W/runde" N L C; rm -rf "$D"
  for N in runde.mp4 runde.mkv; do mkdir -p "$D/$N"; cp "intro/$N" "$D/$N/"; mark; open -a "$APP" "$D/$N/$N"; da_; type_ L "command down, shift down" 0.3; sleep 38
    since | grep "Next round\|Intro ends\|Intro search" | cut -c1-130; L=$(since | grep "Next round" | sed 's/.* at //' | tr '\n' ' '); awk '{x=NF<2; for(i=1;i<=NF;i++) if($i<5.2||$i>6.2) x=1} END{exit x+0}' <<< "$L" && good "$N: jede Runde hinter dem Intro ($L)" || { bad "$N: Runden bei $L"; since | grep -iE "loop|key|Intro|Resume|start=|File loaded" | cut -c1-190 | head -40; }
    key 115 "" 0.6; C=$(since | grep -c "Next round"); main_; part "runde-$N" "$X,$Y,$WW,$HH" 260; sleep 1.5; want "$N: zurück auf 0 bleibt" "$(since | grep -c "Next round")" "$C"; type_ L "command down, shift down" 0.3; closed; done
  defaults write $ID IINAPro.skipIntro -bool false; fresh; mark; open -a "$APP" "$D/runde.mp4/runde.mp4"; da_; key 115 "" 0.3; type_ L "command down, shift down" 0.3; sleep 36; L=$(since | grep "Next round" | sed 's/.* at //' | head -1); echo "ausgeschaltet: Runde bei $L"; awk '{exit !(NF && $1<1)}' <<< "$L" && good "ausgeschaltet beginnt die Runde bei 0" || { bad "ausgeschaltet: $L"; shot runde-aus 700; since | grep -iE "loop|Intro|Resume|File loaded|Run command|Set |plays|Position|eof|ended" | cut -c1-170 | head -70; }; closed; defaults delete $ID IINAPro.skipIntro; fresh
}
# The calculation behind it on its own, with everything it sees.
neu_rechnung() {
  echo "== Neu: Rechnung"; mkdir -p /tmp/rechnung; python3 - <<'P'
import re
f=open('Sources/ProFinders.swift').read(); c=open('Sources/ProClips.swift').read()
tiny=c[c.index('struct ProTiny {'):c.index('// MARK: - Nahtlose Schleife')]
rest=f[f.index('  // MARK: Reading'):].replace('private static func','static func')
ticket=f[f.index('  private final class Ticket {'):f.index('  private static let now = ')].replace('private final','final')
heads=f[f.index('  private static let heads'):f.index('  static func loaded(')].replace('private ','')
key=f[f.index('  private static func key('):f.index('  /// The other films of the list')].replace('private ','')
rest=rest.replace('static func look(','static func look(_ film: ProPrelude, _ i: Int, _ care: ProIntroFinder.Care, _ ticket: Ticket) -> ProIntroFinder.Sight { let t0 = Date(), s = look_(film, i, care, ticket); print(String(format: "    %.2f %@ -> %@ in %.2f s", film.times[i], "\\(care)", "\\(s)", Date().timeIntervalSince(t0))); return s }\n  static func look_(',1)
rest=re.sub(r'(let end = ProIntroFinder.common\(mine, theirs\) \{[^\n]*\})',r'\1; print("  common", seconds, mine.count, theirs.count, mine.times.last ?? 0, theirs.times.last ?? 0, "->", end)',rest)
rest=rest.replace('guard let their = first, ','print("  first look", first?.count ?? -1, first?.times.last ?? -1, first.map { ProIntroFinder.isAlike(head, $0) } ?? false)\n      guard let their = first, ',1)
open('/tmp/rechnung/main.swift','w').write('import AVFoundation\nimport Vision\n'+tiny+'''
func pro_first_pictures(_ path: String, _ until: Double, _ w: Int32, _ h: Int32, _ use: (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int32, Double) -> Int32, _ who: UnsafeMutableRawPointer) -> Int32 { -1 }
enum ProSkip {
'''+ticket+heads+key+rest+'''
let args = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }, ticket = ProSkip.Ticket()
let t0 = Date(), head = ProSkip.open(args[0], all: false, until: 25)!
print("read", head.count, head.times.last ?? 0, Date().timeIntervalSince(t0))
print("find", ProSkip.find(head, ticket), Date().timeIntervalSince(t0))
print("shared", ProSkip.shared(args[0], head, Array(args.dropFirst()), ticket), Date().timeIntervalSince(t0))
''')
P
  xcrun swiftc -O -swift-version 5 /tmp/rechnung/main.swift Sources/ProIntro.swift -o /tmp/rechnung/tool 2>&1 | grep error: ; lim 120 /tmp/rechnung/tool intro/paar-a.mp4 intro/paar-b.mp4; lim 60 /tmp/rechnung/tool intro/gleich-a.mp4 intro/gleich-b.mp4
}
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
case "$TITLE" in *"[nur"*) for i in bedienung schnitt roehre liste tasten ende rennen last tags intro links kasten bild diashow rechnung runde sort name sprache wechsel keep null mkv zu ecke sitzung lernen; do case "$TITLE" in *"[nur $i]"*) neu_$i;; esac; done;; *) neu_bedienung; neu_schnitt; neu_roehre; neu_liste; neu_tasten; neu_ende; neu_rennen; neu_last; neu_tags; neu_intro; neu_links; neu_kasten; neu_bild; neu_diashow;; esac
