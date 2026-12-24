# The looks and the movement on this machine.
S=../Sources; mkdir -p /tmp/linse.d; cp linse.swift /tmp/linse.d/main.swift
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" $S/ProShader.swift $S/ProLens.swift /tmp/linse.d/main.swift -o /tmp/linse 2>&1 | grep -E "error|warning: var" | head -60
/tmp/linse bilder "$OUT" ../testmedia ../formate; for i in digicam blur tv sharp mitte; do [ -f "$OUT/look-$i.png" ] && pic look-$i 960; done
