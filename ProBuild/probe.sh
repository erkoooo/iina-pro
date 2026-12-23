#!/bin/bash
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
xcrun swiftc smoke_tool.swift -o /tmp/tool 2>&1 | grep error:
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
one() { local a=$(date +%s); lim 40 /tmp/tool icon "$2" "$OUT/$1.png"; echo "icon $1: exit $? after $(( $(date +%s) - a )) s"; [ -f "$OUT/$1.png" ] && { sips -s format jpeg -Z 200 "$OUT/$1.png" --out "$OUT/$1.jpg" >/dev/null; echo "@@IMG $1"; base64 -b 4000 -i "$OUT/$1.jpg"; echo "@@END"; }; }
agents() { for a in iconservicesagent iconservicesd; do for p in $(pgrep -f $a); do echo "--- $a $p $(ps -o %cpu=,etime= -p $p)"; sudo sample $p 1 -file /tmp/s$p.txt >/dev/null 2>&1; grep -v "^ *$" /tmp/s$p.txt | sed -n '/Call graph/,/Total number/p' | cut -c1-200 | head -${1:-60}; done; done; }
echo "== vorher"
one p1-safari /Applications/Safari.app; one p2-mp4 "$PWD/testmedia/one.mp4"; one p3-html "$PWD/README.md"
hdiutil attach -nobrowse -mountpoint /tmp/pro IINA-Pro-1.2.dmg >/dev/null
ditto "/tmp/pro/IINA Pro.app" "/Applications/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/IINA Pro.app"
sleep 2; echo "== nachher"
one p4-mp4 "$PWD/testmedia/two.mp4"; one p5-app "/Applications/IINA Pro.app"; agents 80
one p6-mkv /tmp/x.mkv; one p7-textedit /System/Applications/TextEdit.app
xcrun --sdk macosx assetutil -I "/Applications/IINA Pro.app/Contents/Resources/Assets.car" | grep -i -B2 -A14 '"Icon' | head -150
log show --last 3m --predicate 'process == "iconservicesagent" OR subsystem == "com.apple.iconservices"' --style compact 2>/dev/null | tail -40 | cut -c1-250
