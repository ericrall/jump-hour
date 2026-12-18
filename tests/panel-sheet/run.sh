#!/usr/bin/env bash
# Visual gate for the menu panel: renders it through SwiftUI's ImageRenderer at 2x.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${TMPDIR:-/tmp}/hourring-panel-sheet"
SHEETS="$ROOT/build/sheets"
mkdir -p "$OUT" "$SHEETS"
SOURCES=()
while IFS= read -r file; do
  case "$file" in
    */main.swift) continue ;;
  esac
  SOURCES+=("$file")
done < <(find "$ROOT/Sources" -maxdepth 1 -name '*.swift' | sort)
swiftc -Onone \
  "${SOURCES[@]}" \
  "$ROOT/tests/panel-sheet/main.swift" \
  -framework AppKit -framework SwiftUI -framework WidgetKit -framework CoreText \
  -o "$OUT/t"
"$OUT/t" "$SHEETS"
