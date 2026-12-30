#!/bin/bash
# The Mac's side of the whole-app test: answers what App/UITests asks with files "ask-N" (answered in "answer-N").
#   scripts/test-agent.sh <folder> <simulator> <server's folder>
D=$1; SIM=$2; TS=$3
app() { pgrep -f '/Teamsheep.app/Teamsheep$' | tail -1; }
while :; do
  for q in "$D"/ask-*; do
    [ -e "$q" ] || continue
    n=${q##*-}; sleep 0.1; what=$(cat "$q"); rm -f "$q"
    case "$what" in
      memory) out=$(sudo footprint "$(app)" 2>/dev/null | grep -m1 -oE '(phys_)?footprint: +[0-9.]+ [KMG]B' | grep -oE '[0-9.]+ [KMG]B' | awk '{v=$1; if($2=="GB")v*=1024; if($2=="KB")v/=1024; printf "%d MB", v}');;
      leaks*) f="$D/leaks-${what#leaks }.txt"; sudo leaks "$(app)" > "$f" 2>&1
        # The roots by kind. Left out as not ours, as the stacks in the streams test show: what iOS's audio, video encoder (in the
        # simulator) and, on iOS 27, its loading of Objective-C (chains of nameless 32 bytes) lose by themselves
        roots=$(grep -E '^ {6}[0-9]+ \(.*ROOT' "$f" | grep -vE 'ROOT LEAK: 0x[0-9a-f]+ \[32\]$' | sed -E 's/^ *[0-9]+ \([^)]*\) //; s/ ?0x[0-9a-f]+//g; s/ \[[0-9]+\].*//' | sort | uniq -c | sort -rn)
        ours=$(echo "$roots" | grep -vE '<(Parameter)?ListenerBinding|<calloc in map_images_nolock|<MTLSim|<CVMetal|<CVLockingBunchPair' | grep -c ROOT)
        out="$(grep -m1 -E 'leaks for' "$f" | sed 's/^Process [0-9]*: //') ours: $ours; $(echo "$roots" | head -12 | tr -s ' ' | tr '\n' ';')";;
      # How many there are of the app's own things (and WebRTC's): what is over must be gone
      objects*) sudo heap "$(app)" > "$D/heap-${what#objects }.txt" 2>&1
        out=$(grep -E '^ *[0-9]+ +[0-9]+ +[0-9.]+ +(Teamsheep\.|TSProto\.|RTC[A-Z])' "$D/heap-${what#objects }.txt" | grep -v 'Guarded<\|_nativeFactory\|Thread (' | awk '{n=$1; $1=$2=$3=""; sub(/^ +/,""); printf "%s× %s; ", n, $0}' | cut -c1-6000);;
      # The app's own last words about something
      said*) out=$(grep -hE "${what#said }" "$(xcrun simctl get_app_container "$SIM" dev.teamsheep.app data)/Library/Caches/teamsheep-debug.log" 2>/dev/null | tail -4 | tr '\n' ';');;
      "network off") kill -STOP "$(cat "$TS/pid")"; out=off;;
      "network on") kill -CONT "$(cat "$TS/pid")"; out=on;;
      url*) xcrun simctl openurl "$SIM" "${what#url }"; out=opened;;
      *) out="?";;
    esac
    echo "$(date +%T) $what: $out"
    echo "${out:-nothing}" > "$D/.a"; mv "$D/.a" "$D/answer-$n"
  done
  sleep 0.2
done
