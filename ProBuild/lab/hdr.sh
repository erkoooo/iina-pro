# Films with more colours and light, without the app.
mkdir -p /tmp/hdr.d; cp hdr.swift /tmp/hdr.d/main.swift
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" /tmp/hdr.d/main.swift -o /tmp/hdr 2>&1 | grep -E "error" | head; perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' 200 /tmp/hdr ../formate
