#!/usr/bin/env bash
# Renders the WidgetKit face offscreen (SwiftUI ImageRenderer) for visual review.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-widget-face"
mkdir -p "$OUT" "$ROOT/build/sheets"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/Sources/ArcTextLayout.swift" \
  "$ROOT/Sources/TimeWords.swift" \
  "$ROOT/Widget/DialWidgetFace.swift" \
  "$ROOT/tests/widget-face/main.swift" \
  -framework SwiftUI -framework AppKit \
  -o "$OUT/t"
"$OUT/t" "$ROOT/build/sheets"
