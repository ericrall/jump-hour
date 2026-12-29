#!/usr/bin/env bash
# The window-margin geometry: the visible-frame conversion, the fill band and the 20 pt target.
# No AppKit, no window server.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-window-margin"
mkdir -p "$OUT"
swiftc -Onone \
  "$ROOT/Sources/WindowMarginPlan.swift" \
  "$ROOT/Sources/WindowMarginStateMachine.swift" \
  "$ROOT/Sources/FullscreenDisplayDetector.swift" \
  "$ROOT/tests/window-margin/main.swift" \
  -framework AppKit \
  -o "$OUT/t"
"$OUT/t"
