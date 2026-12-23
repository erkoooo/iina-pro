#!/bin/bash
cd "$(dirname "$0")"; mkdir -p "$HOME/fmt"; tar xJf fmt.tar.xz -C "$HOME/fmt"
sw_vers; uname -m; sysctl -n machdep.cpu.brand_string; system_profiler SPAudioDataType | head -40
xcrun clang -fobjc-arc -Wno-deprecated-declarations -O1 -mmacosx-version-min=12.0 probe.m -framework AppKit -framework AVFoundation -framework CoreMedia -framework MediaToolbox -framework VideoToolbox -framework QuartzCore -framework CoreVideo -framework CoreAudio -framework AudioToolbox -o /tmp/probe || exit 1
perl -e 'alarm 1500; exec @ARGV' /tmp/probe "$HOME/fmt" 2>/tmp/err.txt; echo "Ende $?"; sort /tmp/err.txt | uniq -c | sort -rn | head -20
