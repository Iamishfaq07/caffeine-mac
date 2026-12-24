#!/bin/bash
# Checks the logic:               bash test.sh
# Also runs the real lid guard:   LID_GUARD=1 bash test.sh   (needs sudo; changes and restores `pmset disablesleep`)
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc Sources/Logic.swift Sources/Plan.swift Sources/Answers.swift Tests/main.swift -o .build/tests
.build/tests

[ "${LID_GUARD:-0}" = 1 ] || exit 0

flag="$(mktemp -d)/it's a flag"
disabled() { pmset -g | awk '$1 == "SleepDisabled" { print $2 }'; }
wait_for() {
  for _ in $(seq 20); do [ "$(disabled)" = "$1" ] && { echo "ok: $2"; return; }; sleep 0.5; done
  echo "FAIL: $2 (SleepDisabled is '$(disabled)', wanted $1)"; exit 1
}
start_guard() {
  sleep 300 & app=$!
  sudo /bin/sh -c "$(.build/tests print-guard "$app" "$flag")" >/dev/null 2>&1 &
  guard=$!
}

start_guard
touch "$flag";                       wait_for 1 "guard turns lid sleep off"
sudo pmset -a disablesleep 0;        wait_for 1 "guard puts it back when something resets it"
rm "$flag";                          wait_for 0 "normal sleep returns when Caffeine turns off"
touch "$flag";                       wait_for 1 "guard can be used again without a new password"
kill -9 "$app";                      wait_for 0 "normal sleep returns when Caffeine crashes"
wait "$guard" || true
start_guard
wait_for 1 "guard starts again"
sudo pkill -TERM -f '[d]isablesleep 1' || true; wait_for 0 "normal sleep returns when the guard is told to stop"
kill "$app" 2>/dev/null || true
