# Builds the whole app quickly for this kind of Mac, only to find mistakes.
(cd .. && QUICK=1 FAST=1 bash build.sh > /tmp/build.log 2>&1); echo "Ergebnis $?"
grep -E "error:|fatal:|BUILD |mlmodel|weight.bin|Manifest" /tmp/build.log | sed 's#/var/folders/[^ ]*/iina/##; s#/private##' | sort -u | cut -c1-420 | head -150; tail -5 /tmp/build.log | cut -c1-300; ls -la ../*.dmg
