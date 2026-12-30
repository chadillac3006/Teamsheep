#!/bin/bash
# Puts the whole-app test's report and pictures (made smaller) on a branch of their own.
#   scripts/publish-report.sh <folder> <branch>      needs GH_TOKEN and GITHUB_REPOSITORY, as in a workflow
O=$(mktemp -d); cd "$1" || exit 1
# What the TeamSpeak server wrote, and the app's own debug log
[ -z "$TS_LOG" ] || strings "$TS_LOG" 2>/dev/null | grep -aE '^[0-9]{4}-[0-9]{2}-[0-9]{2} .*\|' > server.txt
[ -z "$UDID" ] || { A=$(xcrun simctl get_app_container "$UDID" dev.teamsheep.app data 2>/dev/null); for l in debug debug-previous; do cp "$A/Library/Caches/teamsheep-$l.log" "app-$l.txt" 2>/dev/null; done
  A=$(xcrun simctl get_app_container "$UDID" dev.teamsheep.app.uitests.xctrunner data 2>/dev/null); cp "$A/Library/Caches/teamsheep-debug.log" mia-debug.txt 2>/dev/null; }
for f in *.txt result; do [ -e "$f" ] && cp "$f" "$O/"; done
for f in *.png; do [ -e "$f" ] && sips -Z 1100 "$f" --out "$O/$f" > /dev/null; done
cd "$O" && git init -q && git checkout -q -b "$2" && git add . \
  && git -c user.name=ci -c user.email=ci@example.invalid commit -qm "whole app ${GITHUB_SHA}" \
  && git push -q -f "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" "$2"
rm -rf "$O"
