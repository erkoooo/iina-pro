#!/bin/bash
# run.sh <experiment> <folder for results>. Pictures go into the log as text, because nothing else can be read from outside.
set -uo pipefail
cd "$(dirname "$0")"; OUT="$2"; mkdir -p "$OUT"
sw_vers; uname -m; xcodebuild -version; sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu
pic() { local w="${2:-900}"; sips -s format jpeg -s formatOptions 82 --resampleWidth "$w" "$OUT/$1.png" --out "$OUT/$1.jpg" >/dev/null 2>&1; echo "@@IMG $1"; base64 -i "$OUT/$1.jpg"; echo "@@END"; }
# Line 5 of start.txt may name single parts of the app.
export TEILE="$(sed -n 5p start.txt)"
for part in $1; do echo "== $part"; source "./$part.sh"; done
