#!/bin/bash
# Runs the terminal's walk (Mac/Pictures/TerminalWalk.swift) in the app that was just built.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/mac/Build/Products/Debug/Cerea.app"
log="${RUNNER_TEMP:-/tmp}/terminal.log"
codesign --force --deep --sign - "$app"
clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/retina-display.m -o "${RUNNER_TEMP:-/tmp}/retina" && { "${RUNNER_TEMP:-/tmp}/retina" >/dev/null 2>&1 & sleep 6; }
sudo killall -9 iconservicesd iconservicesagent 2>/dev/null || true
clang -fobjc-arc -framework AppKit scripts/warm-icons.m -o "${RUNNER_TEMP:-/tmp}/warm-icons" && "${RUNNER_TEMP:-/tmp}/warm-icons" "$app" || true
: > "$log"
# --terminal comes last: before a "-key value" it takes the key, and the value is opened as a file.
open -n -W --stdout "$log" --stderr "$log" "$app" --args \
  --pictures "${RUNNER_TEMP:-/tmp}/terminal" -ApplePersistenceIgnoreState YES --terminal || true
grep -E '^(terminal|pictures):' "$log" || tail -60 "$log"
grep -q '^terminal: 0 problems' "$log"
