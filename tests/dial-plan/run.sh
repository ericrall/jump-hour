#!/usr/bin/env bash
# Conformance gate for the dial composition shared by the icon and the widget.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-dial-plan"
mkdir -p "$OUT"
swiftc -Onone \
  "$ROOT/Sources/DialMath.swift" \
  "$ROOT/Sources/DialGeometry.swift" \
  "$ROOT/Sources/DialComposition.swift" \
  "$ROOT/tests/dial-plan/main.swift" \
  -framework AppKit -framework CoreText \
  -o "$OUT/t"
"$OUT/t"
