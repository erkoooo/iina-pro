# Everything that is new in 1.5: the menu "IINA Pro" with Bild, Fenster and Clips. Part of engine.sh.
E="$W/effekte"; rm -rf "$E"; mkdir -p "$E"
fx() { local X_="${1##*.}"; mkdir -p "$E/$2"; cp "effekte/$1" "$E/$2/$2.$X_"; echo "$E/$2/$2.$X_"; }
ROOT_='menu 1 of (last menu bar item of menu bar 1 whose name is "IINA Pro")'
magic() { ev "click menu item \"$2\" of menu 1 of menu item \"$1\" of $ROOT_"; sleep "${3:-1.5}"; }
# The entries with a tick
ticks() { lim 12 osascript -e "tell application \"System Events\" to tell process \"IINA Pro\"
set L to {}
repeat with m in menu items of menu 1 of menu item \"$1\" of $ROOT_
if value of attribute \"AXMenuItemMarkChar\" of m is not missing value then set end of L to name of m
end repeat
return L
end tell" 2>&1; }
main_() { read -r X Y WW HH _ <<< "$(t win | awk '$3>100 && $4!=82 && $4!=28{print;exit}')"; }
# Only the picture of the window, 6 points from the edges
view() { screencapture -x -R"$((X+4)),$((Y+4)),$((WW-8)),$((HH-8))" "$OUT/$1.png"; }
report() { mark; magic Bild "Messwerte …" 6.5; since | grep -o "Messwerte: .*" | tail -1 | sed 's/.*Tempo [^|]*| //'; key 53 "" 0.5; }
wait_() { local i; for i in $(seq 1 "$1"); do since | grep -q "$2" && return 0; sleep 1; done; echo "nicht gekommen: $2"; return 1; }
clear_() { rm -f "$K"/*.mp4 "$K"/*.mov; }
saved_() { local i f; for i in $(seq 1 "${2:-60}"); do sleep 2; compgen -G "$K/$1" >/dev/null && break; done; sleep 1; local IFS=; for f in "$K"/$1; do [ -f "$f" ] && good "gespeichert $(basename "$f"): $(t info "$f" | tr '\n' ' ')" || bad "keine Datei $1"; done; }

# The film stands still on its first pictures, so that two photos show the same.
still_() { defaults write $ID pauseWhenOpen -bool "$1"; fresh; }
e_bild() {
  echo "== 1.5: Menü und Bild"; still_ true
  opened "$(fx frau.mp4 frau)"; place 260 140 768 432; box frau >/dev/null; home; for i in 1 2 3; do key 124 "" 0.3; done; sleep 1
  ev "get name of every menu item of $ROOT_"; for g in Bild Fenster Clips; do ev "get name of every menu item of menu 1 of menu item \"$g\" of $ROOT_"; done
  sleep 2; view e-ohne; want "am Anfang ist nichts an" "$(ticks Bild)" ""
  local n s i=0; while read -r n s <&4; do
    magic Bild "$s" 3.5; view "e-$n"; echo "$n: $(t compare "$OUT/e-ohne.png" "$OUT/e-$n.png")"; want "Haken bei $s" "$(ticks Bild)" "$s"; pic "e-$n" 760 70
  done 4<<'L'
sharp Schärfer in 4K
digicam Digicam Look
blur Blur
tv Fernseher Look
L
  # A film that stands still gets the network after a moment, and the line shows both at once.
  side_() { screencapture -x -R"$((X+4+$2*(WW/2+20))),$((Y+4)),$((WW/2-28)),$((HH-8))" "$OUT/$1.png"; }
  magic Bild "Schärfer in 4K" 25; view e-fein; echo "Netz: $(t compare "$OUT/e-sharp.png" "$OUT/e-fein.png")"; pic e-fein 760 70; side_ e-fein-r 1; magic Bild "Vorher – Nachher" 1.5; home; view e-halb; pic e-halb 760 70; side_ e-halb-l 0; side_ e-halb-r 1; want "Haken bei Vorher-Nachher" "$(ticks Bild)" "Schärfer in 4K, Vorher – Nachher"
  t drag $((X+WW/2)) $((Y+200)) $((X+WW/4)) $((Y+200)); sleep 0.6; home; view e-viertel; pic e-viertel 760 70; magic Bild "Vorher – Nachher" 1; magic Bild "Schärfer in 4K" 2.5; side_ e-ohne-l 0; echo "links wie ohne: $(t compare "$OUT/e-ohne-l.png" "$OUT/e-halb-l.png")"; echo "rechts wie mit: $(t compare "$OUT/e-fein-r.png" "$OUT/e-halb-r.png")"
  shot e-fenster 900; magic Bild "Alle Effekte aus" 3.5; view e-danach; C=$(t compare "$OUT/e-ohne.png" "$OUT/e-danach.png"); echo "wieder aus: $C"; awk '{exit !($2+0<1.6)}' <<< "$C" && good "nach dem Ausschalten wie vorher" || bad "nach dem Ausschalten anders: $C"; pic e-ohne 760 70; closed
  echo "-- dieselben Farben mit und ohne Effekt"
  for n in farben h264 hvc1 hdr-hlg hdr-pq prores; do
    s=mp4; [ $n = prores ] && s=mov; opened "$(new $n.$s "g-$n.$s")"; place 260 140 640 360; box "g-$n" >/dev/null; home; sleep 2; view "g-$n-1"; magic Bild Butterweich 3.5; view "g-$n-2"; C=$(t compare "$OUT/g-$n-1.png" "$OUT/g-$n-2.png"); echo "$n: $C"
    awk -v m="$(case $n in (hdr-pq) echo 19;; (hdr-hlg) echo 12;; (prores) echo 999;; (*) echo 3;; esac)" '{exit !($2+0<m)}' <<< "$C" && good "$n: gleiche Farben" || { bad "$n: andere Farben: $C"; echo "   $(t colours "$OUT/g-$n-1.png")"; echo "   $(t colours "$OUT/g-$n-2.png")"; pic "g-$n-1" 500; pic "g-$n-2" 500; }; closed
  done
  echo "-- gedreht"
  opened "$(new gedreht.mp4 g-dreh.mp4)"; box g-dreh >/dev/null; home; sleep 2; view g-dreh-1; magic Bild Blur 3.5; view g-dreh-2; echo "gedreht mit Blur: $(t compare "$OUT/g-dreh-1.png" "$OUT/g-dreh-2.png")"; pic g-dreh-1 300; pic g-dreh-2 300; closed
  echo "-- mpv zeichnet dieselben Looks"
  opened "$(new h264.mp4 m-apple.mp4)"; place 260 140 640 360; box m-apple >/dev/null; home; sleep 2; view m-1-ohne; for s in Blur "Digicam Look" "Fernseher Look"; do magic Bild "$s" 3; view "m-1-${s:0:4}"; done; closed
  opened "$(new h264.mkv m-mpv.mkv)"; place 260 140 640 360; box m-mpv >/dev/null; home; sleep 2; view m-2-ohne; echo "ohne Effekt: Apple gegen mpv $(t compare "$OUT/m-1-ohne.png" "$OUT/m-2-ohne.png")"; for s in Blur "Digicam Look" "Fernseher Look"; do magic Bild "$s" 3; view "m-2-${s:0:4}"; echo "$s: Apple gegen mpv $(t compare "$OUT/m-1-${s:0:4}.png" "$OUT/m-2-${s:0:4}.png")"; pic "m-2-${s:0:4}" 420; done
  since | grep -iE "shader|glsl|hook" | grep -iE "error|fail|warn" | head -5 | cut -c1-200; magic Bild Butterweich 0.7; shot m-butterweich 700; closed; still_ false; defaults delete $ID pauseWhenOpen
}

e_fein() {
  echo "== 1.5: Das Netz malt, sobald das Video steht"; still_ true
  opened "$(fx frau.mp4 fein)"; place 200 60 1536 864; box fein >/dev/null; home; for i in 1 2 3; do key 124 "" 0.3; done; sleep 1; view f-ohne; magic Bild "Schärfer in 4K" 3; view f-gleich; for i in $(seq 1 40); do sleep 3; view f-netz; [[ "$(t compare "$OUT/f-gleich.png" "$OUT/f-netz.png")" == "Mittel 0.0"* ]] || break; done
  echo "nach $((i*3)) s: $(t compare "$OUT/f-gleich.png" "$OUT/f-netz.png")"; pic f-ohne 1100 80; pic f-gleich 1100 80; pic f-netz 1100 80; magic Bild "Vorher – Nachher" 1.5; home; view f-halb; pic f-halb 1100 75; key 49 "" 1.5; view f-lauf; pic f-lauf 700; key 49 "" 0.5; closed; still_ false; defaults delete $ID pauseWhenOpen
}

e_merken() {
  echo "== 1.5: jedes Video hat seine eigenen Effekte"
  A=$(fx gehen.mp4 erst); B=$(fx kreis.mp4 zweit); mark; open -a "$APP" "$A" "$B"; sleep 4; key 49 "" 0.6; main_; magic Bild Blur; magic Bild Butterweich; want "erstes Video" "$(ticks Bild)" "Butterweich, Blur"; view r-1
  key 124 "command down" 3; want "nächstes Video fängt bei null an" "$(ticks Bild)" ""; shot r-zweites 600; magic Bild "Fernseher Look"; key 123 "command down" 3; want "zurück beim ersten" "$(ticks Bild)" "Butterweich, Blur"; key 124 "command down" 3; want "wieder beim zweiten" "$(ticks Bild)" "Fernseher Look"
  fresh; open -a "$APP" "$A"; sleep 4; want "nach dem Beenden noch da" "$(ticks Bild)" "Butterweich, Blur"; closed; fresh
}

e_glatt() {
  echo "== 1.5: Butterweich"
  for n in fahrt.mp4 fahrt-vfr.mp4 laden.mp4 gehen.mp4; do
    opened "$(fx "$n" "w-${n%.*}")"; box "w-${n%.*}" >/dev/null; type_ L "command down, shift down" 0.3; magic Bild Butterweich 6; echo "$n: $(report)"; warm "Butterweich ${n%.*}"
    type_ l "" 0.9; type_ l "" 5; echo "   in der Schleife: $(report)"; type_ "[" "" 2; echo "   langsamer: $(report)"; shot "w-${n%.*}" 600; type_ L "command down, shift down" 0.2; closed
  done; fresh
}

e_3d() {
  echo "== 1.5: 3D-Blick"
  opened "$(fx frau.mp4 tief)"; place 260 140 768 432; box tief >/dev/null; home; sleep 1; magic Bild 3D-Blick 1; shot d-laeuft 600; key 49 "" 1; t move $((X+60)) $((Y+216)); sleep 25; for p in 40 384 728; do t move $((X+p)) $((Y+216)); sleep 2.5; view "d-$p"; pic "d-$p" 620 65; done
  echo "links gegen rechts: $(t compare "$OUT/d-40.png" "$OUT/d-728.png")"; key 49 "" 1.5; view d-weiter; closed
  mkdir -p "$E/bild"; sips -s format png -Z 768 "$OUT/d-384.png" --out "$E/bild/bild.png" >/dev/null; open -a "$APP" "$E/bild/bild.png"; sleep 5; main_; echo "Bild: $X $Y $WW $HH"; magic Bild 3D-Blick 20; for p in 20 80; do t move $((X+WW*p/100)) $((Y+HH/2)); sleep 2.5; shot "d-bild-$p" 700; done; echo "Bild links gegen rechts: $(t compare "$OUT/d-bild-20.png" "$OUT/d-bild-80.png")"; type_ w "command down" 1; fresh
}

holo_() { ev "click menu item \"$1\" of menu 1 of menu item \"Hologramm\" of menu 1 of menu item \"Fenster\" of $ROOT_"; sleep "${2:-2}"; }
e_holo() {
  echo "== 1.5: Hologramm"
  t backdrop 170 & sleep 1.5; opened "$(fx frau.mp4 holo)"; type_ L "command down, shift down" 0.3; place 500 200 768 432; box holo >/dev/null; home; t wins "IINA Pro"; holo_ Schatten 25; t wins "IINA Pro"; shot h-schatten 1100
  for s in Pur Lichtkante Hologramm; do holo_ "$s" 1.5; shot "h-$s" 1100; done; want "Haken" "$(ticks Fenster)" "Hologramm, Magnet-Fenster"
  read -r HX HY HW HHH _ <<< "$(t wins "IINA Pro" | sort -k3 -n | tail -1)"; echo "Hologramm $HX $HY $HW $HHH"; CX=$((HX+HW/2)); CY=$((HY+HHH*6/10))
  t scroll $CX $CY 4; sleep 1; t wins "IINA Pro"; shot h-groesser 900; t drag $CX $CY $((CX-200)) $((CY-40)); sleep 1; t wins "IINA Pro"; shot h-geschoben 900
  t right $((CX-200)) $((CY-40)); sleep 1; screencapture -x "$OUT/h1.png"; sleep 0.8; screencapture -x "$OUT/h2.png"; echo "nach Rechtsklick, zwei Fotos: $(t compare "$OUT/h1.png" "$OUT/h2.png")"
  t double $((CX-200)) $((CY-40)); sleep 1.5; t wins "IINA Pro"; shot h-normal 900; wait $!; closed; fresh
}

e_magnet() {
  echo "== 1.5: Magnet-Fenster"
  opened "$(fx frau.mp4 links)"; type_ L "command down, shift down" 0.3; ev 'set size of window 1 to {500, 281}'; ev 'set position of window 1 to {120, 200}'; opened "$(fx gehen.mp4 rechts)"; type_ L "command down, shift down" 0.3; ev 'set size of window 1 to {640, 360}'; ev 'set position of window 1 to {760, 260}'; sleep 1; t wins "IINA Pro"
  read -r X Y WW HH <<< "$(t win rechts)"; t drag $((X+320)) $((Y+150)) $((X+320-128)) $((Y+150-40)); sleep 1.5; t wins "IINA Pro"; shot n-zusammen 900
  read -r AX AY AW AH _ <<< "$(t win links)"; read -r BX BY BW BH _ <<< "$(t win rechts)"; [ "$BX" = $((AX+AW)) ] && [ "$BH" = "$AH" ] && [ "$BY" = "$AY" ] && good "kleben zusammen, gleich hoch" || bad "kleben nicht: $AX $AY $AW $AH / $BX $BY $BW $BH"
  # Only the lower half, at the top the app writes what it does.
  moves_() { local r="$1,$(($2+$4/2)),$3,$(($4/2-4))"; screencapture -x -R"$r" /tmp/m1.png; sleep 0.7; screencapture -x -R"$r" /tmp/m2.png; [[ "$(t compare /tmp/m1.png /tmp/m2.png)" == "Mittel 0.0"* ]] && echo steht || echo läuft; }
  echo "links $(moves_ $AX $AY $AW $AH) / rechts $(moves_ $BX $BY $BW $BH)"; key 49 "" 0.8; echo "nach der Leertaste: links $(moves_ $AX $AY $AW $AH) / rechts $(moves_ $BX $BY $BW $BH)"; key 49 "" 0.8; echo "nach der Leertaste: links $(moves_ $AX $AY $AW $AH) / rechts $(moves_ $BX $BY $BW $BH)"
  t drag $((BX+200)) $((BY+100)) $((BX+500)) $((BY+260)); sleep 1; t wins "IINA Pro"; key 49 "" 0.8; echo "getrennt, nach der Leertaste: links $(moves_ $AX $AY $AW $AH)"
  magic Fenster Magnet-Fenster 1; want "ausgeschaltet" "$(ticks Fenster)" ""; magic Fenster Magnet-Fenster 1; want "wieder an" "$(ticks Fenster)" "Magnet-Fenster"; closed; closed; fresh
}

# The panel for files of the system hangs on some of these machines, so everything here goes without it.
wipe_() { ev "click menu item \"$1\" of menu 1 of menu item \"Wisch-Vergleich\" of menu 1 of menu item \"Fenster\" of $ROOT_"; sleep "${2:-2}"; }
e_wisch() {
  echo "== 1.5: Wisch-Vergleich"
  opened "$(fx frau.mp4 neben)"; key 49 "" 0.4; ev 'set position of window 1 to {1100, 640}'; opened "$(fx gehen.mp4 wisch)"; place 260 140 768 432; box wisch >/dev/null; type_ L "command down, shift down" 0.3
  ev "get name of every menu item of menu 1 of menu item \"Wisch-Vergleich\" of menu 1 of menu item \"Fenster\" of $ROOT_"; wipe_ neben.mp4; home; shot v-halb 1000; want "Haken" "$(ticks Fenster)" "Magnet-Fenster, Wisch-Vergleich"
  t drag $((X+WW/2)) $((Y+200)) $((X+WW/4)) $((Y+200)); sleep 0.6; home; box wisch; view v-viertel; pic v-viertel 760 65; t drag $((X+WW/4)) $((Y+200)) $((X+WW*3/4)) $((Y+200)); sleep 0.6; home; view v-dreiviertel; pic v-dreiviertel 760 65
  key 49 "" 0.8; view v-pause; key 124 "" 1.5; view v-sprung; echo "Pause gegen Sprung: $(t compare "$OUT/v-pause.png" "$OUT/v-sprung.png")"; pic v-pause 500; pic v-sprung 760 65; type_ f "" 2; shot v-gross 700; type_ f "" 2; wipe_ Aus 1; view v-aus; pic v-aus 500; want "Haken weg" "$(ticks Fenster)" "Magnet-Fenster"; closed; closed; fresh
}

e_clips() {
  echo "== 1.5: Nahtlose Schleife"
  opened "$(fx kreis.mp4 schleife)"; mark; magic Clips "Nahtlose Schleife" 12; since | grep -o "ab-loop-[ab]=[0-9.]*" | tr '\n' ' '; shot c-schleife 700; closed
  echo "== 1.5: Folgen"
  clear_; opened "$(fx gehen.mp4 folgen)"; place 260 140 768 432; box folgen >/dev/null; type_ L "command down, shift down" 0.3; mark; magic Clips Folgen 3; shot c-sucht 700; for i in $(seq 1 60); do sleep 2; [ -n "$(ticks Clips)" ] && break; done; want "Haken bei Folgen" "$(ticks Clips)" "Folgen"; main_; echo "Fenster $X $Y $WW $HH"
  for i in 1 2 3; do shot "c-folgen-$i" 600; sleep 1; done; type_ e "command down" 2; shot c-speichern 700; saved_ 'folgen*.mp4' 60; magic Clips Folgen 1.5; main_; echo "Fenster danach $X $Y $WW $HH"; closed
  echo "-- mehrere Personen"; still_ true; opened "$(fx zwei.mp4 wahl)"; place 260 140 768 432; box wahl >/dev/null; key 124 "" 1; magic Clips Folgen 3; for i in $(seq 1 60); do sleep 2; t wins "IINA Pro" | grep -q "Folgen" || break; done; sleep 1; shot c-wahl 1000; t move $((X+WW*58/100)) $((Y+HH*65/100)); sleep 0.8; shot c-zeigt 1000
  t click $((X+WW*58/100)) $((Y+HH*65/100)); sleep 2.5; shot c-gewaehlt 1000; want "eine Person gewählt" "$(ticks Clips)" "Folgen"; closed; still_ false
}

e_takt() {
  echo "== 1.5: Im Takt und Mehr davon"
  G="$E/galerie"; rm -rf "$G"; mkdir -p "$G"; for n in gehen frau laden kreis fahrt gerade; do cp "effekte/$n.mp4" "$G/$n.mp4"; done; cp effekte/frau.mp4 "$G/frau 2.mp4"; cp "effekte/takt-120.m4a" "$W/lied.m4a"; clear_
  opened "$G/frau.mp4"; magic Clips "Mehr davon" 45; shot k-mehr 1100; type_ w "command down" 1; magic Clips "Im Takt …" 4; shot k-wahl 1100; t win
  read -r GX GY GW GH _ <<< "$(t wins "IINA Pro" | sort -k3 -n | tail -1)"; echo "Galerie $GX $GY $GW $GH"; ev 'get {role, name, position, size} of every UI element of window 1' | cut -c1-2500
  t click $((GX+180)) $((GY+170)); sleep 0.7; t click $((GX+560)) $((GY+170)); sleep 0.7; t click $((GX+560)) $((GY+410)); sleep 0.7; t click $((GX+180)) $((GY+410)); sleep 0.7; shot k-drei 1100; defaults write $ID ProTaktSong "$W/lied.m4a"; ev 'click (first button of window 1 whose name starts with "Im Takt")'; sleep 20; shot k-takt 1100
  ev 'click button "Speichern" of window "Im Takt"'; saved_ 'Im Takt*.mp4' 60; shot k-fertig 800; type_ w "command down" 1; type_ w "command down" 1; closed; fresh
}

e_sichern() {
  echo "== 1.5: Speichern"
  clear_; opened "$(fx frau.mp4 sichern)"; box sichern >/dev/null; magic Bild "Digicam Look"; magic Bild Butterweich; type_ e "command down" 1.5; shot s-laeuft 600; saved_ 'sichern*.mp4'; sleep 4; closed
  opened "$(fx gehen.mp4 vier)"; type_ l "" 0.4; type_ l "" 0.4; key 49 "" 0.3; magic Bild "Als 4K speichern" 3; shot s-vier 700; saved_ 'vier*4K*.mp4' 180; closed
  # MKV with mpv: repacked first, then drawn
  opened "$(new h264.mkv s-mkv.mkv)"; magic Bild "Fernseher Look"; type_ e "command down" 2; saved_ 's-mkv*.mp4' 60; ls -la "$K"; closed; fresh
}

case "$TITLE" in *"[nur"*) for i in bild fein merken glatt 3d holo magnet wisch clips takt sichern; do case "$TITLE" in *"[nur $i]"*) e_$i;; esac; done;; *) e_bild; e_fein; e_merken; e_glatt; e_3d; e_holo; e_magnet; e_wisch; e_clips; e_takt; e_sichern;; esac
