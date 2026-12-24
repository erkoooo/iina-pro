# The looks and the movement on this machine.
S=../Sources; xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" $S/ProShader.swift $S/ProLens.swift linse.swift -o /tmp/linse 2>&1 | grep -E "error|warning: var" | head -40
cp linse.swift /tmp/main.swift; [ -x /tmp/linse ] || xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" $S/ProShader.swift $S/ProLens.swift /tmp/main.swift -o /tmp/linse 2>&1 | grep -E "error" | head -60
/tmp/linse bilder "$OUT"; for i in digicam blur tv sharp; do [ -f "$OUT/look-$i.png" ] && pic look-$i 960; done
