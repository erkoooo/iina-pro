# Times of the pictures, without the app.
mkdir -p /tmp/zeiten.d; cp zeiten.swift /tmp/zeiten.d/main.swift
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" /tmp/zeiten.d/main.swift -o /tmp/zeiten 2>&1 | grep -E "error" | head; /tmp/zeiten ..
