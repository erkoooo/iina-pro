# How the crop of Video > Crop behaves with sizes that are not simple. Part of engine.sh.
echo "== Zuschneiden"
R="$W/raster"; mkdir -p "$R"
film() { mkdir -p "$R/$2"; cp "raster/$1.mp4" "$R/$2/$2.mp4"; echo "$R/$2/$2.mp4"; }
crop_() { ev "click menu item $1 of menu 1 of menu item \"Crop\" of menu 1 of menu bar item \"Video\" of menu bar 1"; sleep "${2:-1.8}"; }
win_() { t photo "IINA Pro" "$OUT/$1.png" >/dev/null; pic "$1" 640; read -r X Y WW HH _ <<< "$(t win | awk '$3>200' | head -1)"; echo "$1: Fenster $WW x $HH"; }
size() { ev "set size of window 1 to {$1, $2}"; sleep 0.8; read -r X Y WW HH _ <<< "$(t win | awk '$3>200' | head -1)"; }
# Where the picture lies while the frame is being drawn: edge <aspect> gives left, top, width, height on the screen
edge() { python3 -c "
a=$1;w=$WW-40;h=$HH-104
pw,ph=(h*a,h) if w/h>a else (w,w/a)
print(int($X+20+(w-pw)/2),int($Y+24+(h-ph)/2),int(pw),int(ph))"; }
custom() { crop_ "(count of menu items of menu 1 of menu item \"Crop\" of menu 1 of menu bar item \"Video\" of menu bar 1)" 2; }
done_() { ev 'click (first button of window 1 whose title is "Done")'; sleep 2; }
ev 'get name of menu items of menu 1 of menu item "Crop" of menu 1 of menu bar item "Video" of menu bar 1'
echo "-- frei, ohne Zuschnitt vorher"
opened "$(film r1890x1070 frei)"; size 945 535; win_ z-frei-0; custom; read -r L T PW PH <<< "$(edge 1.76636)"; echo "Bild $L $T $PW $PH"; t drag $L $((T+PH/2)) $((L+100)) $((T+PH/2)); t drag $((L+PW/2)) $T $((L+PW/2)) $((T+60)); sleep 0.5; win_ z-frei-1; done_; win_ z-frei-2; since | grep -i "crop" | tail -2 | cut -c1-200
echo "-- noch einmal, während schon zugeschnitten ist"
custom; win_ z-zweimal-1; read -r L T PW PH <<< "$(edge 1.76636)"; t drag $L $((T+PH/2)) $((L+100)) $((T+PH/2)); sleep 0.5; win_ z-zweimal-2; done_; win_ z-zweimal-3; since | grep -i "crop" | tail -2 | cut -c1-200; type_ w "command down" 1
echo "-- 4:3 und dann das nächste Video der Liste"
A=$(film r1890x1070 liste-1); B=$(film r1080x1920 liste-2); mark; open -a "$APP" "$A" "$B"; sleep 4; size 945 535; crop_ '"4:3"'; win_ z-liste-1; since | grep -i "crop" | tail -2 | cut -c1-200; ev 'click menu item "Next Media" of menu 1 of menu bar item "Playback" of menu bar 1'; sleep 3; win_ z-liste-2; type_ w "command down" 1
echo "-- hochkant durch Drehung"
opened "$(film gedreht dreh)"; size 400 711; win_ z-dreh-0; custom; read -r L T PW PH <<< "$(edge 0.5625)"; t drag $((L+PW/2)) $T $((L+PW/2)) $((T+150)); sleep 0.5; win_ z-dreh-1; done_; win_ z-dreh-2; since | grep -i "crop" | tail -2 | cut -c1-200; type_ w "command down" 1
echo "-- PAL mit breiten Pixeln"
opened "$(film r720x576 pal)"; size 900 506; win_ z-pal-0; custom; read -r L T PW PH <<< "$(edge 1.7778)"; t drag $((L+PW/2)) $T $((L+PW/2)) $((T+100)); sleep 0.5; win_ z-pal-1; done_; win_ z-pal-2; since | grep -i "crop" | tail -2 | cut -c1-200; type_ w "command down" 1
echo "-- kleines Fenster"
opened "$(film r1890x1070 klein)"; size 285 161; custom; win_ z-klein-1; type_ w "command down" 1
