#!/usr/bin/env bash
# Copies the app's platform-independent Swift into the web package and points it at the small Foundation
# (FoundationEssentials), which keeps the .wasm small. Run before `swift build`.
set -euo pipefail
cd "$(dirname "$0")"
app=../../ThreeEPlan
out=Sources/E3Core/Shared
rm -rf "$out"
mkdir -p "$out"

# The shared core. CoolScan is about the phone's scanner only.
find "$app/Core" -name '*.swift' ! -name 'CoolScan.swift' -exec cp {} "$out/" \;

# Exporters that need nothing from the phone
cp "$app/Export/XLSXWriter.swift" "$app/Export/OBJExporter.swift" "$app/Export/USDAExporter.swift" \
   "$app/Export/GLBExporter.swift" "$out/"
# The takeoff workbook, without the file handling above it
{ echo 'import Foundation'; echo; sed -n '/^\/\/\/ Quantity workbook/,$p' "$app/Export/TradeExport.swift"; } > "$out/TakeoffWorkbook.swift"

# Portable sed -i (GNU and BSD)
for f in "$out"/*.swift; do
  sed -e 's/^import Foundation$/import FoundationEssentials\
import WASILibc/' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
done
ls "$out" | wc -l
