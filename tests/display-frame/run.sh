#!/usr/bin/env bash
# Pure display-frame geometry, solid-colour wallpaper resolution, and menu-bar wash calibration.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-display-frame"
mkdir -p "$OUT"
swiftc -Onone \
  "$ROOT/Sources/WindowMarginPlan.swift" \
  "$ROOT/Sources/DisplayFrameGeometry.swift" \
  "$ROOT/Sources/DisplayFrameBackdrop.swift" \
  "$ROOT/Sources/ScreenCornerOverlay.swift" \
  "$ROOT/tests/display-frame/main.swift" \
  -framework AppKit -framework CoreImage -framework ImageIO -framework SwiftUI \
  -o "$OUT/t"
"$OUT/t"
