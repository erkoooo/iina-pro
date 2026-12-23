#!/bin/bash
cd "$(dirname "$0")"; mkdir -p "$HOME/fmt"; tar xJf fmt.tar.xz -C "$HOME/fmt"
sw_vers -productVersion; uname -m
L="-framework AppKit -framework AVFoundation -framework CoreMedia -framework QuartzCore -framework CoreVideo"
xcrun clang -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability -O1 -mmacosx-version-min=12.0 probe4.m $L -o /tmp/probe4 && perl -e 'alarm 400; exec @ARGV' /tmp/probe4 "$HOME/fmt" 2>/dev/null
echo fertig
