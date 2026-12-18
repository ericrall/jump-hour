#!/usr/bin/env bash
# Verifies combined Digital Time (HH:MM) widget geometry + rendered pixels (Small Stacked, Small Horizontal, Medium)
# and writes a visual review contact sheet to build/sheets/digital-time-sheet.png.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-digital-time"
mkdir -p "$OUT" "$ROOT/build/sheets"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/Sources/TimeWords.swift" \
  "$ROOT/Sources/ArcTextLayout.swift" \
  "$ROOT/Sources/HeroFont.swift" \
  "$ROOT/Sources/HeroMetrics.swift" \
  "$ROOT/Sources/HeroLayout.swift" \
  "$ROOT/Widget/DialWidgetFace.swift" \
  "$ROOT/Widget/DigitalWidgetLayout.swift" \
  "$ROOT/Widget/DigitalWidgetFace.swift" \
  "$ROOT/Widget/DigitalTimeLayout.swift" \
  "$ROOT/Widget/DigitalTimeFace.swift" \
  "$ROOT/tests/digital-time/main.swift" \
  -framework SwiftUI -framework AppKit \
  -o "$OUT/t"
"$OUT/t" "$ROOT/build/sheets"
