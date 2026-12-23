#!/bin/bash
cd "$(dirname "$0")"; mkdir -p "$HOME/fmt"; tar xJf fmt.tar.xz -C "$HOME/fmt"
sw_vers; uname -m; system_profiler SPDisplaysDataType | head -30
L="-framework AppKit -framework AVFoundation -framework CoreMedia -framework MediaToolbox -framework VideoToolbox -framework QuartzCore -framework CoreVideo -framework CoreAudio -framework AudioToolbox -framework CoreImage"
xcrun clang -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability -O1 -mmacosx-version-min=12.0 probe2.m $L -o /tmp/probe2 || exit 1
FILES="h264-aac.mp4 hevc-hvc1.mp4 mpeg2-aac.mp4 mpeg2-ac3.vob mpeg2-pcm.mov mpeg4-aac.mp4 xvid-aac.mp4 prores-pcm.mov h263-aac.mov mjpeg-pcm.avi mpeg1-mp2.mpg h264-mp2.ts mpeg2-mp2.ts"
echo "== ohne Ausgang"; perl -e 'alarm 200; exec @ARGV' /tmp/probe2 "$HOME/fmt" $FILES 2>&1; echo "== mit Ausgang"; OUTPUT=1 perl -e 'alarm 200; exec @ARGV' /tmp/probe2 "$HOME/fmt" $FILES 2>&1
if [ "$(uname -m)" = arm64 ] || [[ "$(sw_vers -productVersion)" == 15* ]]; then
  xcrun clang -fobjc-arc -Wno-deprecated-declarations -O1 -mmacosx-version-min=12.0 probe.m $L -o /tmp/probe && perl -e 'alarm 900; exec @ARGV' /tmp/probe "$HOME/fmt" 2>/dev/null
fi
echo fertig
