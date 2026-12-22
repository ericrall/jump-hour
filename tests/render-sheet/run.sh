#!/usr/bin/env bash
# Visual + layout gate: writes PNG contact sheets of the real 22 pt icon and the
# large-window face, and asserts the clearance rules from docs/DESIGN.md.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-render-sheet"
SHEETS="$ROOT/build/sheets"
mkdir -p "$OUT" "$SHEETS"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/Sources/DialRenderer.swift" \
  "$ROOT/Sources/TimeFormat.swift" \
  "$ROOT/Sources/DigitalClock.swift" \
  "$ROOT/Sources/IconFactory.swift" \
  "$ROOT/Sources/IconSizing.swift" \
  "$ROOT/Sources/MinuteDot.swift" \
  "$ROOT/Sources/MinuteMark.swift" \
  "$ROOT/Sources/InkContrast.swift" \
  "$ROOT/Sources/Preferences.swift" \
  "$ROOT/Sources/NotificationCenterControl.swift" \
  "$ROOT/Sources/DisplayStyle.swift" \
  "$ROOT/Sources/ClockIconView.swift" \
  "$ROOT/Sources/MenuBarInk.swift" \
  "$ROOT/Sources/MenuBarIconCompositor.swift" \
  "$ROOT/tests/render-sheet/main.swift" \
  -framework AppKit \
  -o "$OUT/t"
"$OUT/t" "$SHEETS"
