#!/usr/bin/env bash
# Pure time/geometry logic: no AppKit, no window server.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-dial-math"
mkdir -p "$OUT"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/Sources/IconSizing.swift" \
  "$ROOT/Sources/OverlayGeometry.swift" \
  "$ROOT/Sources/DisplayStyle.swift" \
  "$ROOT/Sources/TimeWords.swift" \
  "$ROOT/Sources/ArcTextLayout.swift" \
  "$ROOT/tests/dial-math/main.swift" \
  -o "$OUT/t"
"$OUT/t"
