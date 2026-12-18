#!/usr/bin/env bash
# The panel's pure logic: hero time strings, the two-month grids and the placement maths.
# No AppKit, no window server.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-panel-core"
mkdir -p "$OUT"
swiftc -Onone \
  "$ROOT/Sources/TimeFormat.swift" \
  "$ROOT/Sources/CalendarGrid.swift" \
  "$ROOT/Sources/PanelPlacement.swift" \
  "$ROOT/Sources/InkContrast.swift" \
  "$ROOT/Sources/NotificationCenterControl.swift" \
  "$ROOT/tests/panel-core/main.swift" \
  -framework AppKit \
  -o "$OUT/t"
"$OUT/t"
