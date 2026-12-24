# Asks the single parts of the app, without windows. TEILE says which ones, otherwise all of them.
I=$(ls ../IINA-Pro-*.dmg 2>/dev/null | head -1)
if [ -n "$I" ]; then
  hdiutil attach -readonly -nobrowse -mountpoint /tmp/pro "$I" >/dev/null && ditto "/tmp/pro/IINA Pro.app" "$OUT/IINA Pro.app"; hdiutil detach /tmp/pro >/dev/null; xattr -cr "$OUT/IINA Pro.app"
  for part in ${TEILE:-takt schleife kin folgen matte tiefe job glatt taktfilm}; do
    PROLAB=$part FILMS="$PWD/../effekte" OUT="$OUT" perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' ${LANGE:-300} "$OUT/IINA Pro.app/Contents/MacOS/IINA Pro" 2>/tmp/lab.err | grep -v "^$"; echo "Ende ${PIPESTATUS[0]}"; grep -iE "fatal|assert|exception|crash" /tmp/lab.err | head -5
    ls -t ~/Library/Logs/DiagnosticReports/IINA* 2>/dev/null | head -1 | while read -r f; do echo "ABSTURZ $f"; python3 - "$f" <<'P'
import json,sys
t=open(sys.argv[1]).read().split('\n',1); d=json.loads(t[1]); print(d.get('exception'),d.get('asi'))
th=d['threads'][d.get('faultingThread',0)]
for f in th['frames'][:14]: print('  ',f.get('symbol','?'),f.get('sourceFile',''),f.get('sourceLine',''))
P
      rm -f "$f"; done
  done
  for f in "$OUT"/*.png; do [ -f "$f" ] || continue; n=$(basename "$f" .png); [ "$n" = bild ] || pic "$n" 1500; done
else echo "keine App"; fi
