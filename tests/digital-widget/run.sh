#!/usr/bin/env bash
# Verifies split digital widget geometry + rendered pixels and writes visual review contact sheets.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-digital-widget"
mkdir -p "$OUT" "$ROOT/build/sheets"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/Sources/TimeWords.swift" \
  "$ROOT/Sources/ArcTextLayout.swift" \
  "$ROOT/Sources/HeroFont.swift" \
  "$ROOT/Sources/HeroMetrics.swift" \
  "$ROOT/Widget/DialWidgetFace.swift" \
  "$ROOT/Widget/DigitalWidgetLayout.swift" \
  "$ROOT/Widget/DigitalWidgetFace.swift" \
  "$ROOT/tests/digital-widget/main.swift" \
  -framework SwiftUI -framework AppKit \
  -o "$OUT/t"
"$OUT/t" "$ROOT/build/sheets"
