#!/bin/bash
# Opens the finished app on the build machine, uses it like a person would and prints small pictures into the log.
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
W="$HOME/IINATest"; D="$HOME/Downloads"; rm -rf "$W"; mkdir -p "$W" "$D"; cp -R testmedia/* "$W/"
python3 testpages.py testmedia "$HOME/seiten" && cp "$HOME/seiten"/*.html "$D/"
xcrun swiftc smoke_tool.swift -o /tmp/tool 2>&1 | grep error:
hdiutil attach -nobrowse -mountpoint /tmp/pro IINA-Pro-1.2.dmg >/dev/null
ditto "/tmp/pro/IINA Pro.app" "/Applications/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null
APP="/Applications/IINA Pro.app"; ID=local.iinapro.player
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
sleep 2
t() { /tmp/tool "$@"; }
pic() { sips -s format jpeg -s formatOptions "${3:-45}" -Z "${2:-1150}" "$OUT/$1.png" --out "$OUT/$1.jpg" >/dev/null; echo "@@IMG $1"; base64 -b 4000 -i "$OUT/$1.jpg"; echo "@@END"; }
shot() { screencapture -x "$OUT/$1.png"; pgrep -x "IINA Pro" >/dev/null && echo "shot $1 alive" || echo "shot $1 APP NOT RUNNING"; pic "$1" "$2"; check "$1"; }
part() { screencapture -x -R"$2" "$OUT/$1.png"; pic "$1" "${3:-520}" 55; }
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
ev() { lim 12 osascript -e "tell application \"System Events\" to tell process \"IINA Pro\" to $1" 2>&1 | sed 's/^/ev: /'; }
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
pro() { ev "click menu item \"$1\" of menu 1 of (last menu bar item of menu bar 1 whose name is \"IINA Pro\")"; sleep 1; }
skin() { ev "click menu item \"$1\" of menu 1 of menu item \"Leiste\" of menu 1 of (last menu bar item of menu bar 1 whose name is \"IINA Pro\")"; sleep 1; }
place() { ev "set size of window 1 to {$3, $4}"; ev "set position of window 1 to {$1, $2}"; sleep 1; }
home() { t move 30 500; sleep 1; }
box() { read -r X Y WW HH <<< "$(t win "$1")"; echo "Fenster $1: $X $Y $WW $HH"; }
low() { t move $((X+WW/2)) $((Y+HH-24)); sleep 1; }
# The icon service of the test machines often hangs from the start, then every program with an icon waits for it, even Safari.
# There, and only there, the copy under test gets a small library that leaves icons out.
lim 15 /tmp/tool icon /Applications/Safari.app "$OUT/00-safari.png" 2>/dev/null
if [ -f "$OUT/00-safari.png" ]; then echo "icons ok"; else
  F="$APP/Contents/Frameworks"; L=$(ls "$F" | grep -m1 fribidi); echo "icons hang, using $L"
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
  ID_=$(otool -D "$F/$L" | tail -1); V=$(otool -L "$F/$L" | sed -n 2p); C=$(sed -E 's/.*compatibility version ([0-9.]+).*/\1/' <<< "$V"); N=$(sed -E 's/.*current version ([0-9.]+).*/\1/' <<< "$V")
  mv "$F/$L" "$F/real-$L"; install_name_tool -id "@rpath/real-$L" "$F/real-$L" 2>/dev/null; codesign --force --sign - "$F/real-$L"
  xcrun clang -arch "$(uname -m)" -dynamiclib -fobjc-arc /tmp/shim.m -framework Foundation -o "$F/$L" -install_name "$ID_" -compatibility_version "$C" -current_version "$N" -Wl,-reexport_library,"$F/real-$L" -Wl,-rpath,@loader_path 2>&1 | grep -i error
  codesign --force --deep --sign - "$APP" 2>&1 | tail -1; codesign --verify --deep "$APP" && echo "copy signed"
fi
echo "== System"; sw_vers -productVersion; t sounds; system_profiler SPDisplaysDataType | grep Resolution

