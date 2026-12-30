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
      leaks*) sudo leaks "$(app)" > "$D/leaks-${what#leaks }.txt" 2>&1; out=$(grep -m1 -E 'leaks for' "$D/leaks-${what#leaks }.txt" | sed 's/^Process [0-9]*: //');;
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
