#!/usr/bin/env bash
# Visual gate for the panel's hero clock: renders it at the reference's size.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-hero-sheet"
SHEETS="$ROOT/build/sheets"
mkdir -p "$OUT" "$SHEETS"
swiftc -Onone \
  "$ROOT/Sources/MenuHeroView.swift" \
  "$ROOT/Sources/HeroMetrics.swift" \
  "$ROOT/Sources/HeroLayout.swift" \
  "$ROOT/Sources/HeroFont.swift" \
  "$ROOT/tests/hero-sheet/main.swift" \
  -framework AppKit -framework SwiftUI \
  -o "$OUT/t"
"$OUT/t" "$SHEETS"