echo "== Prompts"
open "iinapro://prompt?path=$W/one.mp4"; sleep 9; shot 01-zuweisen; ev 'get name of every window'
key 49 "" 6; shot 02-vorschau 900; key 49 "" 1
key 36 "" 1.2; shot 03-zugewiesen 900; sleep 3; echo "Downloads:"; ls "$D"; echo "Papierkorb:"; ls "$HOME/.Trash"
[ -f "$D/1 Video.html" ] && echo "FEHLER: HTML noch da" || echo "GUT: HTML im Papierkorb"
open "iinapro://prompt?path=$W/one.mp4"; sleep 3; shot 04-prompt
type_ w "command down"
t service "$W/three.mp4" "$D/3 Anderes Video.html"; sleep 3; [ -f "$D/3 Anderes Video.html" ] && echo "FEHLER: Verbinden ging nicht" || echo "GUT: Verbinden ohne Fenster"
t service "$W/ton2.wav" "$W/two.mp4" "$D/4 Ton.html" "$D/2 Ohne Ergebnis.html"; sleep 4; shot 05-mehrere 900; key 36; ls "$D"
pro "Prompts vergleichen …"; sleep 2; shot 06-vergleich; type_ w "command down"

echo "== Leiste"
open -a "$APP" "$W/muster.mp4"; sleep 7; ev 'get {name, position, size} of every window'
place 180 90 960 540; home; box muster; shot 10-ruhig
low; shot 11-leiste; t win
t move $((X+WW*2/3)) $((Y+HH+22)); sleep 0.7; part 12-tropfen-zeit "$X,$((Y+HH-60)),$WW,110" 960
t move $((X+165)) $((Y+HH+22)); sleep 0.5; part 13-tropfen-ton "$X,$((Y+HH-60)),$WW,110" 960
(sleep 1.8; part 14-ziehen "$X,$((Y+HH-60)),$WW,110" 960) & t hold $((X+350)) $((Y+HH+22)) $((X+700)) $((Y+HH+22)); wait
type_ l "" 1; t click $((X+800)) $((Y+HH+22)); sleep 1; type_ l "" 1; low; t move $((X+500)) $((Y+HH+22)); sleep 0.5; part 15-ab "$X,$((Y+HH-60)),$WW,110" 960
t right $((X+500)) $((Y+HH+22)); sleep 1; shot 16-leistenmenue 900; key 53; sleep 1
skin "IINA Pro Dunkel"; home; low; t move $((X+600)) $((Y+HH+22)); sleep 0.6; shot 17-dunkel
home; place 180 200 960 540; box muster; BEFORE="$X $Y $WW $HH"; ev 'get {position, size} of window 1'
ev 'set position of window 1 to {180, 520}'; sleep 1; box muster; BEFORE="$X $Y $WW $HH"; low; sleep 0.5; shot 18-hochgerutscht 900; box muster; home; sleep 1; box muster
[ "$BEFORE" = "$X $Y $WW $HH" ] && echo "GUT: Fenster wieder am alten Platz" || echo "FEHLER: Platz vorher $BEFORE"
skin "IINA Pro Hell"; type_ f "control down, command down" 4; t move 700 400; sleep 3.5; shot 19-vollbild
SH=$(osascript -e 'tell application "Finder" to get bounds of window of desktop' | awk -F', ' '{print $4}'); t move 700 $((SH-12)); sleep 1.2; shot 20-vollbild-leiste; t move 700 300; sleep 1.5
type_ f "control down, command down" 4
skin "IINA Original"; place 180 90 960 540; box muster; t move $((X+400)) $((Y+300)); sleep 1; shot 21-original 900
skin "IINA Pro Hell"; t right $((X+400)) $((Y+300)); sleep 1; shot 22-rechtsklick 900; key 53
t move $((X+400)) $((Y+20)); sleep 1; shot 23-oben 900
type_ w "command down" 1
open -a "$APP" "$W/ton.wav"; sleep 5; box ton; low; shot 24-ton 900; type_ w "command down" 1

