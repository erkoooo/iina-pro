S=../Sources; O=/tmp/bericht; rm -rf $O; mkdir -p $O
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos12.0" $S/ProCore.swift $S/ProFormat.swift $S/ProMovies.swift $S/ProBoxes.swift bericht.swift -o /tmp/bericht-tool 2>&1 | grep -E "error" | head -20
perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' 900 /tmp/bericht-tool "$PWD/bericht" "$PWD/../formate" $O
ls -la $O
for f in $O/*; do echo "@@FILE $(basename "$f")"; base64 -i "$f" -b 4000; echo "@@END"; done
