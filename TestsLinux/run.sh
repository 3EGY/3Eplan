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
  ThreeEPlan/Core/Model/AppText.swift \
  ThreeEPlan/Core/Model/Catalog.swift \
  ThreeEPlan/Core/Model/FloorPlanData.swift \
  ThreeEPlan/Core/Model/PlacementEngine.swift \
  ThreeEPlan/Core/Model/PlacementTarget.swift \
  ThreeEPlan/Core/Model/CoolScan.swift \
  ThreeEPlan/Core/Model/SpatialAlign.swift \
  ThreeEPlan/Core/Symbols/TradeLook.swift \
  ThreeEPlan/Core/Symbols/SymbolPen.swift \
  ThreeEPlan/Core/Symbols/PlanSymbolLibrary.swift \
  ThreeEPlan/Core/Symbols/ItemShapes.swift \
  ThreeEPlan/Core/Routing/Wiring.swift \
  ThreeEPlan/Core/Routing/RoutePlanner.swift \
  ThreeEPlan/Core/Routing/RouteDrawing.swift \
  ThreeEPlan/Core/Model/Project.swift \
  ThreeEPlan/Core/Model/Takeoff.swift \
  ThreeEPlan/Core/Model/TradeDesign.swift \
  ThreeEPlan/Core/Model/TradeSettings.swift \
  ThreeEPlan/Core/Export/ExportStamp.swift \
  ThreeEPlan/Core/Export/PlanDrawing.swift \
  ThreeEPlan/Core/Export/DXFExport.swift \
  ThreeEPlan/Core/Export/SurveyLayers.swift \
  ThreeEPlan/Core/Geometry/Geo.swift \
  ThreeEPlan/Core/Geometry/OpeningFill.swift \
  ThreeEPlan/Core/Geometry/RoomEdit.swift \
  ThreeEPlan/Core/Geometry/Stairs.swift \
  ThreeEPlan/Core/Geometry/StairBody.swift \
  ThreeEPlan/Core/Geometry/StairFinder.swift \
  ThreeEPlan/Core/Geometry/PlanGeometry.swift \
  ThreeEPlan/Core/Geometry/WallCleanup.swift \
  ThreeEPlan/Core/Geometry/WhiteboxBuilder.swift \
  ThreeEPlan/Core/Geometry/PlanMerge.swift \
  ThreeEPlan/Core/Geometry/WallEdit.swift \
  ThreeEPlan/Core/Files/ZipArchive.swift \
  ThreeEPlan/Core/Files/ProjectPackage.swift \
  ThreeEPlan/Core/Drawing/CADDrawing.swift \
  ThreeEPlan/Core/Drawing/DXFReader.swift \
  ThreeEPlan/Core/Drawing/DrawingDXF.swift \
  ThreeEPlan/Core/Drawing/LineExtractor.swift \
  ThreeEPlan/Core/Drawing/DrawingEdit.swift \
  ThreeEPlan/Core/Drawing/Drawing3D.swift \
  ThreeEPlan/Core/Drawing/DrawingDetails.swift \
  ThreeEPlan/Core/Export/Model3D.swift \
  ThreeEPlan/Core/Export/ProjectModel3D.swift \
  ThreeEPlan/Core/Export/PlanSVG.swift \
  ThreeEPlan/Core/Export/ProjectViewer.swift \
  ThreeEPlan/Core/Lighting/DayLight.swift \
  ThreeEPlan/Core/Lighting/LampLinks.swift \
  ThreeEPlan/Core/Lighting/LightBaker.swift \
  ThreeEPlan/Core/Lighting/LightMesh.swift \
  ThreeEPlan/Core/Lighting/LightSpec.swift \
  ThreeEPlan/Core/Lighting/LightingCircuits.swift \
  ThreeEPlan/Core/Lighting/Photometry.swift \
  ThreeEPlan/Core/Lighting/RayScene.swift \
  "$tmp/DeviceInfoStub.swift" \
  TestsLinux/main.swift \
  -o "$tmp/test"
"$tmp/test"