echo "== Bilder"
open -a "$APP" "$W/bilder/bild 1.jpg"; sleep 5; home; box bild; shot 30-bild 900
for i in 1 2 3 4 5 6 7 8; do key 124 "" 1; echo "Bild $i: $(t win | head -1)"; part "31-weiter-$i" "$(t win | head -1 | awk '{print $1","$2","$3","$4}')" 300; done
open -a "$APP" "$W/bilder/bild 3.png"; sleep 3; box "bild 3"; t scroll $((X+WW/4)) $((Y+HH/3)) 8; sleep 1; shot 32-zoom 700; t double $((X+WW/2)) $((Y+HH/2)); sleep 1; box "bild 3"
t move $((X+WW/2)) $((Y+18)); sleep 1; shot 33-name 700
low; shot 34-bildleiste 900
R=$((X+WW)); B=$((Y+HH+22))
t click $((R-128)) $B; sleep 0.8; shot 35-effekt 900; key 53
low; t click $((R-76)) $B; sleep 0.8; shot 36-dauer 900; key 53
low; t click $((R-28)) $B; sleep 0.8; shot 37-musik 900; key 53
SONGS=$(python3 -c "import json,binascii;print(binascii.hexlify(json.dumps([{'path':'$W/ton.wav','on':True},{'path':'$W/ton2.wav','on':True}]).encode()).decode())")
quit_
defaults write $ID ProShowSongs -data "$SONGS"; defaults write $ID ProShowSeconds -float 2; defaults write $ID ProShowEffects -array cube
open -a "$APP" "$W/bilder/bild 1.jpg"; sleep 6; box bild; low; t click $((X+WW-28)) $((Y+HH+22)); sleep 0.8; shot 38-lieder 700; key 53; home
for e in cube star spiral page blinds board pixel fly heart waves flash blend; do
  defaults write $ID ProShowEffects -array $e; sleep 0.4; key 49 "" 0.1; sleep 2.15; box . >/dev/null; read -r X Y WW HH <<< "$(t win | head -1 | cut -d' ' -f1-4)"; part "39-$e" "$X,$Y,$WW,$HH" 300; key 49 "" 0.4
done
defaults write $ID ProShowEffects -array; defaults write $ID ProShowSeconds -float 0; type_ f "control down, command down" 4; t win; where_ | tail -12; key 49 "" 6; t move 700 $((SH-12)); sleep 1.5; shot 40-diashow-vollbild 900; t win; key 53; key 53 "" 4; t win; where_ | tail -12
key 51 "command down" 2; ls "$W/bilder"; shot 41-nach-papierkorb 700
type_ g "command down" 4; shot 42-galerie-bilder 900; type_ w "command down"

echo "== Einstellungen"
type_ , "command down" 3; shot 50-einstellungen 900
ev 'click button "Alle Bilder mit IINA Pro öffnen" of window 1'; ev 'click (first button of entire contents of window 1 whose name is "Alle Bilder mit IINA Pro öffnen")'; sleep 5; shot 51-standard 900; t opens jpg png webp heic gif tiff svg psd mp4
for r in 2 3; do ev "select row $r of table 1 of scroll area 1 of window 1"; sleep 1; shot "52-seite-$r" 700; done
ev 'get name of every menu bar item of menu bar 1'; ev 'get name of every menu item of menu 1 of menu bar item 3 of menu bar 1'
type_ w "command down"
open "$W/bilder/bild 2.webp"; sleep 3; shot 53-doppelklick 700
quit_; pgrep -x "IINA Pro" && echo "still running"
screencapture -x "$OUT/54-dock.png"; sips -c 130 1100 --cropOffset 940 410 "$OUT/54-dock.png" >/dev/null; pic 54-dock 1100 70
echo "== Finder"
osascript -e 'tell application "Finder"' -e activate -e "open (POSIX file \"$W\" as alias)" -e 'set current view of front window to list view' -e 'set bounds of front window to {40, 60, 840, 560}' -e 'end tell'; sleep 4
t click 330 215; sleep 1; t right 330 215; sleep 4; shot 60-finder 900
lim 30 /tmp/tool icon "$APP" "$OUT/61-icon.png" 2>/dev/null; [ -f "$OUT/61-icon.png" ] && pic 61-icon 256 80
ls -la "$HOME/Library/Application Support/$ID" "$HOME/Library/Application Support/$ID/Seiten"
crash_
exit 0
