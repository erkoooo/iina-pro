#!/bin/bash
# Why does the icon service of the test machine hang?
cd "$(dirname "$0")"
OUT="$1"; mkdir -p "$OUT"
xcrun swiftc smoke_tool.swift -o /tmp/tool 2>&1 | grep error:
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }
deep() { sed -n '/Call graph/,/Total number/p' "$1" | sed -E 's/^[ +!:|]*//' | sed -E 's/  \(in ([^)]*)\).*/  [\1]/' | cut -c1-150; }
who() { for p in $(pgrep -x "$1"); do echo "--- $1 $p $(ps -o stat=,%cpu=,etime=,user= -p $p)"; sudo sample $p 1 -file /tmp/s.txt >/dev/null 2>&1; deep /tmp/s.txt | tail -"${2:-60}"; done; }
echo "== Hänger"
ps axo pid,user,%cpu,etime,comm | grep -i "icon\|metal\|MTLComp\|lsd\|Dock$\|Finder$" | grep -v grep
lim 25 /tmp/tool icon /Applications/Safari.app "$OUT/a.png" & sleep 4
who tool 45; who iconservicesagent 90; who iconservicesd 60; who Dock 40; wait
sudo ls -la /Library/Caches/com.apple.iconservices.store "$(getconf DARWIN_USER_CACHE_DIR)com.apple.iconservices"* 2>&1 | head -20
log show --last 2m --predicate 'process BEGINSWITH "iconservices" OR (process == "tool" AND NOT subsystem == "com.apple.xpc")' --style compact --info --debug 2>/dev/null | cut -c1-260 | tail -60
echo "== Versuch: Zwischenspeicher neu"
sudo rm -rf /Library/Caches/com.apple.iconservices.store; rm -rf "$(getconf DARWIN_USER_CACHE_DIR)com.apple.iconservicesagent" "$(getconf DARWIN_USER_CACHE_DIR)com.apple.iconservices" 
sudo killall -9 iconservicesd iconservicesagent; sleep 3
lim 60 /tmp/tool icon /Applications/Safari.app "$OUT/b.png"; ls -la "$OUT"
echo "== Versuch: Dienst neu"
launchctl kickstart -k gui/$(id -u)/com.apple.iconservices.iconservicesagent; sudo launchctl kickstart -k system/com.apple.iconservices.iconservicesd; sleep 3
lim 60 /tmp/tool icon /Applications/Safari.app "$OUT/c.png"; ls -la "$OUT"
echo "== Versuch: lsd"
sudo killall -9 lsd; sleep 5
lim 60 /tmp/tool icon /Applications/Safari.app "$OUT/d.png"; ls -la "$OUT"
