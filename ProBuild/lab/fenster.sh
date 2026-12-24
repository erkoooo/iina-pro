# Uses the app like a person. Line 6 of start.txt says which parts of effekte.sh.
(cd .. && TITLE="[engine] [effekte] $(sed -n 6p lab/start.txt)" bash smoke.sh "$OUT/shots")
