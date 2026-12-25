# Builds the whole app quickly for this kind of Mac, with the questions of app.swift inside, and shows only mistakes.
(cd .. && LAB=1 QUICK=1 FAST=1 bash build.sh 2>&1 | perl -MPOSIX -ne 'BEGIN{$|=1} print strftime("%H:%M:%S ",localtime).$_' > /tmp/build.log; exit ${PIPESTATUS[0]}); echo "Ergebnis $?"
grep -E "error:|fatal:|BUILD " /tmp/build.log | grep -v "catchException" | sed 's#/var/folders/[^ ]*/iina/##; s#/private##' | cut -d' ' -f2- | sort -u | cut -c1-420 | head -150
# Where the time goes
awk '{split($1,a,":"); t=a[1]*3600+a[2]*60+a[3]; if (NR>1 && t-l>=20) print t-l "s vor: " substr($0,1,150); l=t}' /tmp/build.log; head -1 /tmp/build.log | cut -c1-100; tail -3 /tmp/build.log | cut -c1-200; grep -A14 "Failed to decode" /tmp/build.log | head -20; ls -la ../*.dmg
