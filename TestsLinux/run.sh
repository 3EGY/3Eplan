#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Compile the real Project declaration, with only UIKit-dependent DeviceInfo replaced.
sed '/^import UIKit$/d; /^\/\/\/ 扫描/,$d' RoomScan/Models/Project.swift > "$tmp/Project.swift"
cat >> "$tmp/Project.swift" <<'SWIFT'
enum DeviceInfo { static let model="Test"; static let appVersion="1" }
SWIFT
swiftc RoomScan/Models/FloorPlanData.swift RoomScan/Geometry/Geo.swift RoomScan/Electrical/ElectricalDesign.swift RoomScan/Electrical/ElectricalGeometry.swift "$tmp/Project.swift" TestsLinux/main.swift -o "$tmp/test"
"$tmp/test"
