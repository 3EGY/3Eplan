#!/usr/bin/env bash
# Compiles the platform-independent core (no UIKit / ARKit / RoomPlan) with swiftc and runs
# the data-model checks in TestsLinux/main.swift. Runs on Linux CI and on any Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# DeviceInfo lives in Storage/ because it needs UIKit; the core only needs these two values.
cat > "$tmp/DeviceInfoStub.swift" <<'SWIFT'
enum DeviceInfo { static let model = "Test"; static let appVersion = "1" }
SWIFT

swiftc \
  ThreeEPlan/Core/Model/FloorPlanData.swift \
  ThreeEPlan/Core/Model/Project.swift \
  ThreeEPlan/Core/Geometry/Geo.swift \
  ThreeEPlan/Core/Geometry/WallCleanup.swift \
  ThreeEPlan/Core/Geometry/WhiteboxBuilder.swift \
  ThreeEPlan/Trades/Electrical/ElectricalDesign.swift \
  ThreeEPlan/Trades/Electrical/ElectricalGeometry.swift \
  "$tmp/DeviceInfoStub.swift" \
  TestsLinux/main.swift \
  -o "$tmp/test"
"$tmp/test"
