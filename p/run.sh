#!/bin/bash
cd "$(dirname "$0")"; mkdir -p "$HOME/fmt"; tar xJf fmt.tar.xz -C "$HOME/fmt"
sw_vers -productVersion; uname -m
L="-framework AppKit -framework AVFoundation -framework CoreMedia -framework MediaToolbox -framework QuartzCore -framework CoreVideo -framework CoreAudio -framework AudioToolbox"
xcrun clang -fobjc-arc -Wno-deprecated-declarations -O1 -mmacosx-version-min=12.0 probe3.m $L -o /tmp/probe3 && perl -e 'alarm 200; exec @ARGV' /tmp/probe3 "$HOME/fmt" 2>/dev/null
echo "== QuickTime"
cp "$HOME/fmt/h264-aac.mp4" "$HOME/Desktop/test.mp4"; open -a "QuickTime Player" "$HOME/Desktop/test.mp4"; sleep 12
screencapture -x /tmp/q.png; sips -s format jpeg -Z 900 /tmp/q.png --out /tmp/q.jpg >/dev/null; echo "@@IMG qt"; base64 -b 4000 -i /tmp/q.jpg; echo "@@END"
sample "QuickTime Player" 1 -file /tmp/s.txt >/dev/null 2>&1; sed -n '/DispatchQueue_1:/,/Thread_/p' /tmp/s.txt | sed -E 's/^[ +!:|]*//; s/  \(in ([^)]*)\).*/  [\1]/' | cut -c1-140 | tail -45
echo fertig
