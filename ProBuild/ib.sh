#!/bin/bash
# The helper that turns windows into data sometimes falls asleep on the build machines. No window needs a minute, so after that it is woken up and tries again.
REAL="${IB_REAL:-$(xcrun -f ibtool)}"
for round in 1 2 3 4 5 6; do
  "$REAL" "$@" & P=$!
  for i in $(seq 1 450); do kill -0 $P 2>/dev/null || break; sleep 0.1; done
  if kill -0 $P 2>/dev/null; then echo "OK ibtool schläft, noch einmal" >&2; kill -9 $P 2>/dev/null; killall -9 ibtoold 2>/dev/null; wait $P 2>/dev/null; sleep $((RANDOM % 3 + 1)); continue; fi
  wait $P && exit 0
  sleep $((RANDOM % 3 + 1))
done
exit 1
