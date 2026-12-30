#!/bin/bash
# Opens the finished app on the build machine, uses it like a person would and prints small pictures into the log.
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
W="$HOME/IINATest"; D="$HOME/Downloads"; K="$HOME/Desktop"; rm -rf "$W"; mkdir -p "$W" "$D" "$K"; cp -R testmedia/* "$W/"
python3 testpages.py testmedia "$HOME/seiten" && cp "$HOME/seiten"/*.html "$D/"
xcrun swiftc smoke_tool.swift -o /tmp/tool 2>&1 | grep error:
hdiutil attach -nobrowse -mountpoint /tmp/pro IINA-Pro-*.dmg >/dev/null
ditto "/tmp/pro/IINA Pro.app" "/Applications/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null
APP="/Applications/IINA Pro.app"; ID=local.iinapro.player
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
sleep 2
t() { /tmp/tool "$@"; }
pic() { sips -s format jpeg -s formatOptions "${3:-45}" -Z "${2:-1150}" "$OUT/$1.png" --out "$OUT/$1.jpg" >/dev/null; echo "@@IMG $1"; base64 -b 4000 -i "$OUT/$1.jpg"; echo "@@END"; }
shot() { screencapture -x "$OUT/$1.png"; pgrep -x "IINA Pro" >/dev/null && echo "shot $1 alive" || echo "shot $1 APP NOT RUNNING"; pic "$1" "$2"; check "$1"; }
part() { screencapture -x -R"$2" "$OUT/$1.png"; pic "$1" "${3:-520}" 55; }
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
ev() { local c="${1//window 1/(first window whose name is not \"IINA Pro Bar\")}"; lim 12 osascript -e "tell application \"System Events\" to tell process \"IINA Pro\" to $c" 2>&1 | sed 's/^/ev: /'; }
with() { [ -n "$1" ] && echo " using {$1}"; }
key() { ev "key code $1$(with "$2")" ; sleep "${3:-0.6}"; }
type_() { ev "keystroke \"$1\"$(with "$2")"; sleep "${3:-0.6}"; }
quit_() { lim 15 osascript -e 'tell application "IINA Pro" to quit' 2>&1; sleep 3; }
where_() { sample "IINA Pro" 1 -file /tmp/sample.txt >/dev/null 2>&1; sed -n '/DispatchQueue_1:/,/Thread_/p' /tmp/sample.txt | sed -E 's/^[ +!:|]*//; s/  \(in ([^)]*)\).*/  [\1]/' | cut -c1-140 | tail -42 | sed 's/^/  | /'; }
# What the newest crash report says.
crash_() {
  sleep 3; for f in "$HOME/Library/Logs/DiagnosticReports/"*IINA*.ips; do
    [ -f "$f" ] && [ ! -f "$f.seen" ] && touch "$f.seen" && python3 - "$f" <<'P'
import json,sys
t=open(sys.argv[1]).read(); d=json.loads(t[t.index('\n')+1:]); im=d.get('usedImages',[])
print('FEHLER: ABSTURZ',d.get('exception'),d.get('termination',{}).get('indicator'),json.dumps(d.get('asi'))[:400])
def show(fr,n): 
    for x in fr[:n]: print('  >',(im[x['imageIndex']].get('name') if x.get('imageIndex',-1)<len(im) else '?'),x.get('symbol'),x.get('symbolLocation'))
if d.get('lastExceptionBacktrace'): show(d['lastExceptionBacktrace'],22); print('  --')
for th in d['threads']:
    if th.get('triggered'): show(th['frames'],22)
P
  done
}
# Says where the app is stuck and starts it again.
check() {
  pgrep -x "IINA Pro" >/dev/null || { crash_; return; }
  lim 6 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get count of menu bars' >/tmp/menus 2>&1
  [ "$(cat /tmp/menus)" = 1 ] && return
  sleep 5; lim 10 osascript -e 'tell application "System Events" to tell process "IINA Pro" to get count of menu bars' >/tmp/menus 2>&1; [ "$(cat /tmp/menus)" = 1 ] && return
  echo "FEHLER: App hängt bei $1: $(cat /tmp/menus)"; where_
  pkill -9 -x "IINA Pro"; sleep 2
}
pro() { ev "click menu item \"$1\" of menu 1 of (last menu bar item of menu bar 1 whose name is \"Tools\")"; sleep 1; }
skin() { ev "click menu item \"$1\" of menu 1 of menu item \"Bar\" of menu 1 of (last menu bar item of menu bar 1 whose name is \"Tools\")"; sleep 1; }
place() { ev "set size of window 1 to {$3, $4}"; ev "set position of window 1 to {$1, $2}"; sleep 1; }
home() { t move 30 500; sleep 1; }
fresh() { quit_; pkill -9 -x "IINA Pro" && sleep 1; pkill -x CoreServicesUIAgent; true; }
good() { echo "GUT: $1"; }
bad() { echo "FEHLER: $1"; }
want() { [ "$2" = "$3" ] && good "$1" || bad "$1 (ist: $2, soll: $3)"; }
finder() { osascript -e 'tell application "Finder"' -e activate -e 'close every window' -e "open (POSIX file \"$1\" as alias)" -e 'set current view of front window to list view' -e "set bounds of front window to {40, 60, 840, 560}" -e 'end tell' >/dev/null 2>&1; sleep 3; }
warm() { ps -o %cpu=,rss= -p "$(pgrep -x "IINA Pro" | head -1)" | awk '{printf "Last '"$1"': %s %% CPU, %d MB\n", $1, $2/1024}'; }
box() { read -r X Y WW HH <<< "$(t win "$1")"; echo "Fenster $1: $X $Y $WW $HH"; }
low() { t move $((X+WW/2)) $((Y+HH+22)); sleep 1; }
# The icon service of the test machines often hangs from the start, then every program with an icon waits for it, even Safari.
# There, and only there, the copy under test gets a small library that leaves icons out.
lim 15 /tmp/tool icon /Applications/Safari.app "$OUT/00-safari.png" 2>/dev/null
if [ -f "$OUT/00-safari.png" ]; then echo "icons ok"; else
  echo "icons hang"
  log show --last 4m --predicate 'process == "launchd" AND eventMessage CONTAINS "iconservicesagent"' --style compact 2>/dev/null | cut -c1-230 | tail -12
  cat > /tmp/shim.m <<'M'
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
static id (*old)(id, SEL, id);
static id quick(NSXPCConnection *s, SEL c, void (^fail)(NSError *)) {
  if (![s.serviceName containsString:@"iconservices"]) return old(s, c, fail);
  if (fail) fail([NSError errorWithDomain:NSCocoaErrorDomain code:4099 userInfo:nil]);
  return nil;
}
__attribute__((constructor)) static void start(void) {
  Method m = class_getInstanceMethod([NSXPCConnection class], @selector(synchronousRemoteObjectProxyWithErrorHandler:));
  if (m) old = (void *)method_setImplementation(m, (IMP)quick);
  [[NSString stringWithFormat:@"%d", m != NULL] writeToFile:@"/tmp/shim-loaded" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
M
  calm() {
    local F="$1/Contents/Frameworks" L ID_ V C N; L=$(ls "$F" | grep -m1 fribidi)
    ID_=$(otool -D "$F/$L" | tail -1); V=$(otool -L "$F/$L" | sed -n 2p); C=$(sed -E 's/.*compatibility version ([0-9.]+).*/\1/' <<< "$V"); N=$(sed -E 's/.*current version ([0-9.]+).*/\1/' <<< "$V")
    mv "$F/$L" "$F/real-$L"; install_name_tool -id "@rpath/real-$L" "$F/real-$L" 2>/dev/null; codesign --force --sign - "$F/real-$L"
    xcrun clang -arch "$(uname -m)" -dynamiclib -fobjc-arc /tmp/shim.m -framework Foundation -o "$F/$L" -install_name "$ID_" -compatibility_version "$C" -current_version "$N" -Wl,-reexport_library,"$F/real-$L" -Wl,-rpath,@loader_path 2>&1 | grep -i error
    codesign --force --deep --sign - "$1" 2>&1 | tail -1; codesign --verify --deep "$1" && echo "copy signed"
  }
  calm "$APP"
fi
echo "== System"; sw_vers -productVersion; uname -m; t sounds; system_profiler SPDisplaysDataType 2>/dev/null | grep Resolution
START=$(date '+%Y-%m-%d %H:%M:%S')
# Only the two engines, for a quick answer while working on them.
trouble() { log show --start "$START" --predicate 'process == "IINA Pro" AND (eventMessage CONTAINS[c] "constraint" OR eventMessage CONTAINS[c] "exception" OR eventMessage CONTAINS[c] "layoutSubtree" OR eventMessage CONTAINS[c] "re-entrant" OR eventMessage CONTAINS[c] "main thread")' --style compact 2>/dev/null | cut -c1-300 | sort -u -k5 | head -40; }
case "$TITLE" in *"[engine]"*) . ./engine.sh; trouble; crash_; exit 0;; esac

echo "== Prompts"
open "iinapro://prompt?path=$W/one.mp4"; sleep 9; shot 01-zuweisen
key 49 "" 10; shot 02-vorschau 900; key 49 "" 1
key 36 "" 1.2; shot 03-zugewiesen 700; sleep 3
[ -f "$D/1 Video.html" ] && bad "HTML noch da" || good "HTML im Papierkorb"
open "iinapro://prompt?path=$W/one.mp4"; sleep 3; shot 04-prompt
ev 'click button "Copy Prompt" of window 1'; sleep 1; pbpaste | grep -q "geht mit image2" && good "Prompt in der Zwischenablage" || bad "Prompt kopieren"
ev 'click button "Export" of window 1'; sleep 3; ls "$K"; grep -q "geht mit image2" "$K/one.html" && good "HTML auf dem Schreibtisch" || bad "Export"
grep -c "erika.beispiel" "$K/one.html" | sed 's/^/Stellen mit der erfundenen Mail im Export: /'
ev 'click button "Original Page" of window 1'; sleep 5; shot 05-originalseite 700; type_ w "command down"
# References: look at one, drag one to the desktop
ev 'set position of window 1 to {580, 98}'; sleep 0.5; t click 761 538; sleep 2; shot 05b-ansehen 700; type_ w "command down"
t hold 761 538 1700 700; sleep 3; ls "$K"; [ -f "$K/image1.png" ] && cmp "$K/image1.png" "$W/bild.png" && good "Referenz auf den Schreibtisch gezogen" || bad "Referenz ziehen"
type_ w "command down"
t service "$W/three.mp4" "$D/3 Anderes Video.html"; sleep 3; [ -f "$D/3 Anderes Video.html" ] && bad "Verbinden" || good "Verbinden ohne Fenster"
t service "$W/ton2.wav" "$W/two.mp4" "$D/4 Ton.html" "$D/2 Ohne Ergebnis.html"; sleep 4; shot 06-mehrere 700; key 36
want "nur die passende HTML ist weg" "$(ls "$D" | tr '\n' '|')" "2 Ohne Ergebnis.html|5 Andere Seite.html|6 Leer.html|"
# A file that already has a prompt: first no, then yes.
t service "$W/one.mp4" "$D/5 Andere Seite.html"; sleep 3; shot 07-ersetzen 700; key 53 "" 2; [ -f "$D/5 Andere Seite.html" ] && good "Abbrechen lässt alles" || bad "Abbrechen"
t service "$W/one.mp4" "$D/5 Andere Seite.html"; sleep 3; key 36 "" 4; [ -f "$D/5 Andere Seite.html" ] && bad "Ersetzen" || good "Ersetzen"
open "iinapro://prompt?path=$W/one.mp4"; sleep 3; shot 08-ersetzt 700; type_ w "command down"
# Strange names
S="$W/Ä ö #1 100% ✨ (neu).mp4"; cp -X "$W/two.mp4" "$S"; t service "$S" "$D/2 Ohne Ergebnis.html"; sleep 4; key 36 "" 1
[ -f "$D/2 Ohne Ergebnis.html" ] && bad "Name mit Sonderzeichen" || good "Name mit Sonderzeichen"
t service "$S"; sleep 3; shot 09-sonderzeichen 700; type_ w "command down"
pro "Compare Prompts …"; sleep 2; shot 10-vergleich 900; type_ w "command down"

# Two at once: the second one waits.
cp -X "$W/one.mp4" "$W/x1.mp4"; cp -X "$W/three.mp4" "$W/x2.mp4"; mkdir -p "$W/paar"; cp "$HOME/seiten/1 Video.html" "$W/paar/x1.html"; cp "$HOME/seiten/3 Anderes Video.html" "$W/paar/x2.html"
t service "$W/x1.mp4" "$W/paar/x1.html" & t service "$W/x2.mp4" "$W/paar/x2.html" & wait; sleep 5; want "zwei Zuweisungen auf einmal" "$(ls "$W/paar" | wc -l | tr -d ' ')" 0
fresh

echo "== Clips"
open -a "$APP" "$W/one.mp4"; sleep 5; type_ g "command down" 5; shot 10b-galerie 900
read -r X Y WW HH <<< "$(t win Gallery)"; ev 'click (first checkbox of window 1)'; sleep 1
t click $((X+180)) $((Y+180)); sleep 1; t click $((X+540)) $((Y+180)); sleep 1; t click $((X+900)) $((Y+180)); sleep 2; shot 10c-verbinden 900
ev 'click button "Join" of window 1'; sleep 9; shot 10d-verbunden 700; ls "$K"
type_ w "command down"; fresh

echo "== Leiste"
open -a "$APP" "$W/muster.mp4"; sleep 7
place 180 90 960 540; home; box muster; low; shot 11-leiste 900
Q="$X,$((Y+HH-60)),$WW,110"; B=$((Y+HH+22))
t move $((X+WW*2/3)) $B; sleep 0.7; part 12-tropfen-zeit "$Q" 960
t move $((X+165)) $B; sleep 0.5; part 13-tropfen-ton "$Q" 960
(sleep 2.6; part 14-ziehen "$Q" 960) & t hold $((X+580)) $B $((X+820)) $B; wait
type_ l "" 1; t click $((X+800)) $B; sleep 1; type_ l "" 1; low; t move $((X+650)) $B; sleep 0.5; part 15-ab "$Q" 960
t click $((X+107)) $B; sleep 0.7; part 16-stumm "$Q" 960; t click $((X+107)) $B; sleep 0.4
t click $((X+52)) $B; sleep 0.7; part 17-pause "$Q" 960; warm "Video in Pause"; t click $((X+52)) $B
t right $((X+500)) $B; sleep 1; shot 18-leistenmenue 700; key 53; sleep 1
skin "IINA Pro Dark"; home; low; t move $((X+600)) $B; sleep 0.6; shot 19-dunkel 900; home
# Just above the Dock, then half behind it: the window makes room and goes back.
for y in 440 700; do
  ev "set position of window 1 to {180, $y}"; sleep 1; box muster; OLD="$X $Y $WW $HH"; for d in $(seq 1050 -5 950); do t move $((X+WW/2)) $d; sleep 0.3; [ -n "$(t strip)" ] && break; done; echo "Leiste kam bei $d"; sleep 1; shot "20-platz-$y" 700; box muster; NEW="$Y"; home; sleep 1; box muster
  want "Fenster wieder am alten Platz ($y)" "$X $Y $WW $HH" "$OLD"; [ "$NEW" -lt "$Y" ] && good "ist hochgerutscht" || bad "nicht hochgerutscht"
done
place 180 90 960 540; box muster
t move $((X+400)) $((Y+20)); sleep 1; shot 21-oben 700
skin "IINA Original"; t move $((X+400)) $((Y+300)); sleep 1; t move $((X+440)) $((Y+320)); sleep 0.5; shot 22-original 700
skin "IINA Pro Light"; t right $((X+400)) $((Y+300)); sleep 1; shot 23-rechtsklick 700; t right $((X+400)) $((Y+300)); sleep 0.6
type_ e "command down" 4; ls "$K"; ls "$W" | grep -i "a-b\|muster" ; shot 24-ab-export 700; key 53
type_ w "command down" 1
open -a "$APP" "$W/ton.wav"; sleep 5; box ton; low; shot 25-ton 700; type_ w "command down" 1

echo "== Ziehen"
mkdir -p "$W/zieh1" "$W/zieh2" "$W/zieh3"; cp "$HOME/seiten/1 Video.html" "$W/zieh1/a.html"; cp "$W/ton2.wav" "$W/zieh2/a.wav"; cp "$HOME/seiten/5 Andere Seite.html" "$W/zieh3/a.html"
open -a "$APP" "$W/muster.mp4"; sleep 6; place 900 120 900 506; finder "$W/zieh1"
(sleep 2.4; shot 26-ziehen-html 900) & t hold 285 156 1300 380; wait; sleep 2; shot 27-nach-ziehen 700; [ -f "$W/zieh1/a.html" ] && bad "HTML aufs Video ziehen" || good "HTML aufs Video ziehen"
fresh; open -a "$APP" "$W/bilder/bild 1.jpg"; sleep 6; ev 'set position of window 1 to {900, 120}'; finder "$W/zieh2"
t hold 285 156 1300 380; sleep 2; defaults read $ID ProShowSongs | head -3; box bild; low; t click $((X+WW-28)) $((Y+HH+22)); sleep 0.8; shot 28-lied-gezogen 700; key 53; finder "$W/zieh3"
t hold 285 156 1300 380; sleep 3; shot 29-html-auf-bild 700; [ -f "$W/zieh3/a.html" ] && bad "HTML aufs Bild ziehen" || good "HTML aufs Bild ziehen"
fresh; defaults delete $ID ProShowSongs

echo "== Bilder"
open -a "$APP" "$W/bilder/bild 1.jpg"; sleep 5; home; box bild; shot 30-bild 700
for i in 1 2 3 4 5 6 7 8; do key 124 "" 0.9; L=$(t win | head -1); echo "Bild $i: $L"; done; warm "nach 8 Bildern"
open -a "$APP" "$W/bilder/bild 3.png"; sleep 3; box "bild 3"; t scroll $((X+WW/4)) $((Y+HH/3)) 8; sleep 1; shot 32-zoom 700; t double $((X+WW/2)) $((Y+HH/2)); sleep 1
t move $((X+WW/2)) $((Y+18)); sleep 1; shot 33-name 700
low; R=$((X+WW)); B=$((Y+HH+22))
t click $((R-128)) $B; sleep 0.8; shot 35-effekt 900; key 53
low; t click $((R-76)) $B; sleep 0.8; shot 36-dauer 700; key 53
home; warm "Bild steht still"
fresh
SONGS=$(python3 -c "import json,binascii;print(binascii.hexlify(json.dumps([{'path':'$W/ton.wav','on':True},{'path':'$W/ton2.wav','on':True}]).encode()).decode())")
defaults write $ID ProShowSongs -data "$SONGS"; defaults write $ID ProShowSeconds -float 2; defaults write $ID ProShowEffects -array flip
open -a "$APP" "$W/bilder/bild 1.jpg"; sleep 6; box bild; low; t click $((X+WW-28)) $((Y+HH+22)); sleep 0.8; shot 38-lieder 700; key 53; home
for e in blend page shatter pixel dissolve spin flip heart star circle board blinds; do
  defaults write $ID ProShowEffects -array $e; sleep 0.4; key 49 "" 0.1; sleep 2.15; read -r X Y WW HH <<< "$(t win | head -1 | cut -d' ' -f1-4)"; part "39-$e" "$X,$Y,$WW,$HH" 300; key 49 "" 0.4
done
defaults write $ID ProShowEffects -array; defaults write $ID ProShowSeconds -float 0; key 49 "" 9; warm "Diashow"; shot 40-diashow 700; key 49 "" 1
A=$(t win | head -1 | cut -d' ' -f6-); key 51 "command down" 3; [ -n "$A" ] && [ -f "$W/bilder/$A" ] && bad "In den Papierkorb: $A" || good "In den Papierkorb: $A"; shot 41-nach-papierkorb 700
L=$(t win | head -1); read -r X Y WW HH REST <<< "$L"; t right $((X+WW/2)) $((Y+HH/2)); sleep 1; shot 42-bildmenue 700; key 53
type_ g "command down" 4; shot 43-galerie-bilder 900; type_ w "command down"
# A folder with many pictures and one very large picture
mkdir -p "$W/viele"; for i in $(seq 1 3000); do cp -c "$W/bild2.png" "$W/viele/b$i.png"; done; sips -z 9000 12000 "$W/bild.png" --out "$W/viele/riesig.png" >/dev/null
open -a "$APP" "$W/viele/b1500.png"; sleep 5; box b1500; low; sleep 0.5; shot 44-viele 700; key 124 "" 1; t win | head -2
A=$(date +%s); open -a "$APP" "$W/viele/riesig.png"; for i in $(seq 1 30); do t win riesig | grep -q . && break; sleep 1; done; echo "12000 × 9000 nach $(( $(date +%s) - A )) s"; sleep 2; shot 45-riesig 700; warm "Riesenbild"
type_ g "command down" 9; shot 46-galerie-viele 900; warm "Galerie mit 3000"
fresh; pgrep -x "IINA Pro" && bad "beendet sich nicht" || good "beendet sich"

echo "== Auswahl"
# Three files chosen in Finder: one list, in the order of the clicks.
mkdir -p "$W/wahl"; i=0; for f in a b c d e; do cp -X "$W/one.mp4" "$W/wahl/$f.mp4"; done; mkdir -p "$W/wahl2"; cp -X "$W/bilder/bild 1.jpg" "$W/wahl2/a.jpg"; cp -X "$W/bilder/bild 2.webp" "$W/wahl2/b.webp"; cp -X "$W/bilder/bild 3.png" "$W/wahl2/c.png"; cp -X "$W/bilder/gedreht.jpg" "$W/wahl2/d.jpg"
t default "$APP" mp4 jpg webp png; t opens mp4 jpg webp png
S="$HOME/Library/Application Support/$ID/Sessions-v1.json"
list() { python3 - "$S" <<'P'
import json,os,sys
def walk(x):
    if isinstance(x,dict):
        if x.get('playlist'): print('Liste:',' '.join(os.path.basename(p) for p in x['playlist']))
        for v in x.values(): walk(v)
    elif isinstance(x,list):
        for v in x: walk(v)
walk(json.load(open(sys.argv[1])).get('last'))
P
}
# Command O where the app could be made the default, otherwise the way of "Open with".
open_() {
  if t opens "$1" | grep -q "IINA Pro"; then echo "mit Befehl O"; lim 10 osascript -e 'tell application "System Events" to keystroke "o" using command down'; return; fi
  echo "mit dem Menü Öffnen mit"; lim 25 osascript -e 'tell application "System Events" to tell process "Finder"' -e 'click menu bar item "File" of menu bar 1' -e 'delay 1' -e 'click menu item "Open With" of menu 1 of menu bar item "File" of menu bar 1' -e 'delay 2' \
    -e 'click (first menu item of menu 1 of menu item "Open With" of menu 1 of menu bar item "File" of menu bar 1 whose name starts with "IINA Pro")' -e 'end tell' 2>&1 | cut -c1-200
}
finder "$W/wahl"; t click 285 196; sleep 0.6; t add 285 156; sleep 0.6; t add 285 236; sleep 0.8; osascript -e 'tell application "Finder" to get selection as alias list' 2>&1 | tr ',' '\n' | sed 's/.*://' | tr '\n' ' '; echo; shot 47-auswahl 700
open_ mp4; sleep 7; t win; shot 48-liste 700; fresh; list | sort -u
want "Liste in der Reihenfolge der Klicks" "$(list | sort -u)" "Liste: c.mp4 a.mp4 e.mp4"
finder "$W/wahl2"; t click 285 216; sleep 0.6; t add 285 176; sleep 0.6; t add 285 156; sleep 0.8
open_ jpg; sleep 6; N=""; for i in 1 2 3; do N="$N $(t win | head -1 | cut -d' ' -f6-)"; key 124 "" 1; done; want "Bilder in der Reihenfolge der Klicks" "$N" " d.jpg b.webp a.jpg"
fresh
open -a "$APP" "$W/wahl/d.mp4" "$W/ton.wav" "$W/wahl/b.mp4"; sleep 6; key 36 "" 2; t win; fresh; want "Video, Ton, Video" "$(list | sort -u)" "Liste: d.mp4 ton.wav b.mp4"

echo "== Einstellungen"
open -a "$APP"; sleep 5; shot 49-start 700; ev 'click menu item 1 of menu 1 of menu bar item 2 of menu bar 1'; sleep 2; shot 49b-ueber 700; type_ w "command down"
type_ , "command down" 3; t win; read -r X Y WW HH <<< "$(t win | awk '$3>700{print;exit}')"; shot 50-einstellungen 900
for r in 1 2 3 4 5 6 7 8; do t click $((X+99)) $((Y+101+38*r)); sleep 1.2; shot "51-seite-$r" 700; done
t click $((X+99)) $((Y+101)); sleep 1; t click $((X+469)) $((Y+132)); sleep 1; shot 51b-dunkel 700; defaults read $ID ProSkin; t click $((X+300)) $((Y+132)); sleep 1; defaults read $ID ProSkin
t click $((X+335)) $((Y+291)); sleep 7; shot 52-standard 700; t opens jpg png webp heic gif tiff svg psd mp4
type_ w "command down"; open "$W/bilder/bild 2.webp"; sleep 4; shot 53-doppelklick 700
for m in 3 4 5 6 7 8 9 10 11 12; do ev "get name of every menu item of menu 1 of menu bar item $m of menu bar 1" | cut -c1-900; done
fresh

echo "== Finder"
mkdir -p "$W/klick"; cp "$W/two.mp4" "$W/klick/video.mp4"; finder "$W/klick"; t click 285 156; sleep 1; t right 285 156; sleep 4; shot 60-finder 900; key 53; key 53
[ -f "$OUT/00-safari.png" ] && { t icon "$APP" "$OUT/61-icon.png"; pic 61-icon 256 80; }

echo "== Vollbild"
defaults write com.apple.dock autohide -bool true; killall Dock; sleep 4
# IINA's own way first. The way of macOS needs the Dock, which does not work on every test machine, so TextEdit has to try it as well.
defaults write $ID useLegacyFullScreen -bool true; open -a "$APP" "$W/muster.mp4"; sleep 6; place 180 90 960 540; box muster; OLD="$X $Y $WW $HH"
type_ f "control down, command down" 3; t move 700 400; sleep 3.5; shot 70-voll 900; SH=$(t win muster | awk '{print $4}'); echo "Höhe $SH"
t move 700 $((SH-14)); sleep 1.2; shot 71-voll-leiste 900; t move 760 $((SH-30)); sleep 0.6; shot 72-voll-tropfen 900; t move 700 300; sleep 1.5; shot 73-voll-ohne 700
type_ f "control down, command down" 3; box muster; want "Fenster nach dem Vollbild" "$X $Y $WW $HH" "$OLD"; fresh; defaults delete $ID useLegacyFullScreen
lim 20 osascript -e 'tell application "TextEdit"' -e activate -e 'make new document' -e 'end tell' >/dev/null 2>&1; sleep 4
lim 15 osascript -e 'tell application "System Events" to tell process "TextEdit" to set value of attribute "AXFullScreen" of window 1 to true' 2>&1; sleep 5; shot 74-textedit 700; t wins TextEdit
lim 15 osascript -e 'tell application "System Events" to tell process "TextEdit" to get value of attribute "AXFullScreen" of window 1' 2>&1; pkill -x TextEdit; sleep 3
open -a "$APP" "$W/muster.mp4"; sleep 6; box muster; OLD="$X $Y $WW $HH"; type_ f "control down, command down" 5; t move 700 $((SH-14)); sleep 1.2; shot 75-voll-macos 900; t win
type_ f "control down, command down" 4; box muster; want "Fenster nach dem Vollbild von macOS" "$X $Y $WW $HH" "$OLD"; fresh
open -a "$APP" "$W/bilder/bild 3.png"; sleep 5; box "bild 3"; OLD="$X $Y $WW $HH"; type_ f "" 5; t move 700 $((SH-14)); sleep 1.2; shot 76-bild-voll 900; key 49 "" 5; shot 77-diashow-voll 700; key 53; key 53 "" 4; t win | head -3; shot 78-bild-danach 700
fresh
. ./engine.sh
echo "== Zum Schluss"
ls -la "$HOME/Library/Application Support/$ID" "$HOME/Library/Application Support/$ID/Seiten"
trouble
crash_
exit 0
