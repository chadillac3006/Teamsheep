#!/bin/bash
# cold-audio.sh <simulator> <times>: the audio tests, each time in a simulator started afresh. A first start of the phone's
# audio is slow and changes things on the way, which is when faults show that a warm one hides. Run by the deep workflow.
UDID=$1; TIMES=$2; ok=0
cd "$(dirname "$0")/../App" || exit 1
xcodebuild build-for-testing -project Teamsheep.xcodeproj -scheme Teamsheep -destination "id=$UDID" -enableThreadSanitizer YES \
  -derivedDataPath build-test CODE_SIGNING_ALLOWED=NO > build.log 2>&1 || { grep error: build.log | head; exit 1; }
for i in $(seq 1 "$TIMES"); do
  xcrun simctl shutdown "$UDID" 2>/dev/null; xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl privacy "$UDID" grant microphone dev.teamsheep.app
  # What it is doing when it stands still
  ( sleep 45; pgrep -x Teamsheep >/dev/null && sample Teamsheep 1 -file "/tmp/still-$i.txt" >/dev/null 2>&1 ) & W=$!
  xcodebuild test-without-building -project Teamsheep.xcodeproj -scheme Teamsheep -destination "id=$UDID" -enableThreadSanitizer YES -derivedDataPath build-test \
    -only-testing:TeamsheepTests/CallOnAPhoneTests -test-timeouts-enabled YES -default-test-execution-time-allowance 60 \
    -maximum-test-execution-time-allowance 60 CODE_SIGNING_ALLOWED=NO > "cold-$i.log" 2>&1
  kill $W 2>/dev/null
  if grep -q "\*\* TEST EXECUTE SUCCEEDED \*\*" "cold-$i.log"; then ok=$((ok + 1)); echo "COLD $i passed"; else
    echo "COLD $i FAILED"; grep -E "error:|Restarting|exceeded|crash|failed \(" "cold-$i.log" | cut -c1-300 | head -8
  fi
done
echo "COLD $ok of $TIMES passed"
for f in /tmp/still-*.txt; do [ -f "$f" ] && { echo "--- $f"; sed -n '/Call graph/,/Total number/p' "$f" | grep -vE "^ *\+? *[0-9]+ +(start|main|UIApplicationMain)" | cut -c1-210 | head -170; }; done
[ "$ok" = "$TIMES" ] || { sleep 5; python3 ../scripts/crash-reports.py; exit 1; }
