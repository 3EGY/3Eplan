import Foundation

// Platform-independent checks of the data model, placement rules and takeoff. Run by TestsLinux/run.sh.
func close(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }
func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { print("FAIL line \(line): \(message)"); exit(1) }
}

// MARK: - Test plan: one 4 × 3 m room, a door on the south wall and a window on the east wall
func testPlan() -> FloorPlanData {
    func wall(_ id: String, _ a: Vec2, _ b: Vec2) -> FloorPlanData.Wall {
        FloorPlanData.Wall(id: id, roomIds: ["R1"], start: a, end: b, length: 0, height: 2.7, thickness: 0.12,
                           outward: Vec2(0, 0), measuredLength: nil, isCurved: false)
    }
    let room = FloorPlanData.Room(id: "R1", name: "Room", category: "bedroom",
                                  floorPolygon: [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)], height: 2.7, area: 0)
    let walls = [wall("W1", Vec2(0, 0), Vec2(4, 0)), wall("W2", Vec2(4, 0), Vec2(4, 3)),
                 wall("W3", Vec2(4, 3), Vec2(0, 3)), wall("W4", Vec2(0, 3), Vec2(0, 0))]
    let openings = [
        FloorPlanData.Opening(id: "D1", kind: .door, wallId: "W1", centerOffset: 2.0, width: 0.9, height: 2.1, sillHeight: 0,
                              isOpen: nil, style: .swingDoor, hinge: .left),
        FloorPlanData.Opening(id: "WIN1", kind: .window, wallId: "W2", centerOffset: 1.5, width: 1.2, height: 1.2, sillHeight: 0.9,
                              isOpen: nil, style: .slidingWindow),
    ]
    var meta = FloorPlanData.Meta.make(projectName: "Test")
    meta.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    var plan = FloorPlanData(schemaVersion: 1, meta: meta, rooms: [room], walls: walls,
                             openings: openings, fixtures: [], annotations: [])
    plan.recomputeDerived()
    return plan
}

let plan = testPlan()
let w1 = plan.wall("W1")!
check(close(w1.outward.y, -1), "outward of the south wall points out of the room")
check(PlacementEngine.rightSign(w1) == -1, "facing the south wall from inside, right is -x")

// MARK: - Catalog
check(Set(Catalog.items.map(\.id)).count == Catalog.items.count, "catalog ids are unique")
check(Trade.allCases.allSatisfy { !Catalog.groups(for: $0).isEmpty || $0 == .finishes }, "every placing trade has groups")
check(Catalog.groups.allSatisfy { !Catalog.items(in: $0.id).isEmpty }, "every group has items")
check(Catalog.items.allSatisfy { Catalog.group($0.group)?.trade == $0.trade }, "item trade matches its group")
check(Catalog.item("pl.wc").trade == .plumbing && Catalog.item("fu.sofa").trade == .furniture, "trade from id prefix")
check(Catalog.typeId(forScanned: "sink", inBathroom: true) == "pl.basin", "bathroom sink is a washbasin")
print("PASS catalog")

// MARK: - Settings and default heights
let settings = TradeSettings()
check(close(settings.defaultHeight(Catalog.item("el.sw1"), wallHeight: 2.7), 1.2), "switch 120 cm")
check(close(settings.defaultHeight(Catalog.item("el.so1"), wallHeight: 2.7), 0.5), "socket 50 cm")
check(close(settings.defaultHeight(Catalog.item("el.acsplit"), wallHeight: 2.7), 2.4), "split AC 30 cm below ceiling")
var custom = settings
custom.heightOverrides["el.so1"] = 0.3
check(close(custom.defaultHeight(Catalog.item("el.so1"), wallHeight: 2.7), 0.3), "per-type override")
let partial = try JSONDecoder().decode(TradeSettings.self, from: Data(#"{"electrical":{"switchHeight":1.1}}"#.utf8))
check(close(partial.electrical.switchHeight, 1.1) && close(partial.electrical.socketHeight, 0.5), "partial settings keep defaults")
print("PASS settings")

// MARK: - Placement rules
var design = TradeDesign()
var always = settings
always.electrical.doorRule = .always
// Hinge on the left → handle on the right → switch on the right of the door = lower offset on this wall
var (draft, question) = PlacementEngine.begin(typeId: "el.sw1", status: .proposed, wall: w1, tapOffset: 2.6, tapHeight: nil,
                                              design: design, plan: plan, settings: always)
check(question == nil, "door rule applied without asking")
check(close(draft.offset, 1.35) && close(draft.height, 1.2), "switch 20 cm from the door on the handle side: \(draft.offset)")
let sw = try PlacementEngine.finalize(draft, design: design, plan: plan, settings: always).get()
PlacementEngine.commit(sw, into: &design, partner: nil)
check(sw.code == "E-001" && design.newCode(for: .electrical) == "E-002", "element codes")

// Ask mode returns a question with the snapped position
(draft, question) = PlacementEngine.begin(typeId: "el.sw2", status: .proposed, wall: w1, tapOffset: 2.6, tapHeight: nil,
                                          design: design, plan: plan, settings: settings)
if case .nearDoor(let id, _, let snapped)? = question { check(id == "D1" && close(snapped, 1.35), "door question") } else { check(false, "expected door question") }

// Existing elements keep the tapped height and position
(draft, question) = PlacementEngine.begin(typeId: "el.sw1", status: .existing, wall: w1, tapOffset: 2.6, tapHeight: 1.05,
                                          design: design, plan: plan, settings: always)
check(question == nil && close(draft.offset, 2.6) && close(draft.height, 1.05), "existing stays as recorded")

// Socket at the switch: shift right / left / below
var right = settings
right.electrical.socketNearSwitch = .shiftRight
(draft, question) = PlacementEngine.begin(typeId: "el.so1", status: .proposed, wall: w1, tapOffset: 1.40, tapHeight: nil,
                                          design: design, plan: plan, settings: right)
check(question == nil && close(draft.offset, 1.20) && close(draft.height, 1.2) && draft.groupWith == sw.id, "shift right: \(draft.offset)")
var below = settings
below.electrical.socketNearSwitch = .below
(draft, _) = PlacementEngine.begin(typeId: "el.so1", status: .proposed, wall: w1, tapOffset: 1.40, tapHeight: nil,
                                   design: design, plan: plan, settings: below)
check(close(draft.offset, 1.35) && close(draft.height, 0.5), "below the switch at 50 cm")
(draft, question) = PlacementEngine.begin(typeId: "el.so1", status: .proposed, wall: w1, tapOffset: 1.40, tapHeight: nil,
                                          design: design, plan: plan, settings: settings)
if case .socketNearSwitch(let id, _)? = question { check(id == sw.id, "socket question") } else { check(false, "expected socket question") }
let left = PlacementEngine.answerSocket(draft, action: .shiftLeft, switchItem: sw, wall: w1, settings: settings)
check(close(left.offset, 1.50), "shift left: \(left.offset)")
let socket = try PlacementEngine.finalize(left, design: design, plan: plan, settings: settings).get()
PlacementEngine.commit(socket, into: &design, partner: left.groupWith)
check(socket.groupId != nil && design.item(sw.id)?.groupId == socket.groupId, "switch and socket share one plate")

// Positions inside openings are refused for proposed elements
(draft, _) = PlacementEngine.begin(typeId: "el.so1", status: .proposed, wall: w1, tapOffset: 2.0, tapHeight: nil,
                                   design: design, plan: plan, settings: settings)
if case .failure(.insideOpening) = PlacementEngine.finalize(draft, design: design, plan: plan, settings: settings) {} else { check(false, "inside door refused") }
check(PlacementEngine.lightGrid(room: plan.rooms[0], rows: 2, columns: 3, angle: 0).count == 6, "light grid 2 × 3")
print("PASS placement rules")

// MARK: - Copying elements
var copyDesign = design
let w3 = plan.wall("W3")!
check(PlacementEngine.rightSign(w3) == -1, "facing the north wall from inside, right is +x")
let plateCopies = try PlacementEngine.copy(sw.id, to: .wall("W3", at: 2.0), design: &copyDesign, plan: plan, settings: settings).get()
check(plateCopies.count == 2, "the whole plate is copied: \(plateCopies.count)")
let swCopy = plateCopies[0], soCopy = plateCopies[1]
check(close(swCopy.position.x, 2.0) && close(swCopy.position.y, 3.0) && close(swCopy.position.z, sw.position.z), "switch copy on W3: \(swCopy.position)")
check(close(soCopy.position.x, 1.85) && close(soCopy.position.z, socket.position.z), "socket stays on the left of the switch: \(soCopy.position)")
check(swCopy.groupId != nil && swCopy.groupId == soCopy.groupId && swCopy.groupId != socket.groupId, "copies share a new plate")
check(swCopy.wallId == "W3" && swCopy.roomId == "R1" && swCopy.source == "copy" && swCopy.id != sw.id, "copy is a new element on W3")
check(copyDesign.items.count == design.items.count + 2, "two new elements")
check(Set(copyDesign.items.map(\.code)).count == copyDesign.items.count, "every copy has a new code")
check(design.item(sw.id)?.groupId == socket.groupId && copyDesign.item(sw.id) == design.item(sw.id), "the original plate is untouched")

let beforeRefused = copyDesign
if case .failure(.insideOpening) = PlacementEngine.copy(sw.id, to: .wall("W1", at: 2.0), design: &copyDesign, plan: plan, settings: settings) {} else { check(false, "copy into the door refused") }
check(copyDesign == beforeRefused, "a refused copy changes nothing")
if case .failure(.wallMissing) = PlacementEngine.copy(sw.id, to: .point(Vec2(1, 1)), design: &copyDesign, plan: plan, settings: settings) {} else { check(false, "wall element needs a wall") }

let beside = try PlacementEngine.duplicate(swCopy.id, design: &copyDesign, plan: plan, settings: settings).get()
check(beside.count == 2 && beside.allSatisfy { $0.wallId == "W3" }, "duplicate keeps the plate on the same wall")
check(close(beside[0].position.x, 2.33) && close(beside[1].position.x, 2.18), "duplicate goes to the right with a 10 cm gap: \(beside.map(\.position.x))")

var sofa = PlacementEngine.makeFreeItem(typeId: "fu.sofa", status: .existing, at: Vec2(1, 1), design: copyDesign, plan: plan)
sofa.rotation = 30
copyDesign.put(sofa)
let sofaCopy = try PlacementEngine.copy(sofa.id, to: .point(Vec2(3, 2)), design: &copyDesign, plan: plan, settings: settings).get()
check(sofaCopy.count == 1 && close(sofaCopy[0].position.x, 3) && close(sofaCopy[0].position.y, 2), "floor copy at the tapped point")
check(close(sofaCopy[0].rotation, 30) && sofaCopy[0].roomId == "R1" && sofaCopy[0].code != sofa.code, "floor copy keeps its rotation")
let lamp = PlacementEngine.makeFreeItem(typeId: "el.lceil", status: .proposed, at: Vec2(1, 1), design: copyDesign, plan: plan)
copyDesign.put(lamp)
let lampCopy = try PlacementEngine.copy(lamp.id, to: .point(Vec2(3, 1)), design: &copyDesign, plan: plan, settings: settings).get()
check(close(lampCopy[0].position.z, 2.7), "ceiling copy at the ceiling")
print("PASS copying")

// MARK: - Routes
var d = TradeDesign()
let a = PlanItem(code: d.newCode(for: .electrical), typeId: "el.db", position: Vec3(0, 0, 1)); d.put(a)
var b = PlanItem(code: d.newCode(for: .electrical), typeId: "el.so1", position: Vec3(3, 4, 0.5)); d.put(b)
let r = TradeRoute(code: d.newRouteCode(for: .power), layer: .power, startId: a.id, endId: b.id, waypoints: [Vec2(3, 0)],
                   elevation: 2.5, diameterMM: 20, quantity: 2)
d.put(r)
check(r.length(in: d) == 10.5 && r.bendCount(in: d) == 3 && d.totalPipeMeters == 21 && d.warning(r), "route length, bends, total")
check(d.canConnect(a, b, layer: .power) && !d.canConnect(a, b, layer: .data) && !d.canConnect(a, a, layer: .power), "layer compatibility")
let tank = PlanItem(code: d.newCode(for: .plumbing), typeId: "pl.tank", position: Vec3(0, 0, 0))
let basin = PlanItem(code: "P-002", typeId: "pl.cold", position: Vec3(1, 0, 0.6))
check(d.canConnect(tank, basin, layer: .coldWater) && !d.canConnect(tank, basin, layer: .power), "plumbing source")
check(TradeDesign.millimeters("٤١٨٠") == 4180 && TradeDesign.millimeters("-12") == nil, "Arabic digits")
b.position.z = 1.5; b.notes = "=1+1"; d.put(b)
check(d.itemCSV(plan: plan).contains("'=1+1") && r.length(in: d) == 9.5, "CSV safety and edit")
d.removeItem(b.id)
check(d.routes.isEmpty, "routes removed with their element")
print("PASS routes")

// MARK: - Persistence and 0.4 files
let date = Date(timeIntervalSince1970: 0)
var project = Project(id: UUID(), name: "Test", createdAt: date, updatedAt: date, plan: plan, design: design)
let roundTrip = try JSONCoding.decoder.decode(Project.self, from: JSONCoding.encoder.encode(project))
check(roundTrip == project, "project round trip")
var legacy = try JSONSerialization.jsonObject(with: JSONCoding.encoder.encode(project)) as! [String: Any]
legacy.removeValue(forKey: "design")
let legacyID = UUID()
legacy["electrical"] = ["points": [["id": legacyID.uuidString, "code": "E-001", "kind": "doubleSwitch", "layer": "lighting",
                                    "position": ["x": 1, "y": 0, "z": 1.2], "wallId": "W1", "roomId": "R1", "notes": ""]],
                        "routes": [], "nextPoint": 2, "nextRoute": 1, "maxRunMeters": 20, "maxBends": 2]
let migrated = try JSONCoding.decoder.decode(Project.self, from: JSONSerialization.data(withJSONObject: legacy))
check(migrated.design.items.count == 1 && migrated.design.items[0].typeId == "el.sw2" && migrated.design.items[0].id == legacyID,
      "0.4 electrical points become catalog elements")
check(migrated.design.items[0].status == .proposed && migrated.design.newCode(for: .electrical) == "E-002", "0.4 counter kept")
project.design = TradeDesign()
let empty = try JSONCoding.decoder.decode(Project.self, from: JSONCoding.encoder.encode(project))
check(empty.design.isEmpty && empty.spatial == nil, "empty design")
print("PASS persistence")

// MARK: - Takeoff
let surfaces = Takeoff.surfaces(plan)[0]
check(close(surfaces.wallGross, 37.8) && close(surfaces.openingArea, 3.33) && close(surfaces.wallNet, 34.47), "wall areas")
check(close(surfaces.floorArea, 12) && close(surfaces.perimeter, 14) && close(surfaces.doorWidth, 0.9), "floor and perimeter")
var finished = TradeDesign()
finished.put(RoomFinish(roomId: "R1", walls: "fin.plastic", ceiling: "fin.ceilpaint", floor: "fin.floortile"))
let paint = Takeoff.sections(for: .finishes, plan: plan, design: finished, settings: settings).first { $0.id == "finishes" }!
check(close(paint.rows.first { $0.id == "fin.plastic" }!.quantity, 34.47 * 1.1), "paint area with waste")
check(close(Takeoff.tiledWallArea(plan: plan, roomId: "R1", height: 1.5, deduct: true), 14 * 1.5 - 0.9 * 1.5 - 1.2 * 0.6), "tiles to 150 cm")
let elec = Takeoff.sections(for: .electrical, plan: plan, design: design, settings: settings)
check(elec.flatMap(\.rows).first { $0.id == "el.sw1" }?.proposed == 1, "electrical counts")
let carpentry = Takeoff.sections(for: .carpentry, plan: plan, design: design, settings: settings)
check(close(carpentry.first { $0.id == "skirting" }!.rows[0].quantity, 13.1), "skirting minus door")
check(carpentry.first { $0.id == "doors" }?.rows.first?.quantity == 1, "door count")
print("PASS takeoff")

// MARK: - Plan geometry (unchanged from 0.2)
let snapped = PlanGeometry.grid(Vec2(-0.126, 1.226), step: 0.05)
check(close(snapped.x, -0.15) && close(snapped.y, 1.25), "grid")
let slanted = FloorPlanData.Wall(id: "wall", roomIds: [], start: Vec2(0, 0), end: Vec2(3, 4), length: 5, height: 3, thickness: 0.2,
                                 outward: Vec2(-0.8, 0.6), measuredLength: nil, isCurved: false)
let projected = PlanGeometry.project(Vec2(1.4, 2.0), onto: slanted, step: 0.5)
check(close(projected.x, 1.5) && close(projected.y, 2), "project onto rotated wall")
check(PlanGeometry.nearestWall(Vec2(5, 0), in: [slanted], tolerance: 0.1) == nil, "nearest wall tolerance")
let full = PlanGeometry.path([Vec2(0, 0), Vec2(3, 4), Vec2(-1, 2)], orthogonal: true)
check(zip(full, full.dropFirst()).allSatisfy { u, v in close(u.x, v.x) || close(u.y, v.y) }, "orthogonal path")
print("PASS geometry")
// MARK: - Exports: stamp, file names, every layer in the drawing and the DXF
let stamp = ExportStamp(projectName: "فيلا/الدور: 1", projectCreatedAt: Date(timeIntervalSince1970: 1_700_000_000),
                        exportedAt: Date(timeIntervalSince1970: 1_765_000_000), appVersion: "0.6.0")
check(stamp.fileBase == "فيلا-الدور- 1" && stamp.fileName("pdf") == "فيلا-الدور- 1.pdf", "file name keeps the project name: \(stamp.fileBase)")
check(ExportStamp.fileBase("  Villa A  ") == "Villa A" && ExportStamp.fileBase("..") == "3Eplan" && ExportStamp.fileBase("a\nb") == "a-b",
      "file name edge cases")
check(stamp.fileName("csv", suffix: "Elements") == "فيلا-الدور- 1 - Elements.csv", "suffixed file name")
check(stamp.line.contains("3Eplan") && stamp.line.contains(stamp.exportedText) && stamp.exportedText.count == 16, "stamp line")

var allTrades = design
let db = PlanItem(code: allTrades.newCode(for: .electrical), typeId: "el.db", position: Vec3(0.3, 0, 1.6), wallId: "W1", roomId: "R1")
allTrades.put(db)
allTrades.put(PlanItem(code: allTrades.newCode(for: .electrical), typeId: "el.lceil", position: Vec3(2, 1.5, 2.7), roomId: "R1"))
allTrades.put(PlanItem(code: allTrades.newCode(for: .furniture), typeId: "fu.sofa", status: .existing, position: Vec3(2, 2, 0), roomId: "R1", rotation: 30))
allTrades.put(PlanItem(code: allTrades.newCode(for: .plumbing), typeId: "pl.wc", position: Vec3(3.5, 2.5, 0), roomId: "R1"))
allTrades.put(TradeRoute(code: allTrades.newRouteCode(for: .power), layer: .power, startId: db.id, endId: sw.id, waypoints: [],
                    elevation: 2.5, diameterMM: 20, quantity: 1))
allTrades.put(RoomFinish(roomId: "R1", walls: "fin.plastic", ceiling: "fin.ceilpaint", floor: "fin.floortile"))

let drawing = PlanDrawing.build(plan: plan, design: allTrades, stamp: stamp)
let layerIds = drawing.layers.map(\.id)
check(Set(layerIds).count == layerIds.count && layerIds.count == PlanLayers.all.count, "layer names are unique")
check(drawing.layers.allSatisfy { $0.id.unicodeScalars.allSatisfy(\.isASCII) }, "CAD layer names are ASCII")
for t in Trade.allCases where t.placesItems {
    for st in ItemStatus.allCases { check(layerIds.contains(PlanLayers.itemLayerId(trade: t, network: .none, status: st)), "general layer for \(t)") }
}
check(SystemLayer.allCases.filter(\.isRoutable).allSatisfy { layerIds.contains(PlanLayers.routeLayerId($0)) }, "a route layer per network")
check(Catalog.items.allSatisfy { c in ItemStatus.allCases.allSatisfy { st in
    layerIds.contains(PlanLayers.itemLayerId(PlanItem(code: "", typeId: c.id, status: st, position: Vec3(0, 0, 0)))) } },
      "every catalog element has a declared layer")
check(drawing.shapes.keys.allSatisfy { layerIds.contains($0) }, "no shape on an undeclared layer")
for id in [PlanLayers.floor, PlanLayers.wall, PlanLayers.door, PlanLayers.window, PlanLayers.dimension, PlanLayers.roomText,
           PlanLayers.finish, PlanLayers.routeLayerId(.power), "I-FURNITURE-EXIST", "P-DRAIN-NEW"] {
    check(!drawing.shapes(in: id).isEmpty, "drawing has content on \(id)")
}
check(drawing.shapes(in: PlanLayers.wall).count == 6, "walls broken at the door and the window: \(drawing.shapes(in: PlanLayers.wall).count)")
check(drawing.tradesWithContent == [.electrical, .plumbing, .finishes, .furniture], "trades with content \(drawing.tradesWithContent)")

let dxf = DXFExport.text(drawing)
try DXFExport.validate(dxf)
for id in layerIds + [PlanLayers.sheet] { check(dxf.contains("\n2\n\(id)\n"), "DXF declares \(id)") }
check(dxf.components(separatedBy: "\n0\nLAYER\n").count - 1 == layerIds.count + 2, "DXF layer table size")
check(dxf.contains("AC1021") && dxf.contains("3Eplan") && dxf.contains(stamp.exportedText) && dxf.contains("فيلا/الدور: 1"), "DXF stamp")
check(dxf.contains("\n8\nE-POWER-ROUTE\n") && dxf.contains("\n8\nA-WALL\n"), "DXF entities on their layers")
var broken = dxf
broken.removeLast(4)
check((try? DXFExport.validate(broken)) == nil, "validator rejects a cut file")

let csv = allTrades.itemCSV(plan: plan, stamp: stamp)
check(csv.hasPrefix("\u{FEFF}\"3Eplan\"") && csv.contains(stamp.exportedText), "CSV stamp row")
let stampedScene = try stamp.json(plan)
check(try JSONCoding.decoder.decode(FloorPlanData.self, from: stampedScene) == plan, "stamped scene.json still decodes")
let sceneObject = try JSONSerialization.jsonObject(with: stampedScene) as? [String: Any]
check((sceneObject?["_exportInfo"] as? [String: Any])?["app"] as? String == "3Eplan", "scene.json export info")
let emptyObject = try JSONSerialization.jsonObject(with: stamp.json([String: Int]())) as? [String: Any]
check(emptyObject?.count == 1, "stamp on an empty object")
print("PASS exports")
// MARK: - Adding rooms scanned later
var mergeBase = testPlan()
mergeBase.openings.append(FloorPlanData.Opening(id: "D2", kind: .door, wallId: "W2", centerOffset: 2.5, width: 0.8, height: 2.1,
                                                sillHeight: 0, isOpen: nil, style: .swingDoor, hinge: .left))

func addedWall(_ id: String, _ a: Vec2, _ b: Vec2) -> FloorPlanData.Wall {
    FloorPlanData.Wall(id: id, roomIds: ["R1"], start: a, end: b, length: 0, height: 2.6, thickness: 0.12,
                       outward: Vec2(0, 0), measuredLength: nil, isCurved: false)
}

/// A 3 × 3 m room east of the test room, behind its east wall (12 cm thick), in plan coordinates
func eastRoom() -> (FloorPlanData, TradeDesign) {
    let x0 = 4.12, x1 = 7.12
    let room = FloorPlanData.Room(id: "R1", name: "Bedroom 2", category: "bedroom",
                                  floorPolygon: [Vec2(x0, 0), Vec2(x1, 0), Vec2(x1, 3), Vec2(x0, 3)], height: 2.6, area: 0)
    let walls = [addedWall("W01", Vec2(x0, 0), Vec2(x1, 0)), addedWall("W02", Vec2(x1, 0), Vec2(x1, 3)),
                 addedWall("W03", Vec2(x1, 3), Vec2(x0, 3)), addedWall("W04", Vec2(x0, 3), Vec2(x0, 0))]
    let openings = [
        FloorPlanData.Opening(id: "D1", kind: .door, wallId: "W04", centerOffset: 0.5, width: 0.8, height: 2.1, sillHeight: 0, isOpen: nil),
        FloorPlanData.Opening(id: "WIN1", kind: .window, wallId: "W02", centerOffset: 1.5, width: 1.0, height: 1.2, sillHeight: 0.9, isOpen: nil),
    ]
    var plan = FloorPlanData(schemaVersion: 1, meta: .make(projectName: "Added"), rooms: [room], walls: walls,
                             openings: openings, fixtures: [], annotations: [])
    plan.recomputeDerived()
    var d = TradeDesign()
    d.put(PlanItem(code: d.newCode(for: .furniture), typeId: "fu.sofa", status: .existing, position: Vec3(5.6, 1.5, 0),
                   roomId: "R1", rotation: 30, source: "scan"))
    let p = PlacementEngine.point(on: plan.wall("W04")!, offset: 2.0)
    d.put(PlanItem(code: d.newCode(for: .electrical), typeId: "el.so1", status: .existing, position: Vec3(p.x, p.y, 0.3),
                   wallId: "W04", roomId: "R1", source: "camera"))
    return (plan, d)
}

let (eastPlan, eastDesign) = eastRoom()
// The later scan has its own frame: turned and moved
let scanFrame = PlanTransform(angle: 0.7, offset: Vec2(-3, 5))
let back = scanFrame.apply(scanFrame.inverse.apply(Vec2(1.5, -2)))
check(close(back.x, 1.5) && close(back.y, -2), "transform inverse")
let (localPlan, localDesign) = PlanMerge.transformed(eastPlan, eastDesign, by: scanFrame.inverse)
check(!close(localPlan.wall("W04")!.start.x, 4.12, 1e-3), "the new scan has its own frame")

// Placing by the shared door brings it back exactly
let placed = PlanMerge.alignByDoors(base: mergeBase, baseDoorId: "D2", addition: localPlan, additionDoorId: "D1")!
check(close(placed.angle, 0.7, 1e-9) && close(placed.offset.x, -3, 1e-9) && close(placed.offset.y, 5, 1e-9), "door alignment: \(placed)")
let (alignedPlan, alignedDesign) = PlanMerge.transformed(localPlan, localDesign, by: placed)
let a4 = alignedPlan.wall("W04")!
check(close(a4.start.x, 4.12, 1e-6) && close(a4.start.y, 3, 1e-6) && close(a4.end.x, 4.12, 1e-6) && close(a4.end.y, 0, 1e-6),
      "aligned by the shared door: \(a4.start) \(a4.end)")
let alignedSofa = alignedDesign.items.first { $0.typeId == "fu.sofa" }!
check(close(alignedSofa.position.x, 5.6, 1e-6) && close(alignedSofa.position.y, 1.5, 1e-6), "elements move with the rooms")
check(abs(PlanMerge.normalizedDegrees(alignedSofa.rotation - 30 + 180) - 180) < 1e-6, "rotation restored: \(alignedSofa.rotation)")
check(!PlanMerge.overlaps(base: mergeBase, addition: alignedPlan), "placed rooms do not overlap")
let onTop = PlanMerge.transformed(eastPlan, eastDesign, by: PlanTransform(angle: 0, offset: Vec2(-4.12, 0))).plan
check(PlanMerge.overlaps(base: mergeBase, addition: onTop), "a room on top of another is detected")
let besideMove = PlanMerge.besidePlacement(base: mergeBase, addition: localPlan)
let besidePlan = PlanMerge.transformed(localPlan, localDesign, by: besideMove).plan
check(besidePlan.bounds.min.x > mergeBase.bounds.max.x + 0.99 && !PlanMerge.overlaps(base: mergeBase, addition: besidePlan),
      "unplaced rooms start beside the plan")

// Merging: the wall behind the door is one wall of both rooms, the door is kept once
let merged = PlanMerge.merge(base: mergeBase, baseDesign: design, addition: alignedPlan, additionDesign: alignedDesign)
let mp = merged.plan
check(mp.rooms.count == 2 && mp.rooms[1].id == "R2" && mp.rooms[1].name == "Bedroom 2", "new room R2")
check(merged.report.rooms == 1 && merged.report.sharedWalls == 1 && merged.report.walls == 3, "one wall shared, three new: \(merged.report)")
check(mp.walls.count == 7 && Set(mp.walls.map(\.id)).count == 7, "wall ids unique: \(mp.walls.map(\.id))")
check(mp.wall("W2")!.roomIds == ["R1", "R2"], "the shared wall belongs to both rooms")
check(merged.report.sharedOpenings == 1 && mp.openings.filter { $0.wallId == "W2" && $0.kind == .door }.count == 1,
      "the door seen from both rooms is kept once")
let newWindow = mp.openings.first { $0.kind == .window && $0.id != "WIN1" }
check(newWindow?.id == "WIN2" && mp.wall(newWindow!.wallId)!.roomIds == ["R2"], "new window renumbered on a new wall")
check(Set(mp.openings.map(\.id)).count == mp.openings.count, "opening ids unique")
check(mp.walls.filter { $0.roomIds.contains("R1") }.count == 4 && mp.wall("W1") == mergeBase.wall("W1"), "the old room is unchanged")
let movedPoint = merged.design.items.first { $0.typeId == "el.so1" && $0.source == "camera" }!
check(movedPoint.wallId == "W2" && close(movedPoint.position.x, 4.0, 1e-6) && close(movedPoint.position.y, 1.0, 1e-6)
      && movedPoint.roomId == "R2", "element on the shared wall moves onto it: \(movedPoint.position)")
check(merged.design.items.count == design.items.count + 2 && Set(merged.design.items.map(\.code)).count == merged.design.items.count,
      "new elements get new codes")
check(merged.design.items.first { $0.trade == .furniture }?.roomId == "R2", "furniture in the new room")

// A new wall longer than the old one: the shared part joins it, the rest stays as pieces
func northRoom() -> FloorPlanData {
    let y0 = 3.12
    let room = FloorPlanData.Room(id: "R1", name: "Hall", category: "livingRoom",
                                  floorPolygon: [Vec2(-1, y0), Vec2(5, y0), Vec2(5, 6), Vec2(-1, 6)], height: 2.6, area: 0)
    let walls = [addedWall("W01", Vec2(-1, y0), Vec2(5, y0)), addedWall("W02", Vec2(5, y0), Vec2(5, 6)),
                 addedWall("W03", Vec2(5, 6), Vec2(-1, 6)), addedWall("W04", Vec2(-1, 6), Vec2(-1, y0))]
    let openings = [
        FloorPlanData.Opening(id: "D1", kind: .door, wallId: "W01", centerOffset: 4.5, width: 0.8, height: 2.1, sillHeight: 0, isOpen: nil),
        FloorPlanData.Opening(id: "D2", kind: .door, wallId: "W01", centerOffset: 0.5, width: 0.6, height: 2.1, sillHeight: 0, isOpen: nil),
    ]
    var plan = FloorPlanData(schemaVersion: 1, meta: .make(projectName: "Added"), rooms: [room], walls: walls,
                             openings: openings, fixtures: [], annotations: [])
    plan.recomputeDerived()
    return plan
}
let north = PlanMerge.merge(base: mergeBase, baseDesign: TradeDesign(), addition: northRoom(), additionDesign: TradeDesign())
let np = north.plan
check(north.report.sharedWalls == 1 && north.report.walls == 5 && np.walls.count == 9, "partly shared wall split: \(north.report)")
check(np.wall("W3")!.roomIds == ["R1", "R2"], "shared part joins the old wall")
let d3 = np.opening("D3")
check(d3?.wallId == "W3" && close(d3!.centerOffset, 0.5, 1e-6), "door on the shared part joins the old wall: \(String(describing: d3))")
let d4 = np.opening("D4")
check(d4 != nil && np.wall(d4!.wallId)!.roomIds == ["R2"] && close(d4!.centerOffset, 0.5, 1e-6), "door on the rest stays on its piece")
let southPieces = np.walls.filter { $0.roomIds == ["R2"] && close($0.start.y, 3.12, 1e-6) && close($0.end.y, 3.12, 1e-6) }
check(southPieces.count == 2 && southPieces.allSatisfy { close($0.length, 1.0, 1e-6) }, "two 1 m pieces beside the shared part")
print("PASS adding rooms")

// MARK: - Saving scan progress
let poseNumbers: [Float] = (0..<16).map { Float($0) }
let draftInfo = ScanDraftInfo(
    id: UUID(), projectName: "Villa", createdAt: date, updatedAt: date.addingTimeInterval(60), roomNames: ["Living", "Kitchen"],
    photos: [DraftPhoto(relativePath: "photos/AUTO_1.jpg", camera: poseNumbers, target: [1, 2, 3], verticalFov: 60,
                        isAuto: true, createdAt: date),
             DraftPhoto(relativePath: "photos/SCAN_2.jpg", camera: [Float](repeating: 0, count: 16), target: nil,
                        verticalFov: 55.5, isAuto: false, createdAt: date)])
let draftBack = try JSONCoding.decoder.decode(ScanDraftInfo.self, from: JSONCoding.encoder.encode(draftInfo))
check(draftBack == draftInfo, "unfinished scan round trip")
check(draftBack.photos[0].camera == poseNumbers && draftBack.photos[1].target == nil, "photo poses kept")
check(ScanResume.splitIndex(frameStart: nil, roomCount: 3) == nil, "saved rooms found again: all rooms built together")
check(ScanResume.splitIndex(frameStart: 2, roomCount: 3) == 2, "saved rooms not found: the new rooms start at 2")
check(ScanResume.splitIndex(frameStart: 3, roomCount: 3) == nil, "no new room yet: only the saved rooms")
check(ScanResume.splitIndex(frameStart: 0, roomCount: 3) == nil, "nothing saved before")
print("PASS saving scan progress")

// MARK: - Editing walls (4 × 3 m room: W1 south, W2 east with WIN1, W3 north, W4 west; D1 on W1)
let wallPlan = testPlan()
var wallDesign = TradeDesign()
let eastSocket = PlanItem(code: wallDesign.newCode(for: .electrical), typeId: "el.so1", status: .proposed,
                          position: Vec3(4, 1, 0.3), wallId: "W2", roomId: "R1")
wallDesign.put(eastSocket)
func wallsEdited(_ r: Result<WallEdit.Edited, WallEditError>) -> WallEdit.Edited {
    switch r {
    case .success(let e): return e
    case .failure(let error): check(false, "wall edit failed: \(error)"); fatalError()
    }
}
func refused(_ r: Result<WallEdit.Edited, WallEditError>) -> Bool {
    if case .failure(.tooShort) = r { return true }
    return false
}
// Moving the east wall 50 cm out: the south and north walls stretch, the room grows, the socket and window go along
let movedEast = wallsEdited(WallEdit.move("W2", by: 0.5, plan: wallPlan, design: wallDesign))
let movedPlan = movedEast.plan
check(close(movedPlan.wall("W2")!.start.x, 4.5) && close(movedPlan.wall("W2")!.end.x, 4.5) && close(movedPlan.wall("W2")!.length, 3), "east wall moved out")
check(close(movedPlan.wall("W1")!.length, 4.5) && close(movedPlan.wall("W3")!.length, 4.5) && close(movedPlan.wall("W4")!.length, 3), "joined walls stretch")
check(close(movedPlan.rooms[0].area, 13.5), "room grows: \(movedPlan.rooms[0].area)")
check(close(movedPlan.opening("WIN1")!.centerOffset, 1.5) && close(movedPlan.opening("D1")!.centerOffset, 2.0), "doors and windows keep their place")
let movedSocket = movedEast.design.item(eastSocket.id)!
check(close(movedSocket.position.x, 4.5) && close(movedSocket.position.y, 1), "element on the wall moves with it")
check(refused(WallEdit.move("W2", by: -4.0, plan: wallPlan, design: wallDesign)), "too far is refused")
// Length: the wall at the moving end follows, so the room stays closed
let longer = wallsEdited(WallEdit.setLength("W1", to: 5, moving: .end, plan: wallPlan, design: wallDesign)).plan
check(close(longer.wall("W1")!.length, 5) && close(longer.wall("W3")!.length, 5) && close(longer.wall("W2")!.start.x, 5),
      "longer from the end moves the east wall")
let shorter = wallsEdited(WallEdit.setLength("W1", to: 3.5, moving: .start, plan: wallPlan, design: wallDesign)).plan
let shortDoor = shorter.opening("D1")!, shortWall = shorter.wall("W1")!
check(close(shortWall.length, 3.5) && close(shortWall.start.x, 0.5) && close(shorter.wall("W4")!.start.x, 0.5),
      "shorter from the start moves the west wall")
check(close(shortWall.start.x + shortDoor.centerOffset, 2.0), "the door stays where it was in the room")
// Thickness and height: windows stay inside a lower wall
let lower = wallsEdited(WallEdit.setSize("W2", thickness: 0.2, height: 2.0, plan: wallPlan, design: wallDesign)).plan
check(close(lower.wall("W2")!.thickness, 0.2) && close(lower.wall("W2")!.height, 2.0), "thickness and height set")
check(close(lower.opening("WIN1")!.sillHeight + lower.opening("WIN1")!.height, 2.0), "window fits the lower wall")
// Adding a wall: squared onto the plan's directions, snapped to wall ends, numbered after the others
check(close(WallEdit.squared(Vec2(0, 0), Vec2(3, 0.2), plan: wallPlan).y, 0), "almost straight is squared")
let snappedStart = WallEdit.snapStart(Vec2(3.9, 0.1), in: wallPlan)
check(close(snappedStart.x, 4) && close(snappedStart.y, 0), "start snaps to a wall end")
let partitionEnd = WallEdit.snapEnd(from: Vec2(2, 0), tapped: Vec2(2.15, 2.9), in: wallPlan)
check(close(partitionEnd.x, 2) && close(partitionEnd.y, 3), "end squared and stopped on the north wall: \(partitionEnd)")
guard case .success(let added) = WallEdit.add(from: Vec2(2, 0), to: partitionEnd, plan: wallPlan, design: wallDesign) else {
    check(false, "adding a wall failed"); fatalError()
}
let withPartition = added.0, partitionId = added.1
check(partitionId == "W05" && withPartition.plan.wall("W05")!.roomIds == ["R1"] && close(withPartition.plan.wall("W05")!.height, 2.7),
      "new wall belongs to its room")
// A wall stopping against a moved wall stretches with it
let movedNorth = wallsEdited(WallEdit.move("W3", by: 0.5, plan: withPartition.plan, design: wallDesign)).plan
check(close(movedNorth.wall("W05")!.end.y, 3.5) && close(movedNorth.wall("W05")!.start.y, 0), "partition follows the moved wall")
// Deleting: the wall goes with the doors and windows and elements on it
guard case .success(let removal) = WallEdit.delete("W2", plan: wallPlan, design: wallDesign) else {
    check(false, "delete failed"); fatalError()
}
check(removal.plan.walls.count == 3 && removal.openings == 1 && removal.items == 1 && removal.design.items.isEmpty,
      "wall deleted with what is on it")
print("PASS editing walls")

// MARK: - Wall tools: length at either end, turning, building settings
let southWall = wallPlan.wall("W1")!
check(WallEdit.leftEnd(of: southWall) == .end && WallEdit.end(left: false, of: southWall) == .start,
      "facing the south wall from the room, its east end is on the left")
let longerAlone = wallsEdited(WallEdit.extend("W1", end: .end, by: 0.25, followers: false, plan: wallPlan, design: wallDesign)).plan
check(close(longerAlone.wall("W1")!.length, 4.25) && close(longerAlone.wall("W2")!.start.x, 4) && close(longerAlone.wall("W3")!.length, 4),
      "longer at one end without the joined walls")
let longerTogether = wallsEdited(WallEdit.extend("W1", end: .end, by: 0.25, followers: true, plan: wallPlan, design: wallDesign)).plan
check(close(longerTogether.wall("W2")!.start.x, 4.25) && close(longerTogether.wall("W3")!.length, 4.25), "longer with the joined walls")
let shorterAlone = wallsEdited(WallEdit.extend("W1", end: .start, by: -0.5, followers: false, plan: wallPlan, design: wallDesign)).plan
check(close(shorterAlone.wall("W1")!.start.x, 0.5) && close(shorterAlone.wall("W4")!.length, 3)
      && close(shorterAlone.wall("W1")!.start.x + shorterAlone.opening("D1")!.centerOffset, 2.0), "shorter alone at the start, the door stays")
check(refused(WallEdit.extend("W1", end: .end, by: -3.95, followers: false, plan: wallPlan, design: wallDesign)), "too short is refused")

// Turning the east wall about its south end: its north end moves 10 cm west and the north wall follows
let turned = wallsEdited(WallEdit.rotate("W2", pivot: .start, by: 0.1, followers: true, snap: true, plan: wallPlan, design: wallDesign))
let turnedEast = turned.plan.wall("W2")!
check(close(turnedEast.start.x, 4) && close(turnedEast.start.y, 0) && close(turnedEast.end.x, 3.9, 1e-6) && close(turnedEast.end.y, 3, 1e-6),
      "turned about its start: \(turnedEast.end)")
check(close(turned.plan.wall("W3")!.start.x, 3.9, 1e-6) && close(turned.plan.wall("W3")!.length, 3.9, 1e-6), "the north wall follows")
check(close(turned.plan.rooms[0].area, 11.85, 1e-6), "the room outline follows: \(turned.plan.rooms[0].area)")
check(close(turned.plan.opening("WIN1")!.centerOffset, 1.5), "the window keeps its distance from the end that stays")
let turnedSocket = turned.design.item(eastSocket.id)!
check(close(turnedSocket.position.x, 4 - sin(atan(0.1 / 3)), 1e-6), "the element turns with the wall: \(turnedSocket.position)")
let corner = WallEdit.cornerAngle(turnedEast, at: .end, in: turned.plan)
check(corner?.wallId == "W3" && close(corner!.degrees, 90 + atan(0.1 / 3) * 180 / Double.pi, 1e-6), "corner angle: \(String(describing: corner))")
check(close(WallEdit.skew(turnedEast, in: turned.plan), atan(0.1 / 3) * 180 / Double.pi, 1e-6), "skew off the plan")
check(WallEdit.cornerAngle(wallPlan.wall("W2")!, at: .start, in: wallPlan).map { $0.wallId == "W1" && close($0.degrees, 90, 1e-9) } == true,
      "square corner")
// Snapping: turning back 20 cm stops on the square; without snapping it goes past
let turnedBack = wallsEdited(WallEdit.rotate("W2", pivot: .start, by: -0.2, followers: true, snap: true, plan: turned.plan, design: turned.design)).plan
check(close(turnedBack.wall("W2")!.end.x, 4, 1e-9) && close(turnedBack.wall("W3")!.length, 4, 1e-9), "stops square with the plan")
let past = wallsEdited(WallEdit.rotate("W2", pivot: .start, by: -0.2, followers: true, snap: false, plan: turned.plan, design: turned.design)).plan
check(past.wall("W2")!.end.x > 4.05, "without snapping it goes past")
let leaves = wallsEdited(WallEdit.rotate("W2", pivot: .start, by: -0.1, followers: false, snap: true, plan: turnedBack, design: turned.design)).plan
check(close(leaves.wall("W2")!.end.x, 4 + 3 * sin(atan(0.1 / 3)), 1e-6) && close(leaves.wall("W3")!.length, 4, 1e-9), "a wall on the square leaves it; alone, the north wall stays")
check(close(WallEdit.wrapped(3 * Double.pi), Double.pi) && close(WallEdit.wrapped(-Double.pi / 2), -Double.pi / 2), "angles wrapped")

// Building settings: walls at the default 12 cm follow; a wall given its own size keeps it
check(wallPlan.walls.allSatisfy { $0.followsBuildingThickness && !$0.followsBuildingHeight }, "scanned walls: thickness follows, height is their own")
let thick = WallEdit.followBuilding(thickness: 0.2, height: 3.0, plan: wallPlan, design: wallDesign)!.plan
check(thick.walls.allSatisfy { close($0.thickness, 0.2) && close($0.height, 2.7) }, "building thickness applied")
let ownThickness = wallsEdited(WallEdit.perform(.thickness(0.25), on: "W2", plan: thick, design: wallDesign)).plan
check(ownThickness.wall("W2")!.thicknessLinked == false, "a wall given its own thickness is unlinked")
let thicker = WallEdit.followBuilding(thickness: 0.3, height: 3.0, plan: ownThickness, design: wallDesign)!.plan
check(close(thicker.wall("W2")!.thickness, 0.25) && close(thicker.wall("W1")!.thickness, 0.3), "unlinked walls keep their own")
check(WallEdit.followBuilding(thickness: 0.3, height: 3.0, plan: thicker, design: wallDesign) == nil, "nothing to change")
let linkedHeight = wallsEdited(WallEdit.perform(.linkHeight(true, building: 2.0), on: "W2", plan: wallPlan, design: wallDesign)).plan
check(close(linkedHeight.wall("W2")!.height, 2.0) && linkedHeight.wall("W2")!.followsBuildingHeight
      && close(linkedHeight.opening("WIN1")!.sillHeight + linkedHeight.opening("WIN1")!.height, 2.0), "height linked, the window fits")
let relinked = wallsEdited(WallEdit.perform(.linkThickness(true, building: 0.3), on: "W2", plan: ownThickness, design: wallDesign)).plan
check(close(relinked.wall("W2")!.thickness, 0.3) && relinked.wall("W2")!.thicknessLinked == true, "linked again")
let linksBack = try JSONCoding.decoder.decode(FloorPlanData.self, from: JSONCoding.encoder.encode(linkedHeight))
check(linksBack == linkedHeight, "links saved with the plan")
let oldSettings = try JSONDecoder().decode(TradeSettings.self, from: Data("{\"maxBends\": 3}".utf8))
check(oldSettings.building == TradeSettings.Building() && oldSettings.maxBends == 3, "older settings get the building defaults")
let partSettings = try JSONDecoder().decode(TradeSettings.self, from: Data("{\"building\": {\"wallThickness\": 0.25}}".utf8))
check(close(partSettings.building.wallThickness, 0.25) && close(partSettings.building.wallHeight, 3.0), "missing building values keep defaults")
guard case .success(let thickAdded) = WallEdit.add(from: Vec2(2, 0), to: Vec2(2, 3), thickness: 0.2, plan: wallPlan, design: wallDesign) else {
    check(false, "adding a wall failed"); fatalError()
}
check(thickAdded.0.plan.wall(thickAdded.1)!.thicknessLinked == true && close(thickAdded.0.plan.wall(thickAdded.1)!.thickness, 0.2),
      "a new wall takes the building thickness")
print("PASS wall tools")

// MARK: - Camera target: a room or a wall before the camera (R1 4 × 3 m, R2 a bathroom east of it sharing W2)
var twoRooms = testPlan()
twoRooms.rooms.append(FloorPlanData.Room(id: "R2", name: "Bath", category: "bathroom",
                                         floorPolygon: [Vec2(4, 0), Vec2(6, 0), Vec2(6, 3), Vec2(4, 3)], height: 2.7, area: 0))
twoRooms.walls[1].roomIds = ["R1", "R2"]
twoRooms.walls.append(FloorPlanData.Wall(id: "W5", roomIds: ["R2"], start: Vec2(6, 0), end: Vec2(6, 3), length: 0, height: 2.7,
                                         thickness: 0.12, outward: Vec2(0, 0), measuredLength: nil, isCurved: false))
twoRooms.recomputeDerived()
let bathTarget = PlacementTarget(roomId: "R2", wallId: nil)
check(PlacementTarget.anywhere.isAnywhere && twoRooms.walls.allSatisfy { PlacementTarget.anywhere.accepts(wall: $0) }, "anywhere takes every wall")
check(bathTarget.accepts(wall: twoRooms.wall("W2")!) && bathTarget.accepts(wall: twoRooms.wall("W5")!)
      && !bathTarget.accepts(wall: twoRooms.wall("W1")!), "a room takes only its walls")
check(bathTarget.accepts(point: Vec2(5, 1), plan: twoRooms) && !bathTarget.accepts(point: Vec2(2, 1), plan: twoRooms), "floor taps inside the room")
check(bathTarget.roomId(for: twoRooms.wall("W2")!, plan: twoRooms) == "R2", "an element on the shared wall goes into the chosen room")
check(bathTarget.roomId(for: twoRooms.wall("W1")!, plan: twoRooms) == nil && bathTarget.roomId(for: nil, plan: twoRooms) == "R2",
      "room for floor elements; none for another room's wall")
let sharedWallTarget = bathTarget.picking(wall: twoRooms.wall("W2")!)
check(sharedWallTarget == PlacementTarget(roomId: "R2", wallId: "W2"), "picking the shared wall keeps the chosen room")
check(sharedWallTarget.accepts(wall: twoRooms.wall("W2")!) && !sharedWallTarget.accepts(wall: twoRooms.wall("W5")!), "a wall takes only itself")
check(PlacementTarget.anywhere.picking(wall: twoRooms.wall("W2")!).roomId == "R1", "a wall alone takes its first room")
check(PlacementTarget.picking(point: Vec2(5, 1), plan: twoRooms) == bathTarget && PlacementTarget.picking(point: Vec2(9, 9), plan: twoRooms).isAnywhere,
      "picking a room on the plan")
check(bathTarget.walls(in: twoRooms).map(\.id) == ["W2", "W5"] && bathTarget.title(in: twoRooms) == "Bath", "walls and name of the room")
let targetBack = try JSONDecoder().decode(PlacementTarget.self, from: JSONEncoder().encode(sharedWallTarget))
check(targetBack == sharedWallTarget, "target round trip")
print("PASS camera target")

// MARK: - Project files (.3EQTO): ZIP written and read by the app itself
check(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926, "CRC-32 check value")
let fixedDeflate: [UInt8] = [51, 118, 45, 200, 73, 204, 83, 48, 70, 166, 20, 1]
let fixedOut = try! Inflate.decompress(Data(fixedDeflate), expectedSize: 21)
check(String(decoding: fixedOut, as: UTF8.self) == "3Eplan 3Eplan 3Eplan!", "deflate with fixed codes")
var longText = ""
for i in 1..<120 {
    let number = String(format: "%02d", i)
    longText += "Wall W" + number + " length \(i * 137 % 5000) mm, thickness 120 mm; "
}
let dynamicOut = try! Inflate.decompress(Data(base64Encoded: "hdhNalxBDATgq7wDZNH6l8hBvA7GxCG2N/b9yYMwUmeR6u0gGJhvutVVTz/e3q6nRdfby8fPr9eLJK7392/X1+uv598fL5+fF/G6P/l+Pf2d5Mckh+JJeUwqEZ7Ux6Rp4kl7THoanvTHZDLjyXhMlhWezP6VVjkerR5lEThKa/vtFx4dJlvYidqJXDEUNRRFYilqKSrCVNRUvAxbUVsxFcaixmJhrEWtxepYi1qLfWEtXtv/H2txa3EG1uLWkkVYi1tLyLAWt5ZwYi1uLVHGWtxaYo61uLXEC2txa0kK1uLWkgqsJWu7g7CWtJayYi1pLZXEWjKXoDHWktZSN6wlraVRWEtaS0uwlrSWYyuZk7UwlQyVYikdqcRQ2lBO2EnbKQwzaTNlYSWdG3AxVtJWInKspD47YGElbSVSwU46+8oCQ+nsqyAsZbOv0jCVzb6qxFY27wpijGWNxexYy3TWRWEtm31lgrVs9pUH1rLZV7mwls2pKsVaNsdqJdbyNTuAsZa3lohhLZ99pYW1fPaVC9by2VfhWMtnX9XCWj434FKs5THrIrCW5+wAwlreWqqGtWJuQSusFbOvgrFWzL5Kx1oxb0E8N9egYKmYcxUYKgaKsFPEBAbMFDmBAStFTWDASNlI5dgoaQsM2Ch5CwzYKGULDJgpdQsM2CltCwwYKn0LDFgqYwsMmCq3V4Vhq6wtMGCsmve6CNYq2gID1ireAgPWKtkCA9Yq3QID1irbAgPWKt8CA9aq2AID1qrcAgPWqtoCwykLz7qKdQjDU1rckeGQhqe2uDPDIQ7/U1wc8vBUF3dqOATiKS/u2HBIxFNf3LnhEImnwLiDwyETT4VxJ4dDKJ4O444OB7cpMY4VxpyyU4VB2yvjYDYdhp4qjOkw/FRhTIcRpwpjOow8VRjTYdx/y4PXlBj3Nxy8psW4Q8T/vP4A")!, expectedSize: longText.utf8.count)
check(dynamicOut == Data(longText.utf8) && CRC32.checksum(dynamicOut) == 962_221_446, "deflate with dynamic codes")
// A ZIP made by another program: compressed, the project inside a folder, Mac leftovers skipped
let foreignZip = try! ZipArchive.read(Data(base64Encoded: "UEsDBBQAAAAIAAe3iF3E3XjfCgAAAAgAAAASAAAAVmlsbGEvcHJvamVjdC5qc29uq1aqULJSMKwFAFBLAwQUAAAACAAHt4hdVzdihQsAAAAjAAAAEgAAAFZpbGxhL3Bob3Rvcy9hLnR4dMtIzcnJV8jARwIAUEsDBBQAAAAIAAe3iF05nPsGBgAAAAQAAAAWAAAAX19NQUNPU1gvVmlsbGEvLl9hLnR4dMsqzcsGAFBLAQIUABQAAAAIAAe3iF3E3XjfCgAAAAgAAAASAAAAAAAAAAAAAACAAQAAAABWaWxsYS9wcm9qZWN0Lmpzb25QSwECFAAUAAAACAAHt4hdVzdihQsAAAAjAAAAEgAAAAAAAAAAAAAAgAE6AAAAVmlsbGEvcGhvdG9zL2EudHh0UEsBAhQAFAAAAAgAB7eIXTmc+wYGAAAABAAAABYAAAAAAAAAAAAAAIABdQAAAF9fTUFDT1NYL1ZpbGxhLy5fYS50eHRQSwUGAAAAAAMAAwDEAAAArwAAAAAA")!)
check(foreignZip.map(\.path) == ["Villa/project.json", "Villa/photos/a.txt"], "foreign zip entries: \(foreignZip.map(\.path))")
check(String(decoding: foreignZip[1].data, as: UTF8.self) == "hello hello hello hello hello hello", "foreign zip content")
let zipEntries = [ZipArchive.Entry("a.txt", Data("abc".utf8)), ZipArchive.Entry("photos/صورة.jpg", Data(repeating: 7, count: 1000)),
                  ZipArchive.Entry("empty.txt", Data())]
let zipData = try! ZipArchive.make(zipEntries, date: Date(timeIntervalSince1970: 1_700_000_000))
check(try! ZipArchive.read(zipData) == zipEntries, "zip round trip")
check((try? ZipArchive.make([ZipArchive.Entry("../outside.txt", Data())])) == nil, "paths may not leave the folder")
check((try? ZipArchive.safePath("/abs/./x.json")) == "abs/x.json", "absolute paths are made relative")
check((try? ZipArchive.read(Data("not a zip at all, only some text".utf8))) == nil, "text is not a zip")
// The project and every file of its folder in one file
var packaged = Project(id: UUID(), name: "Villa 1", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                       updatedAt: Date(timeIntervalSince1970: 1_700_000_600), plan: testPlan())
packaged.spatial = SpatialAnchor(floorY: -1.2, worldMapFile: "worldmap.arexperience")
let packageFiles = [ZipArchive.Entry("photos/IMG_1.jpg", Data(repeating: 1, count: 500)),
                    ZipArchive.Entry("worldmap.arexperience", Data([1, 2, 3]))]
let packageData = try! ProjectPackage.make(packaged, files: packageFiles, appVersion: "0.10.0",
                                           exportedAt: Date(timeIntervalSince1970: 1_700_001_000))
let reopened = try! ProjectPackage.open(packageData)
check(reopened.project == packaged, "the project comes back as it was")
check(reopened.manifest?.format == "3EQTO" && reopened.manifest?.projectName == "Villa 1" && reopened.manifest?.walls == 4
      && reopened.manifest?.files == ["project.json", "photos/IMG_1.jpg", "worldmap.arexperience"], "manifest")
check(reopened.files == packageFiles, "photos and room map come back")
let byHand = try! ZipArchive.make([ZipArchive.Entry("Villa 1/project.json", try! JSONCoding.encoder.encode(packaged)),
                                   ZipArchive.Entry("Villa 1/photos/IMG_1.jpg", Data([9]))])
let handOpened = try! ProjectPackage.open(byHand)
check(handOpened.project.id == packaged.id && handOpened.manifest == nil && handOpened.files.map(\.path) == ["photos/IMG_1.jpg"],
      "a project folder zipped by hand opens too")
check((try? ProjectPackage.open(zipData)) == nil, "a zip without a project is refused")
check(ProjectPackage.fileName("Villa: 1") == "Villa- 1.3EQTO", "file name from the project name")
check(FileNaming.unique("Villa", taken: ["villa", "Villa (2)"]) == "Villa (3)" && FileNaming.unique("Flat", taken: ["Villa"]) == "Flat",
      "free folder names")
print("PASS project files")

// MARK: - Drawings: DXF, PDF and pictures of plans
let sampleDXF = "  0\r\nSECTION\r\n  2\r\nHEADER\r\n  9\r\n$ACADVER\r\n  1\r\nAC1015\r\n  9\r\n$INSUNITS\r\n 70\r\n4\r\n  0\r\nENDSEC\r\n  0\r\nSECTION\r\n  2\r\nTABLES\r\n  0\r\nTABLE\r\n  2\r\nLAYER\r\n 70\r\n3\r\n  0\r\nLAYER\r\n  2\r\nA-WALL\r\n 70\r\n0\r\n 62\r\n1\r\n  6\r\nCONTINUOUS\r\n  0\r\nLAYER\r\n  2\r\nA-DOOR\r\n 70\r\n0\r\n 62\r\n3\r\n  6\r\nCONTINUOUS\r\n  0\r\nLAYER\r\n  2\r\nHIDDEN\r\n 70\r\n0\r\n 62\r\n-5\r\n  6\r\nCONTINUOUS\r\n  0\r\nENDTAB\r\n  0\r\nENDSEC\r\n  0\r\nSECTION\r\n  2\r\nBLOCKS\r\n  0\r\nBLOCK\r\n  8\r\n0\r\n  2\r\nDOOR\r\n 70\r\n0\r\n 10\r\n0\r\n 20\r\n0\r\n 30\r\n0\r\n  0\r\nLINE\r\n  8\r\n0\r\n 10\r\n0\r\n 20\r\n0\r\n 11\r\n900\r\n 21\r\n0\r\n  0\r\nARC\r\n  8\r\n0\r\n 10\r\n0\r\n 20\r\n0\r\n 40\r\n900\r\n 50\r\n0\r\n 51\r\n90\r\n  0\r\nENDBLK\r\n  8\r\n0\r\n  0\r\nENDSEC\r\n  0\r\nSECTION\r\n  2\r\nENTITIES\r\n  0\r\nLINE\r\n  8\r\nA-WALL\r\n 10\r\n0\r\n 20\r\n0\r\n 30\r\n0\r\n 11\r\n5000\r\n 21\r\n0\r\n 31\r\n0\r\n  0\r\nLWPOLYLINE\r\n  8\r\nA-WALL\r\n 90\r\n4\r\n 70\r\n1\r\n 10\r\n0\r\n 20\r\n0\r\n 10\r\n4000\r\n 20\r\n0\r\n 42\r\n1\r\n 10\r\n4000\r\n 20\r\n3000\r\n 10\r\n0\r\n 20\r\n3000\r\n  0\r\nINSERT\r\n  8\r\nA-DOOR\r\n  2\r\ndoor\r\n 10\r\n1000\r\n 20\r\n0\r\n 41\r\n1\r\n 42\r\n1\r\n 50\r\n90\r\n  0\r\nTEXT\r\n  8\r\nA-WALL\r\n 10\r\n100\r\n 20\r\n200\r\n 40\r\n250\r\n  1\r\n%%c50\r\n  0\r\nMTEXT\r\n  8\r\nA-WALL\r\n 10\r\n500\r\n 20\r\n600\r\n 40\r\n200\r\n  1\r\n{\\fArial|b0;غرفة}\\Pنوم\r\n  0\r\nCIRCLE\r\n  8\r\nHIDDEN\r\n 10\r\n2000\r\n 20\r\n1500\r\n 40\r\n100\r\n  0\r\nPOLYLINE\r\n  8\r\nA-WALL\r\n 66\r\n1\r\n 70\r\n0\r\n  0\r\nVERTEX\r\n  8\r\nA-WALL\r\n 10\r\n0\r\n 20\r\n5000\r\n  0\r\nVERTEX\r\n  8\r\nA-WALL\r\n 10\r\n1000\r\n 20\r\n5000\r\n  0\r\nVERTEX\r\n  8\r\nA-WALL\r\n 10\r\n1000\r\n 20\r\n6000\r\n  0\r\nSEQEND\r\n  8\r\nA-WALL\r\n  0\r\nENDSEC\r\n  0\r\nEOF\r\n"
let readDXF = try! DXFReader.read(Data(sampleDXF.utf8), name: "Sample")
check(readDXF.metresPerUnit == 0.001 && readDXF.scaleSource == .fileUnits, "units from $INSUNITS")
check(readDXF.layer("A-WALL")?.aci == 1 && readDXF.layer("A-DOOR")?.aci == 3 && readDXF.layer("HIDDEN")?.visible == false,
      "layers with colours, a negative colour is a hidden layer: \(readDXF.layers)")
let wallLine = readDXF.entities.first { $0.kind == .line && $0.layer == "A-WALL" }!
check(wallLine.points == [0, 0, 5000, 0], "line")
let bulged = readDXF.entities.first { $0.kind == .polyline && $0.closed == true }!
check(bulged.vertices.count > 6 && bulged.vertices.contains { $0.x > 5400 }, "bulge becomes a half circle outside the box: \(bulged.vertices.count)")
let doorLeaf = readDXF.entities.first { $0.kind == .line && $0.layer == "A-DOOR" }!
check(close(doorLeaf.points[0], 1000) && close(doorLeaf.points[1], 0) && close(doorLeaf.points[2], 1000, 1e-6)
      && close(doorLeaf.points[3], 900, 1e-6), "block inserted turned 90°, on the insert's layer: \(doorLeaf.points)")
let doorSwing = readDXF.entities.first { $0.kind == .arc }!
check(close(doorSwing.arc![0], 1000) && close(doorSwing.arc![2], 900) && close(doorSwing.arc![3], 90) && close(doorSwing.arc![4], 180),
      "arc of the block turned with it: \(doorSwing.arc!)")
check(readDXF.entities.contains { $0.kind == .text && $0.text == "Ø50" }, "AutoCAD symbols in text")
check(readDXF.entities.contains { $0.kind == .text && $0.text == "غرفة نوم" }, "MTEXT without its formatting codes")
check(readDXF.entities.contains { $0.kind == .circle && $0.layer == "HIDDEN" }, "circle")
check(readDXF.entities.contains { $0.kind == .polyline && $0.vertices.count == 3 && $0.layer == "A-WALL" }, "old-style polyline")
check(DXFReader.singleByte(Data([0xC7, 0xE1, 0x20, 0x41]), table: DXFReader.cp1256) == "ال A", "Arabic code page")
check(DXFReader.decode(Data("  9\n$DWGCODEPAGE\n  3\nANSI_1256\n  1\n".utf8) + Data([0xC7, 0xE1])).hasSuffix("ال"),
      "older files written in the Arabic code page")
check((try? DXFReader.read(Data("hello".utf8), name: "x")) == nil, "not a DXF")
check(readDXF.snapPoints().contains(Vec2(5000, 0)), "line ends are snap points")
check(close(CADDrawing.area([Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)]), 12) && close(CADDrawing.length([Vec2(0, 0), Vec2(3, 4)]), 5),
      "measuring")
var calibrated = readDXF
calibrated.calibrate(units: 5000, metres: 4.5)
check(close(calibrated.metresPerUnit!, 0.0009) && calibrated.scaleSource == .calibrated, "calibrating by a known distance")
check(close(CADDrawing.pdfMetresPerPoint(paperScale: 100), 0.0254 / 72 * 100), "PDF points at 1:100")
// Written again as DXF (millimetres) and read back
let rewritten = try! DrawingDXF.data(readDXF, stamp: DrawingDXF.stamp(for: readDXF, at: Date(timeIntervalSince1970: 1_700_000_000)))
let reread = try! DXFReader.read(rewritten, name: "Again")
check(reread.metresPerUnit == 0.001 && reread.lineCount == readDXF.lineCount && reread.textCount == readDXF.textCount,
      "DXF round trip: \(reread.lineCount) vs \(readDXF.lineCount)")
check(Set(reread.layers.map(\.id)).isSuperset(of: ["A-WALL", "A-DOOR"]), "layers kept")
check(DrawingDXF.layerName("A/B:C") == "A_B_C", "layer names AutoCAD accepts")
// Lines found in a picture: a room outline 3 px thick, a thin diagonal and a speck
var picture = GrayImage(width: 240, height: 180)
picture.drawLine(Vec2(30, 30), Vec2(210, 30), thickness: 3)
picture.drawLine(Vec2(210, 30), Vec2(210, 150), thickness: 3)
picture.drawLine(Vec2(210, 150), Vec2(30, 150), thickness: 3)
picture.drawLine(Vec2(30, 150), Vec2(30, 30), thickness: 3)
picture.drawLine(Vec2(60, 60), Vec2(180, 130), thickness: 2)
picture.drawLine(Vec2(100, 100), Vec2(101, 100), thickness: 3)
let found = LineExtractor.extract(picture)
let foundLines = found.segments
func spans(_ s: (Vec2, Vec2), horizontalAt y: Double) -> Bool {
    close(s.0.y, s.1.y, 0.01) && abs(s.0.y - y) <= 2.5 && min(s.0.x, s.1.x) <= 35 && max(s.0.x, s.1.x) >= 205
}
func spans(_ s: (Vec2, Vec2), verticalAt x: Double) -> Bool {
    close(s.0.x, s.1.x, 0.01) && abs(s.0.x - x) <= 2.5 && min(s.0.y, s.1.y) <= 35 && max(s.0.y, s.1.y) >= 145
}
let foundText = foundLines.map { "(\(Int($0.0.x)),\(Int($0.0.y)))-(\(Int($0.1.x)),\(Int($0.1.y)))" }.joined(separator: " ")
check(found.threshold > 0 && found.threshold < 255, "threshold between ink and paper")
check(foundLines.contains { spans($0, horizontalAt: 30.5) } && foundLines.contains { spans($0, horizontalAt: 150.5) },
      "top and bottom walls found whole: \(foundText)")
check(foundLines.contains { spans($0, verticalAt: 30.5) } && foundLines.contains { spans($0, verticalAt: 210.5) },
      "side walls found whole: \(foundText)")
check(foundLines.contains { ($0.1 - $0.0).length > 120 && abs(LineExtractor.angle($0) - 30.3) < 4 }, "diagonal found: \(foundText)")
check(foundLines.count <= 10 && foundLines.allSatisfy { ($0.1 - $0.0).length >= 14 }, "no specks or broken pieces: \(foundText)")
let traced = LineExtractor.drawing(found, name: "Photo", source: .image)
check(traced.lineCount == foundLines.count && traced.underlayRect == [0, 0, 240, 180]
      && traced.entities.allSatisfy { $0.vertices.allSatisfy { $0.y >= 0 && $0.y <= 180 } }, "lines become a drawing with Y up")
check(LineExtractor.straighten((Vec2(0, 0), Vec2(100, 1.5)), degrees: 2).1.y == 0.75, "almost level becomes level")
check(LineExtractor.join((Vec2(0, 0), Vec2(50, 0)), (Vec2(53, 0.5), Vec2(90, 0.5)), degrees: 3, distance: 2, gap: 6).map { $0.1.x } == 90,
      "pieces of one line are joined")
print("PASS drawings")

// MARK: - Drawing editor
let edDrawing = CADDrawing(name: "Edit", source: .image, layers: [CADDrawing.Layer(id: "L", aci: 7, visible: true)], entities: [
    .line(Vec2(0, 0), Vec2(10, 0), layer: "L"),
    .line(Vec2(10, 1), Vec2(10, 8), layer: "L"),
    .polyline([Vec2(30, 0), Vec2(34, 0), Vec2(34, 4), Vec2(30, 4)], closed: true, layer: "L"),
    .circle(Vec2(20, 20), radius: 2, layer: "L"),
    .text("A", at: Vec2(5, 5), height: 1, rotation: 0, layer: "L"),
])
check(DrawingEdit.pick(Vec2(5, 0.3), radius: 0.5, in: edDrawing) == 0, "picks the nearest line")
check(DrawingEdit.pick(Vec2(5, 2), radius: 0.5, in: edDrawing) == nil, "nothing near")
check(DrawingEdit.select(from: Vec2(-1, -1), to: Vec2(11, 2), crossing: false, in: edDrawing) == [0], "window takes what lies inside")
check(DrawingEdit.select(from: Vec2(11, 2), to: Vec2(-1, -1), crossing: true, in: edDrawing) == [0, 1], "crossing takes what it touches")
var edMoved = edDrawing
DrawingEdit.move([0], by: Vec2(1, 2), in: &edMoved)
check(edMoved.entities[0].vertices == [Vec2(1, 2), Vec2(11, 2)], "move")
let edTurned = DrawingEdit.rotated(edDrawing.entities[0], about: Vec2(0, 0), degrees: 90).vertices
check(close(edTurned[1].x, 0) && close(edTurned[1].y, 10), "rotate a line")
let edArc = DrawingEdit.rotated(.arc(Vec2(0, 0), radius: 1, start: 350, end: 10, layer: "L"), about: Vec2(5, 0), degrees: 20)
check(close(edArc.arc![3], 10) && close(edArc.arc![4], 30), "arc angles turn with it")
check(close(DrawingEdit.rotated(edDrawing.entities[4], about: Vec2(0, 0), degrees: 45).textRotation, 45), "text turns")
var edErased = edDrawing
check(DrawingEdit.erase(along: [Vec2(5, -1), Vec2(5, 1)], radius: 0.5, in: &edErased), "brush erases")
let edPieces = edErased.entities.filter { $0.kind == .line && $0.vertices.allSatisfy { $0.y == 0 } }
check(edPieces.count == 2, "the line is cut in two")
check(edPieces.contains { close($0.vertices[1].x, 4.5, 0.02) } && edPieces.contains { close($0.vertices[0].x, 5.5, 0.02) },
      "only the brushed part goes")
var edSquare = CADDrawing(name: "Sq", source: .image, layers: edDrawing.layers, entities: [edDrawing.entities[2]])
DrawingEdit.erase(along: [Vec2(32, -1), Vec2(32, 1)], radius: 0.5, in: &edSquare)
check(edSquare.entities.count == 1 && edSquare.entities[0].kind == .polyline && edSquare.entities[0].closed == nil,
      "a closed outline is opened, not split")
let edOpen = edSquare.entities[0].vertices
check(edOpen.count == 6 && close(edOpen[0].x, 32.5, 0.02) && close(edOpen[5].x, 31.5, 0.02) && edOpen[3] == Vec2(30, 4),
      "it runs round from one side of the gap to the other")
var edCircle = CADDrawing(name: "C", source: .image, layers: edDrawing.layers, entities: [edDrawing.entities[3]])
DrawingEdit.erase(along: [Vec2(22, 19), Vec2(22, 21)], radius: 0.5, in: &edCircle)
check(edCircle.entities.count == 1 && edCircle.entities[0].kind == .arc, "a circle cut once becomes one arc")
var edWhole = edDrawing
DrawingEdit.erase(along: [Vec2(5, -1), Vec2(5, 1)], radius: 0.5, whole: true, in: &edWhole)
check(edWhole.entities.count == edDrawing.entities.count - 1, "whole mode removes the line it touches")
var edNoText = edDrawing
DrawingEdit.erase(along: [Vec2(5, 5)], radius: 0.5, in: &edNoText)
check(!edNoText.entities.contains { $0.kind == .text } && edNoText.entities.count == 4, "brushing a text removes it")
var edPasted = edDrawing
let edNew = DrawingEdit.paste(DrawingEdit.copy([0], in: edDrawing), at: Vec2(100, 100), in: &edPasted)
check(edNew == [5] && edPasted.entities[5].vertices == [Vec2(95, 100), Vec2(105, 100)], "paste centres the copy where asked")
var edLayers = edDrawing
let edWalls = DrawingEdit.addLayer("WALLS", in: &edLayers)
let edWallsAgain = DrawingEdit.addLayer("WALLS", in: &edLayers)
check(edWalls == "WALLS" && edWallsAgain == "WALLS 2" && edLayers.layer("WALLS")?.aci != 7, "new layers get their own names and colours")
DrawingEdit.setLayer([0, 1], to: "WALLS", in: &edLayers)
check(edLayers.entities[0].layer == "WALLS" && edLayers.entities[2].layer == "L", "move to a layer")
var edDeleted = edDrawing
DrawingEdit.delete([0, 4], in: &edDeleted)
check(edDeleted.entities.count == 3 && !edDeleted.entities.contains { $0.kind == .text }, "delete")
var edTraced = CADDrawing(name: "T", source: .image, layers: edDrawing.layers, entities: [
    .line(Vec2(0, 0), Vec2(50, 0.5), layer: "L"), .line(Vec2(51, 0.6), Vec2(100, 0.4), layer: "L")])
let edClean = DrawingEdit.cleanUp([], tolerance: 2, in: &edTraced)
check(edClean.before == 2 && edTraced.entities.count == 1, "pieces of one line become one")
let edLine = edTraced.entities[0].vertices
check(close(edLine[0].y, edLine[1].y) && close(abs(edLine[1].x - edLine[0].x), 100), "and it is level")
var edCorner = CADDrawing(name: "K", source: .image, layers: edDrawing.layers, entities: [
    .line(Vec2(0, 0), Vec2(9, 0), layer: "L"), .line(Vec2(10, 1), Vec2(10, 8), layer: "L")])
check(DrawingEdit.corner(0, 1, in: &edCorner), "corner")
let edA = edCorner.entities[0].vertices
let edB = edCorner.entities[1].vertices
check(close(edA[0].x, 0) && close(edA[1].x, 10) && close(edA[1].y, 0) && close(edB[0].x, 10) && close(edB[0].y, 0) && close(edB[1].y, 8),
      "lines meet at the corner")
check(DrawingEdit.ortho(Vec2(5, 1), from: Vec2(0, 0)) == Vec2(5, 0) && DrawingEdit.ortho(Vec2(1, 5), from: Vec2(0, 0)) == Vec2(0, 5), "ortho")
let edPoint = DrawingEdit.point(from: Vec2(1, 1), length: 2, degrees: 90)
check(close(edPoint.x, 1) && close(edPoint.y, 3), "length and angle")
check(CADDrawing.aci(nearest: DrawingColor(0.9, 0.1, 0.1)) == 1 && CADDrawing.aci(nearest: DrawingColor(0, 0, 0)) == 7
      && CADDrawing.aci(nearest: DrawingColor(0.1, 0.3, 0.9)) == 5, "PDF colours become AutoCAD colours")
check(DrawingEdit.snapPoints(edDrawing).contains(Vec2(5, 0)), "middles snap")
print("PASS drawing editor")

// 3D: drawing layers become walls, columns and floor lines; the project model carries every trade element
check(Layer3D.guess("A-WALL") == .walls && Layer3D.guess("حوائط") == .walls && Layer3D.guess("COLS") == .columns
      && Layer3D.guess("DIMS") == .hidden && Layer3D.guess("DRAWING") == .lines && Layer3D.guess("WIN-01") == .windows
      && Layer3D.guess("LINES") == .walls && Layer3D.guess("باب") == .doors && Layer3D.guess("PDF") == .lines,
      "layer roles guessed from names")
var m3Drawing = CADDrawing(name: "Walls 3D", source: .dxf, metresPerUnit: 0.001, layers: [
    CADDrawing.Layer(id: "A-WALL", aci: 7, visible: true), CADDrawing.Layer(id: "COLS", aci: 1, visible: true),
    CADDrawing.Layer(id: "DIMS", aci: 2, visible: true), CADDrawing.Layer(id: "DRAWING", aci: 3, visible: true),
], entities: [
    .line(Vec2(0, 0), Vec2(4000, 0), layer: "A-WALL"), .line(Vec2(0, 200), Vec2(4000, 200), layer: "A-WALL"),
    .polyline([Vec2(1000, 1000), Vec2(1300, 1000), Vec2(1300, 1300), Vec2(1000, 1300)], closed: true, layer: "COLS"),
    .line(Vec2(0, 0), Vec2(100, 100), layer: "DIMS"),
    .line(Vec2(0, 500), Vec2(1000, 500), layer: "DRAWING"),
])
let m3Model = Drawing3D.model(m3Drawing)
let m3Walls = m3Model.parts.first { $0.name == "A-WALL" }
check(m3Walls != nil && m3Model.parts.first { $0.name == "DIMS" } == nil, "hidden layers stay out of 3D")
let m3WallPoints = m3Walls?.positions ?? []
check(m3WallPoints.count == 8, "two wall lines 20 cm apart are one solid wall, got \(m3WallPoints.count) points")
check(m3WallPoints.allSatisfy { $0.y > -0.0001 && $0.y < 0.2001 && $0.z >= 0 && $0.z <= 3.0001 }, "the wall fills the gap, 3 m high")
let m3Column = m3Model.parts.first { $0.name == "COLS" }
check(m3Column?.positions.count == 8 && m3Column?.indices.count == 36, "a closed column outline becomes a block")
check(m3Model.parts.first { $0.name == "DRAWING" }?.positions.count == 4, "other lines lie on the floor")
m3Drawing.layers3D = ["A-WALL": Layer3D(role: .walls, height: 2.5, thickness: 0.05, base: 0, solid: false, pairGap: 0)]
let m3Unpaired = Drawing3D.model(m3Drawing).parts.first { $0.name == "A-WALL" }
check(m3Unpaired?.positions.count == 16 && (m3Unpaired?.positions.map(\.z).max() ?? 0) <= 2.5001,
      "without filling, each line is its own thin wall at the set height")
let m3Saved = try! JSONDecoder().decode(CADDrawing.self, from: try! JSONEncoder().encode(m3Drawing))
check(m3Saved.layers3D?["A-WALL"]?.height == 2.5, "3D settings are saved with the drawing")
let m3Partial = try! JSONDecoder().decode(Layer3D.self, from: Data("{\"role\":\"windows\"}".utf8))
check(m3Partial.base == 0.9 && m3Partial.height == 1.2, "missing 3D values take the role's usual ones")
let m3Pairs = Drawing3D.pairWalls([(Vec2(0, 0), Vec2(4, 0)), (Vec2(0, 0.2), Vec2(4, 0.2)), (Vec2(0, 0.25), Vec2(2, 0.25))],
                                  minGap: 0.03, maxGap: 0.45, minOverlap: 0.05)
check(m3Pairs.walls.count == 2 && m3Pairs.single.count == 1, "nearest lines pair first, each part used once")
check(Drawing3D.scale(CADDrawing(name: "p", source: .image, layers: [], entities: [])).metresPerUnit == 0.01,
      "a picture without a scale is taken as 1 cm a pixel")

// Windows: masonry over and under them, see-through glass
let wnDrawing = CADDrawing(name: "Windows", source: .dxf, metresPerUnit: 1, layers: [
    CADDrawing.Layer(id: "WALLS", aci: 7, visible: true), CADDrawing.Layer(id: "WIN", aci: 5, visible: true),
], entities: [
    .line(Vec2(0, 0), Vec2(2, 0), layer: "WALLS"), .line(Vec2(0, 0.2), Vec2(2, 0.2), layer: "WALLS"),
    .line(Vec2(2, 0), Vec2(3.2, 0), layer: "WIN"), .line(Vec2(2, 0.1), Vec2(3.2, 0.1), layer: "WIN"),
    .line(Vec2(2, 0.2), Vec2(3.2, 0.2), layer: "WIN"), .line(Vec2(2, 0), Vec2(2, 0.2), layer: "WIN"),
])
func windowParts(_ d: CADDrawing, _ place: String) -> [Model3D.Part] {
    Drawing3D.model(d).parts.filter { p in p.info.contains { $0.0 == "place" && $0.1 == place } }
}
let wnAbove = windowParts(wnDrawing, "above the windows"), wnBelow = windowParts(wnDrawing, "below the windows")
check(wnAbove.count == 1 && wnBelow.count == 1 && wnAbove[0].positions.count == 8, "one lintel and one sill wall per window, got \(wnAbove.count) \(wnBelow.count)")
check(wnAbove[0].positions.allSatisfy { $0.z > 2.099 && $0.z < 3.001 && $0.y > -0.001 && $0.y < 0.201 },
      "masonry above reaches from the window's head to the wall's top, as thick as the wall")
check(wnBelow[0].positions.allSatisfy { $0.z > -0.001 && $0.z < 0.901 }, "masonry below stops at the sill")
check(Drawing3D.model(wnDrawing).materials.first { $0.name == "L_WIN" }?.opacity == 0.35, "windows are see-through")
var wnOpen = wnDrawing
var wnLayer = Layer3D.standard(.windows)
wnLayer.above = .open
wnLayer.below = .glass
wnLayer.opacity = 0.6
wnOpen.layers3D = ["WIN": wnLayer]
check(windowParts(wnOpen, "above the windows").isEmpty && windowParts(wnOpen, "below the windows").first?.group == "Windows",
      "masonry above can be left out, and glass put below")
let wnBack = try! JSONDecoder().decode(CADDrawing.self, from: try! JSONEncoder().encode(wnOpen)).layers3D?["WIN"]
check(wnBack?.above == .open && wnBack?.below == .glass && wnBack?.opacity == 0.6, "the choices are saved")
// Windows drawn in other ways get their masonry too: pane by pane, in broken lines, bowed, and thinner than their wall
func windowBlocks(_ add: [CADDrawing.Entity]) -> [Vec3] {
    var d = wnDrawing
    d.entities += add
    let parts = windowParts(d, "above the windows")
    return (parts.first?.positions ?? []).filter { $0.x > 4.9 || $0.y > 4.9 }
}
var wnPanes: [CADDrawing.Entity] = []
for i in 0..<6 {
    let x: Double = 6 + 0.2 * Double(i)
    let pane: [Vec2] = [Vec2(x, 0), Vec2(x + 0.18, 0), Vec2(x + 0.18, 0.05), Vec2(x, 0.05)]
    wnPanes.append(.polyline(pane, closed: true, layer: "WIN"))
}
let wnPaned = windowBlocks(wnPanes)
check(wnPaned.count == 8 && close(wnPaned.map(\.x).min() ?? 0, 6) && close(wnPaned.map(\.x).max() ?? 0, 7.18),
      "a window drawn pane by pane has one lintel, got \(wnPaned.count) points")
let wnDashes: [CADDrawing.Entity] = (0..<5).map { i in
    let y: Double = 6 + 0.25 * Double(i)
    return .line(Vec2(0, y), Vec2(0, y + 0.15), layer: "WIN")
}
check(windowBlocks(wnDashes).count == 8, "a window drawn as a broken line has one lintel")
let wnBow: [Double] = windowBlocks([.arc(Vec2(6, 0), radius: 2, start: 60, end: 120, layer: "WIN")]).map(\.x)
check((wnBow.min() ?? 9) < 5.06 && (wnBow.max() ?? 0) > 6.94, "a bowed window has a lintel from end to end, got \(wnBow.min() ?? 0) to \(wnBow.max() ?? 0)")
let wnJambs: [(Vec2, Vec2)] = [(Vec2(0, 0), Vec2(0, 0.2)), (Vec2(0.4, 0), Vec2(0.4, 0.2))]
check(Drawing3D.pairWalls(wnJambs, minGap: 0.03, maxGap: 0.45, minOverlap: 0.05).walls.isEmpty, "the ends of a small opening are not a wall across it")
check(windowBlocks([.arc(Vec2(6, 0), radius: 0.6, start: 0, end: 90, layer: "WIN")]).isEmpty, "the swing of a leaf has none")
let wnThin = windowBlocks([.line(Vec2(5, 5), Vec2(7, 5), layer: "WALLS"), .line(Vec2(5, 5.25), Vec2(7, 5.25), layer: "WALLS"),
                           .line(Vec2(7, 5.1), Vec2(8, 5.1), layer: "WIN"), .line(Vec2(7, 5.16), Vec2(8, 5.16), layer: "WIN")])
check(wnThin.count == 8 && close(wnThin.map(\.y).min() ?? 0, 5) && close(wnThin.map(\.y).max() ?? 0, 5.25),
      "masonry is as thick as the wall the window stands in, got \(wnThin.map(\.y))")
var wnLeafy: [CADDrawing.Entity] = [.line(Vec2(5, 5), Vec2(7, 5), layer: "WALLS"), .line(Vec2(5, 5.25), Vec2(7, 5.25), layer: "WALLS")]
wnLeafy.append(.line(Vec2(7, 5.1), Vec2(8.2, 5.1), layer: "WIN"))
wnLeafy.append(.line(Vec2(7, 5.1), Vec2(7, 5.7), layer: "WIN"))
wnLeafy.append(.line(Vec2(8.2, 5.1), Vec2(8.2, 5.7), layer: "WIN"))
let wnLeaves = windowBlocks(wnLeafy)
check(wnLeaves.count == 8 && close(wnLeaves.map(\.y).max() ?? 0, 5.25), "leaves drawn open are not built over, got \(wnLeaves.count)")
let wnSill: [Vec2] = [Vec2(6.9, 4.9), Vec2(8.3, 4.9), Vec2(8.3, 5.35), Vec2(6.9, 5.35)]
let wnSilled = windowBlocks([wnLeafy[0], wnLeafy[1], .polyline(wnSill, closed: true, layer: "WIN")])
check(wnSilled.count == 8 && close(wnSilled.map(\.y).min() ?? 0, 5) && close(wnSilled.map(\.y).max() ?? 0, 5.25),
      "a wide sill leaves the masonry as thick as the wall, got \(wnSilled.map(\.y))")
let wnMade = FloorPlanData.Opening(id: "W1", kind: .window, wallId: "W", centerOffset: 2, width: 1, height: 1.2, sillHeight: 0.9)
var wnBare = wnMade
wnBare.above = .open
wnBare.below = .glass
check(WhiteboxBuilder.pieces(length: 4, height: 3, openings: [wnMade]).count == 4
      && WhiteboxBuilder.pieces(length: 4, height: 3, openings: [wnBare]).count == 2, "a scanned window can have no masonry over or under it")

// Stairs: found in drawings, turned the other way, drawn and raised
func stRow(_ x0: Double, _ x1: Double, every pitch: Double) -> [(Vec2, Vec2)] {
    var out: [(Vec2, Vec2)] = []
    for i in 0..<9 {
        let y: Double = Double(i) * pitch
        out.append((Vec2(x0, y), Vec2(x1, y)))
    }
    return out
}
var stLines: [(Vec2, Vec2)] = stRow(1, 2.2, every: 0.3)
stLines.append((Vec2(0, -3), Vec2(0, 6)))
let stFound = StairFinder.find(stLines)
check(stFound.count == 1 && stFound[0].steps == 8 && close(stFound[0].width, 1.2) && close(stFound[0].tread, 0.3),
      "nine even lines are eight steps: \(stFound.map { "\($0.steps) \($0.width) \($0.tread)" })")
check(StairFinder.find(stRow(1, 2.2, every: 0.6)).isEmpty, "lines 60 cm apart are not steps")
var stTiles: [(Vec2, Vec2)] = stRow(0, 2.4, every: 0.3)
for s in stRow(0, 2.4, every: 0.3) { stTiles.append((Vec2(s.0.y, s.0.x), Vec2(s.1.y, s.1.x))) }
check(StairFinder.find(stTiles).isEmpty, "floor tiles are not stairs")
let stUp = stFound[0]
let stDown = stUp.flipped()
check(close(stUp.start.y, 0) && close(stDown.start.y, 2.4) && close(stDown.direction.y, -1), "flipping swaps the bottom and the top")
check(close(stDown.flipped().start.y, 0) && close(stDown.flipped().direction.y, 1), "flipping twice comes back")
check(StairFinder.find(stLines, words: [(text: "UP", at: Vec2(1.6, 2.6))]).first.map { close($0.start.y, 2.4) } == true, "UP is written at the bottom")
check(StairFinder.find(stLines, words: [(text: "نزول", at: Vec2(1.6, 2.6))]).first.map { close($0.start.y, 0) } == true, "DN is written at the top")
var stTwo: [(Vec2, Vec2)] = stRow(0, 1.1, every: 0.3)
stTwo += stRow(1.2, 2.3, every: 0.3)
stTwo.append((Vec2(0, 3.5), Vec2(2.3, 3.5)))
let stU = StairFinder.find(stTwo)
check(stU.count == 1 && stU[0].shape == .uShape && stU[0].steps == 17 && close(stU[0].landingDepth, 1.1),
      "two rows side by side are one stair of two flights: \(stU.map { "\($0.shape) \($0.steps) \($0.landingDepth)" })")
let stHalf = stU[0]
check(stHalf.stepList.count == 17 && close(stHalf.stepList.last!.top, stHalf.rise) && stHalf.stepList.filter(\.isLanding).count == 1,
      "its steps climb to the full height over one landing")
let stTurned = stHalf.flipped()
check(stTurned.covers(stHalf) && close(stTurned.center.x, stHalf.center.x) && close(stTurned.center.y, stHalf.center.y)
      && stTurned.flights.first == stHalf.flights.second, "a flipped stair keeps its place")
let stScaled = stHalf.unscaled(0.001, origin: Vec2(5000, 7000)).scaled(0.001, origin: Vec2(5000, 7000))
check(close(stScaled.start.x, stHalf.start.x) && close(stScaled.width, stHalf.width), "drawing units and metres agree")
let stL = Stair(id: "L", start: Vec2(0, 0), yaw: 0, width: 1, tread: 0.3, steps: 11, rise: 1.8, shape: .lShape, turnsRight: false)
check(stL.path.last.map { close($0.x, 2) && close($0.y, 2) } == true, "an L stair turns left, got \(String(describing: stL.path.last))")
check(StairFinder.make(from: [(Vec2(0, 0), Vec2(1, 0)), (Vec2(1, 0), Vec2(1, 2.8)), (Vec2(1, 2.8), Vec2(0, 2.8)), (Vec2(0, 2.8), Vec2(0, 0))])
    .first.map { $0.steps == 10 && close($0.width, 1) } == true, "a rectangle marked as a stair gets usual steps")
var stDrawing = CADDrawing(name: "Stairs", source: .dxf, metresPerUnit: 0.001, layers: [CADDrawing.Layer(id: "0", aci: 7, visible: true)],
                           entities: stLines.map { .line($0.0 * 1000, $0.1 * 1000, layer: "0") })
let stModel = Drawing3D.model(stDrawing).parts.filter { $0.group == "Stairs" }
check(stModel.count == 3 && (stModel[0].positions.map(\.z).max() ?? 0) > 1.2, "stairs found in a drawing stand up in 3D, with an arrow")
check(DrawingEdit.makeStairs(Set(0..<9), in: &stDrawing) == 1 && stDrawing.stairs?.count == 1 && stDrawing.stairs?[0].source == "manual",
      "marking the same lines replaces what was found")
stDrawing.stairs = []
check(Drawing3D.model(stDrawing).parts.allSatisfy { $0.group != "Stairs" }, "deleted stairs stay deleted")
// Stairs of several flights
func stColumn(_ y0: Double, _ y1: Double, _ xs: [Double]) -> [(Vec2, Vec2)] { xs.map { (Vec2($0, y0), Vec2($0, y1)) } }
var stThreeLines: [(Vec2, Vec2)] = stRow(0, 1, every: 0.3)
stThreeLines += stRow(2.2, 3.2, every: 0.3)
stThreeLines += stColumn(2.4, 3.4, [1.0, 1.3, 1.6, 1.9, 2.2])
let stThree = StairFinder.find(stThreeLines)
check(stThree.count == 1 && stThree[0].shape == .threeFlights && stThree[0].flightSteps == [8, 4, 8] && stThree[0].turnsRight,
      "three rows around a well are one stair of three flights: \(stThree.map { "\($0.shape) \($0.flightSteps)" })")
check(stThree.first?.path.last.map { close($0.x, 2.7) && close($0.y, 0) } == true, "its last flight comes back beside the first")
check(stThree.first.map { s in close(s.flipped().flipped().start.x, s.start.x) && s.flipped().covers(s) } == true, "it flips in place")
var stBentLines: [(Vec2, Vec2)] = stRow(0, 1, every: 0.3)
stBentLines += stColumn(2.4, 3.4, [1.0, 1.3, 1.6, 1.9, 2.2, 2.5])
let stBent = StairFinder.find(stBentLines)
check(stBent.count == 1 && stBent[0].shape == .lShape && stBent[0].flightSteps == [8, 5] && stBent[0].turnsRight,
      "two rows meeting at a corner are an L: \(stBent.map { "\($0.shape) \($0.flightSteps)" })")
var stWideLines: [(Vec2, Vec2)] = stRow(0, 2.5, every: 0.3)
stWideLines += stColumn(0, 2.4, [0.6, 1.2, 1.3])
let stWide = StairFinder.find(stWideLines)
check(stWide.count == 1 && stWide[0].shape == .uShape && close(stWide[0].width, 1.2), "steps drawn across both flights are a U: \(stWide.map(\.shape))")
var stArrowLines: [(Vec2, Vec2)] = stLines
stArrowLines.append((Vec2(1.6, 2.2), Vec2(1.6, 0.2)))
stArrowLines.append((Vec2(1.6, 0.2), Vec2(1.54, 0.35)))
stArrowLines.append((Vec2(1.6, 0.2), Vec2(1.66, 0.35)))
let stArrow = StairFinder.find(stArrowLines)
check(stArrow.first.map { close($0.start.y, 2.4) } == true, "the arrow points up")
let stSmall: [(Vec2, Vec2)] = stThreeLines.map { ($0.0 * 0.4, $0.1 * 0.4) }
check(StairFinder.find(stSmall).isEmpty, "steps of 12 cm are not stairs")
check(StairFinder.find(stSmall, anyScale: true).first.map { $0.shape == .threeFlights && close($0.width, 0.4) } == true,
      "without a scale, their evenness tells")
var stWound = Stair(id: "W", start: Vec2(0, 0), yaw: 0.4, width: 1, tread: 0.3, steps: 12, rise: 1.92, shape: .lShape)
stWound.winders = 3
check(stWound.stepList.count == 12 && stWound.flightSteps == [4, 5] && close(stWound.stepList.last!.top, 1.92), "winding steps climb the corner")
var stCorner = 0.0
for step in stWound.stepList where step.isWinder { stCorner += Geo.polygonArea(step.polygon) }
check(close(stCorner, 1), "they fill the corner, got \(stCorner)")
check(stWound.withWinders(nil).flightSteps == [4, 5] && stWound.withWinders(nil).steps == 10 && stWound.withWinders(nil).withWinders(3) == stWound.withWinders(3),
      "a landing in place of winding steps leaves the flights as they are")
check(close(stWound.riser, 0.16) && stWound.comfort.good && !stWound.withRiser(0.2).comfort.good, "16 cm is comfortable, 20 cm is not")
check(close(stWound.withRiser(0.15).rise, 1.8) && stWound.fitted(riser: 0.12).count == 16, "the step height sets the total, or the number of steps")
var stKept = stUp
check(close(stKept.withSteps(16).tread, 0.15), "a stair found in a drawing keeps its length when it gets more steps")
stKept.keepLength = false
check(close(stKept.withSteps(16).tread, 0.3), "unless told not to")
stWound.rail = .both
stWound.under = .slab
stWound.nosing = 0.02
let stWoundBack = try! JSONDecoder().decode(Stair.self, from: try! JSONEncoder().encode(stWound))
check(stWoundBack == stWound, "a stair's settings are saved")
var stBody = Model3D(name: "stairs")
stBody.addStair(stWound)
let stZ = stBody.parts.flatMap { $0.positions.map(\.z) }
let stTop: Double = stZ.max() ?? 0, stLow: Double = stZ.min() ?? -1
check(stBody.parts.count == 4 && stTop > 2.7 && stTop < 3 && stLow > -0.1, "steps, their edges, rails and an arrow: \(stBody.parts.map(\.name)) \(stLow) \(stTop)")
check(stBody.parts[0].positions.contains { $0.z > 0.3 && $0.z < 1.6 }, "its slab slopes under the steps")
stWound.under = .solid
check(stWound.blocks.allSatisfy { close($0.z0, 0) }, "a solid stair stands on the floor")

var (stPlan, stDesign) = eastRoom()
stPlan.stairs = [Stair.placed(at: Vec2(2, 2), yaw: 0.3, height: 3, id: "ST1")]
check(close(stPlan.stairs[0].center.x, 2) && close(stPlan.stairs[0].center.y, 2), "a placed stair sits where it was tapped")
let stPlanBack = try! JSONCoding.decoder.decode(FloorPlanData.self, from: try! JSONCoding.encoder.encode(stPlan))
check(stPlanBack.stairs.count == 1 && close(stPlanBack.stairs[0].yaw, 0.3), "stairs are saved with the plan")
check(!WhiteboxBuilder.build(stPlan).stairs.isEmpty && Model3D.project(stPlan, design: stDesign).groups.contains("Stairs")
      && !PlanDrawing.build(plan: stPlan, design: stDesign, stamp: stamp).shapes(in: PlanLayers.stair).isEmpty, "stairs reach the model and the drawing")
var stScan = stDesign
stScan.put(PlanItem(code: "I-900", typeId: "fu.stairs", position: Vec3(1, 1, 0), rotation: 90, size: Vec3(3, 1, 2.7), source: "scan"))
var stScanPlan = stPlan
check(Stair.adopt(plan: &stScanPlan, design: &stScan) == 1 && stScanPlan.stairs.count == 2 && stScan.items.allSatisfy { $0.typeId != "fu.stairs" }
      && close(stScanPlan.stairs[1].width, 1) && stScanPlan.stairs[1].source == "detected", "stairs seen by the scanner become stairs of the plan")

// The survey's layers, and the drawing editor's layers and details
let svLayers = PlanLayers.survey(stPlan, stDesign)
check(svLayers.first { $0.id == PlanLayers.wall }?.members.count == stPlan.walls.count
      && svLayers.contains { $0.id == PlanLayers.stair } && svLayers.contains { $0.id == PlanLayers.ceiling }
      && svLayers.flatMap(\.members).filter { $0.kind == .item }.count == stDesign.items.count, "the survey lists its real layers and what is on them")
check(Model3D.project(stPlan, design: stDesign).parts.allSatisfy { p in p.info.contains { $0.0 == "layer" } }, "every part of the model knows its layer")
var lyDrawing = wnOpen
check(DrawingEdit.mergeLayer("WALLS", into: "WIN", removing: true, in: &lyDrawing) == 2 && lyDrawing.layers.count == 1
      && lyDrawing.entities.allSatisfy { $0.layer == "WIN" }, "a layer moves into another")
check(DrawingEdit.renameLayer("WIN", to: "Glass", in: &lyDrawing) && lyDrawing.settings3D("Glass").above == .open, "a renamed layer keeps its 3D settings")
check(!DrawingEdit.renameLayer("Glass", to: " ", in: &lyDrawing), "a layer keeps its name when the new one is empty")
var lyOnly = wnDrawing
DrawingEdit.showOnly("WIN", in: &lyOnly)
check(lyOnly.visibleLayerIds == ["WIN"], "only the chosen layer stays visible")
let dtLine = DrawingEdit.details([0], in: wnDrawing)
check(dtLine.contains { $0.value.hasPrefix("2.000") } && dtLine.contains { $0.value == "WALLS" }, "a line shows its length and layer: \(dtLine.map(\.value))")
check(Set(dtLine.map(\.id)).count == dtLine.count, "each detail appears once")
let dtCircle = CADDrawing(name: "c", source: .dxf, metresPerUnit: 1, layers: [], entities: [.circle(Vec2(0, 0), radius: 1, layer: "0")])
check(DrawingEdit.details([0], in: dtCircle).contains { $0.value.hasPrefix("3.14 ") }, "a circle shows its area")
check(DrawingEdit.details([0, 1, 2], in: wnDrawing).contains { $0.value == "3" }, "several elements show their totals")
var (rePlan, reDesign) = eastRoom()
RoomEdit.setHeight("R1", 3.0, plan: &rePlan, design: &reDesign)
check(rePlan.rooms[0].height == 3 && rePlan.walls.allSatisfy { $0.height == 3 }, "a room's height takes its walls with it")
RoomEdit.delete("R1", plan: &rePlan, design: &reDesign)
check(rePlan.rooms.isEmpty && rePlan.walls.isEmpty && rePlan.openings.isEmpty, "a deleted room takes its own walls and openings")
check(reDesign.items.isEmpty, "a deleted room takes what is in it")
print("PASS windows, stairs, layers and details")

var (m3Plan, m3Design) = eastRoom()
let m3Socket = m3Design.items.first { $0.typeId == "el.so1" }!
let m3PanelPoint = PlacementEngine.point(on: m3Plan.wall("W04")!, offset: 0.5)
let m3Panel = PlanItem(code: "E-100", typeId: "el.db", position: Vec3(m3PanelPoint.x, m3PanelPoint.y, 1.6), wallId: "W04", roomId: "R1")
m3Design.put(m3Panel)
m3Design.routes.append(TradeRoute(code: "C-01", layer: .power, startId: m3Panel.id, endId: m3Socket.id, waypoints: [],
                                  elevation: 2.4, diameterMM: 20))
let m3Project = Model3D.project(m3Plan, design: m3Design)
let m3Groups = m3Project.groups
check(m3Groups.contains("Walls") && m3Groups.contains("Floors") && m3Groups.contains("Doors") && m3Groups.contains("Windows")
      && m3Groups.contains("Furnishing") && m3Groups.contains("Electrical/Power") && m3Groups.contains("Electrical/Power routes"),
      "project model has the building, every trade and the routes: \(m3Groups)")
let m3SocketPart = m3Project.parts.first { p in p.info.contains { $0.0 == "catalog_id" && $0.1 == "el.so1" } }
check(m3SocketPart?.info.contains { $0.0 == "room" && $0.1 == "Bedroom 2" } == true
      && m3SocketPart?.info.contains { $0.0 == "centre_height_mm" && $0.1 == "300" } == true
      && m3SocketPart?.info.contains { $0.0 == "status" && $0.1 == "existing" } == true, "element details carried")
check(m3SocketPart?.positions.allSatisfy { $0.x >= 4.119 } == true, "a wall element sits on the room side of its wall")
let m3RoutePart = m3Project.parts.first { $0.group == "Electrical/Power routes" }
check(m3RoutePart?.info.contains { $0.0 == "from" && $0.1 == "E-100" } == true && (m3RoutePart?.positions.count ?? 0) == 24,
      "a route is three tubes: up, along, down")
let m3GLB = m3Project.glb()
check(m3GLB.count > 100 && m3GLB.prefix(4) == Data([0x67, 0x6C, 0x54, 0x46]), "GLB written")
let m3JSONLength = Int(m3GLB[12]) | Int(m3GLB[13]) << 8 | Int(m3GLB[14]) << 16 | Int(m3GLB[15]) << 24
let m3JSON = try! JSONSerialization.jsonObject(with: m3GLB.subdata(in: 20..<(20 + m3JSONLength))) as! [String: Any]
let m3Nodes = m3JSON["nodes"] as! [[String: Any]]
check(m3Nodes.contains { (($0["extras"] as? [String: Any])?["catalog_id"] as? String) == "el.so1" }, "element details in the GLB")
check(m3Nodes.contains { ($0["name"] as? String) == "Electrical/Power" && $0["children"] != nil }, "GLB collections")
let m3OBJ = m3Project.obj(materialFile: "model.mtl")
check(m3OBJ.obj.contains("g Electrical_Power") && m3OBJ.obj.contains("# code: E-100") && m3OBJ.mtl.contains("newmtl Wall"),
      "OBJ groups, details and materials")
check(m3OBJ.obj.components(separatedBy: "\nf ").count - 1 == m3Project.triangleCount, "every triangle in the OBJ")
print("PASS 3D models")

// CAD symbols and real shapes for every element
for syItem in Catalog.items {
    let syShapes = PlanSymbolLibrary.sample(typeId: syItem.id, at: Vec2(0, 0))
    check(!syShapes.isEmpty, "a plan symbol for \(syItem.id)")
    let syParts = ItemShapes.parts(typeId: syItem.id, size: syItem.size, height: 1.0)
    check(!syParts.isEmpty && syParts.allSatisfy { $0.size.x > 0 && $0.size.y > 0 && $0.size.z > 0 }, "a 3D shape for \(syItem.id)")
}
func syPoints(_ shapes: [DrawingShape]) -> [Vec2] {
    shapes.flatMap { shape -> [Vec2] in
        switch shape {
        case .line(let a, let b): return [a, b]
        case .polyline(let p, _, _): return p
        case .circle(let c, let r, _): return [c + Vec2(r, 0), c - Vec2(r, 0), c + Vec2(0, r), c - Vec2(0, r)]
        case .arc(let c, let r, let a0, let a1):
            var sweep = a1 - a0
            while sweep <= 0 { sweep += 360 }
            return (0...12).map { k in let a = (a0 + sweep * Double(k) / 12) * .pi / 180; return c + Vec2(cos(a), sin(a)) * r }
        case .text(_, let at, _, _, _): return [at]
        }
    }
}
// A socket on the south wall of the test room: its symbol stands inside the room
let syPlan = testPlan()
let sySocket = PlanItem(code: "E-1", typeId: "el.so1", position: Vec3(1, 0, 0.3), wallId: "W1", roomId: "R1")
let sySocketPts = syPoints(PlanSymbolLibrary.shapes(for: sySocket, in: syPlan))
check(sySocketPts.allSatisfy { $0.y >= -1e-9 } && sySocketPts.contains { $0.y > 0.1 }, "a wall symbol faces into the room")
let syEast = PlanItem(code: "E-2", typeId: "el.sw1", position: Vec3(4, 1.5, 1.2), wallId: "W2", roomId: "R1")
check(syPoints(PlanSymbolLibrary.shapes(for: syEast, in: syPlan)).allSatisfy { $0.x <= 4 + 1e-9 }, "on the east wall it faces west")
// A bed drawn to size, its head at the nearer wall whichever way it was turned
let syBed = PlanItem(code: "U-1", typeId: "fu.bed", position: Vec3(2, 1.0, 0), rotation: 180)
let syBedPts = syPoints(PlanSymbolLibrary.shapes(for: syBed, in: syPlan))
let syMinX = syBedPts.map(\.x).min()!, syMaxX = syBedPts.map(\.x).max()!
check(abs((syMaxX - syMinX) - 1.6) < 0.01, "a bed is drawn to its width")
check(PlanSymbolLibrary.placement(of: syBed, in: syPlan).inward.y > 0.9, "the bed's front faces away from the wall it stands on")
// 3D: the socket's shape stays on the room side and is made of several surfaces
let syMeshes = ItemShapes.meshes(for: sySocket, in: syPlan)
check(syMeshes.count >= 2 && syMeshes.allSatisfy { m in m.part.positions.allSatisfy { $0.y >= -1e-9 } }
      && syMeshes.allSatisfy { m in m.part.indices.allSatisfy { $0 >= 0 && $0 < m.part.positions.count } }, "3D shape on the room side")
let syLamp = ItemShapes.meshes(for: PlanItem(code: "E-3", typeId: "el.lceil", position: Vec3(2, 1.5, 2.7)), in: syPlan)
check(syLamp.contains { $0.tone == .glow } && syLamp.allSatisfy { m in m.part.positions.allSatisfy { $0.z <= 2.7 + 1e-9 } },
      "a ceiling light hangs under the ceiling and glows")
// Settings: sizes, colours and symbol sizes
check(DrawingColor(hex: "#3366CC")?.hex == "#3366CC" && DrawingColor(hex: "zz") == nil, "colours as hex")
let syLookBefore = TradeLook.current
TradeLook.current.sizes["fu.bed"] = Vec3(1.8, 2.0, 0.5)
TradeLook.current.colors[SystemLayer.power.rawValue] = "#112233"
TradeLook.current.symbolScale[Trade.electrical.rawValue] = 2
check(syBed.resolvedSize.x == 1.8 && Model3D.color(.power)?.hex == "#112233", "sizes and colours from Settings")
let syBigPts = syPoints(PlanSymbolLibrary.shapes(for: sySocket, in: syPlan))
check(syBigPts.map(\.y).max()! > sySocketPts.map(\.y).max()! * 1.9, "bigger symbols from Settings")
var sySettings = TradeSettings()
sySettings.look = TradeLook.current
let syBack = try! JSONDecoder().decode(TradeSettings.self, from: JSONEncoder().encode(sySettings))
check(syBack.look == TradeLook.current, "the look is saved with the settings")
TradeLook.current = syLookBefore
check(syBed.resolvedSize.x == 1.6, "standard sizes again")
print("PASS symbols and shapes")

// Runs: wiring model, auto routing, drawing and takeoff
let rtOld = try! JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "code": "R-001", "layer": "power",
    "startId": UUID().uuidString, "endId": UUID().uuidString, "waypoints": [], "elevation": 2.4, "diameterMM": 20])
let rtOldRoute = try! JSONDecoder().decode(TradeRoute.self, from: rtOld)
check(rtOldRoute.kind == .manual && !rtOldRoute.isAuto && !rtOldRoute.underFloor && rtOldRoute.conductors.isEmpty
      && rtOldRoute.quantity == 1, "runs from older files read as manual runs")
var rtWired = rtOldRoute
rtWired.conductors = WiringSettings.standardConductors(.sockets)
rtWired.kind = .sockets
let rtBack = try! JSONDecoder().decode(TradeRoute.self, from: JSONEncoder().encode(rtWired))
check(rtBack == rtWired && rtBack.conductorSummary == "3×2.5 mm²", "a run keeps its wires: \(rtBack.conductorSummary)")
check(RoutePlanner.nextNumber(after: [rtOldRoute, TradeRoute(code: "PR-012", layer: .drain, startId: UUID(), endId: UUID(), waypoints: [],
                                                             elevation: 0, diameterMM: 50)]) == 13, "run numbers continue after the highest")

// A room with a switch by the door, two lights, sockets, an AC, a panel and an IT box
let rtPlan = testPlan()
var rtDesign = TradeDesign()
func rtPut(_ typeId: String, _ p: Vec3, _ wall: String?) -> PlanItem {
    let item = PlanItem(code: rtDesign.newCode(for: Catalog.item(typeId).trade), typeId: typeId, position: p, wallId: wall, roomId: "R1")
    rtDesign.put(item)
    return item
}
let rtSwitch = rtPut("el.sw1", Vec3(2.6, 0, 1.2), "W1")
let rtLampA = rtPut("el.lceil", Vec3(1, 1.5, 2.7), nil)
let rtLampB = rtPut("el.lceil", Vec3(3, 1.5, 2.7), nil)
let rtSocketA = rtPut("el.so1", Vec3(1, 3, 0.3), "W3")
let rtSocketB = rtPut("el.so2", Vec3(0, 1.5, 0.3), "W4")
let rtACSwitch = rtPut("el.swac", Vec3(4, 0.5, 1.2), "W2")
let rtAC = rtPut("el.acsplit", Vec3(4, 2, 2.3), "W2")
let rtPanel = rtPut("el.db", Vec3(0, 0.5, 1.6), "W4")
let rtData = rtPut("el.data", Vec3(3, 3, 0.3), "W3")
let rtData2 = rtPut("el.data", Vec3(3.6, 3, 0.3), "W3")
let rtRouter = rtPut("el.router", Vec3(0, 2.6, 2.0), "W4")
let rtWiring = WiringSettings()
let rtOut = RoutePlanner.run(rtPlan, design: rtDesign, trade: .electrical, settings: rtWiring)
let rtD = rtOut.design
let rtBox = rtD.items.first { $0.typeId == "el.jb" }
check(rtOut.boxes == 1 && rtBox?.source == RoutePlanner.autoSource && rtBox.map { close($0.position.z, 2.7) } == true
      && rtBox.map { $0.position.y > 0.2 && abs($0.position.x - 2.6) < 0.01 } == true, "a room box in the ceiling by the door switch")
func rtRun(_ a: PlanItem, _ b: PlanItem) -> TradeRoute? {
    rtD.routes.first { Set([$0.startId, $0.endId]) == Set([a.id, b.id]) }
}
let rtLight = rtRun(rtSwitch, rtLampB) ?? rtRun(rtSwitch, rtLampA)
check(rtLight?.kind == .lighting && rtLight?.conductors.count == 2 && rtLight?.isAuto == true, "switch to light, 2 wires")
check(rtRun(rtLampA, rtLampB)?.kind == .lightingChain, "light to light")
check(rtRun(rtBox!, rtSwitch)?.kind == .switchFeed, "room box to the switch")
check(rtRun(rtACSwitch, rtAC)?.kind == .appliance && rtRun(rtACSwitch, rtAC)?.diameterMM == 25, "AC switch to the AC unit")
check(rtRun(rtACSwitch, rtPanel)?.kind == .applianceFeed, "AC switch to the panel")
check(rtRun(rtBox!, rtPanel)?.kind == .homeRun && rtRun(rtBox!, rtPanel)?.conductors.count == 5, "room box to the panel")
check(rtRun(rtData, rtRouter)?.kind == .data && rtRun(rtData, rtRouter)?.conductors.first?.cable == "Cat6", "IT outlet to the IT box")
let rtSocketRuns = rtD.routes.filter { $0.kind == .sockets }
check(rtSocketRuns.count == 2 && rtSocketRuns.contains { [$0.startId, $0.endId].contains(rtBox!.id) }
      && rtRun(rtSocketA, rtSocketB) != nil, "room box to the sockets and socket to socket")
let rtAuto = rtD.routes.filter(\.isAuto)
check(rtAuto.allSatisfy { r in
    let p = r.horizontalPath(in: rtD)
    return zip(p, p.dropFirst()).allSatisfy { abs($0.0.x - $0.1.x) < 1e-6 || abs($0.0.y - $0.1.y) < 1e-6 }
}, "runs go straight at right angles")
check(rtAuto.allSatisfy { close($0.elevation, 2.7) && !$0.underFloor }, "runs go up into the ceiling")
let rtDataA = rtRun(rtData, rtRouter)!.horizontalPath(in: rtD), rtDataB = rtRun(rtData2, rtRouter)!.horizontalPath(in: rtD)
check(zip(rtDataA, rtDataA.dropFirst()).contains { a in zip(rtDataB, rtDataB.dropFirst()).contains { RouteDrawing.overlap(a.0, a.1, $0.0, $0.1) } },
      "runs to the same box share a path")

// Laying again keeps the user's runs and does not double them
var rtMine = rtD
rtMine.put(TradeRoute(code: rtMine.newRouteCode(for: .power), layer: .power, startId: rtSocketA.id, endId: rtData.id, waypoints: [],
                      elevation: 0.3, diameterMM: 20, kind: .manual, conductors: WiringSettings.standardConductors(.manual)))
if let i = rtMine.routes.firstIndex(where: { $0.kind == .lightingChain }) { rtMine.routes[i].isAuto = false; rtMine.routes[i].diameterMM = 20 }
let rtAgain = RoutePlanner.run(rtPlan, design: rtMine, trade: .electrical, settings: rtWiring)
check(rtAgain.kept == 2 && rtAgain.design.routes.count == rtD.routes.count + 1 && rtAgain.boxes == 0
      && rtAgain.design.routes.filter { $0.kind == .lightingChain }.count == 1
      && rtAgain.design.items.filter { $0.typeId == "el.jb" }.count == 1, "laying again keeps manual and changed runs")
check(RoutePlanner.clear(rtAgain.design, trade: .electrical).routes.count == 2
      && RoutePlanner.clear(rtD, trade: .electrical).items.allSatisfy { $0.typeId != "el.jb" }, "auto runs and their boxes removed")

// Settings: under the floor, turned off, conduit size
var rtFloorSettings = WiringSettings()
rtFloorSettings.underFloor[CircuitKind.sockets.rawValue] = true
rtFloorSettings.disabled[CircuitKind.data.rawValue] = true
rtFloorSettings.conduitMM[CircuitKind.lighting.rawValue] = 20
let rtFloor = RoutePlanner.run(rtPlan, design: rtDesign, trade: .electrical, settings: rtFloorSettings).design
check(rtFloor.routes.filter { $0.kind == .sockets }.allSatisfy { $0.underFloor && $0.elevation == 0 }
      && !rtFloor.routes.contains { $0.kind == .data } && rtFloor.routes.first { $0.kind == .lighting }?.diameterMM == 20,
      "under the floor, turned off and conduit size from Settings")
let rtWiringBack = try! JSONDecoder().decode(WiringSettings.self, from: JSONEncoder().encode(rtFloorSettings))
check(rtWiringBack == rtFloorSettings && (try! JSONDecoder().decode(WiringSettings.self, from: Data("{}".utf8))) == WiringSettings(),
      "run settings saved and read")

// Takeoff: wires by size and colour with the slack in both boxes
let rtWires = Takeoff.wireSection(design: rtD, slack: 0.3)!
let rtRed15 = rtD.routes.filter { $0.conductors.contains { $0.sizeMM2 == 1.5 && $0.color == .red } }
    .reduce(0.0) { sum, r in sum + (r.length(in: rtD) + 0.6) * Double(r.conductors.filter { $0.sizeMM2 == 1.5 && $0.color == .red }.count) }
check(rtWires.rows.first { $0.id == "wire.1.5.red" }.map { close($0.quantity, rtRed15, 1e-6) } == true, "1.5 mm² red wire metres")
check(rtWires.rows.contains { $0.id == "cable.Cat6" } && rtWires.rows.contains { $0.id == "wire.2.5.yellowGreen" }, "cables and earth wire counted")
let rtSections = Takeoff.sections(for: .electrical, plan: rtPlan, design: rtD, settings: TradeSettings())
check(rtSections.contains { $0.id == "electrical.wires" } && rtSections.first { $0.id == "electrical.pipes" }?.rows.contains { $0.id == "kind.homeRun" } == true,
      "takeoff has wires and runs by purpose")

// Drawing: lanes side by side, a slash per wire, dashes under the floor, risers
let rtA = TradeRoute(code: "R-1", layer: .power, startId: rtSocketA.id, endId: rtPanel.id, waypoints: [Vec2(1, 2), Vec2(0.5, 2)],
                     elevation: 2.7, diameterMM: 20, conductors: WiringSettings.standardConductors(.sockets))
var rtB = rtA
rtB.id = UUID(); rtB.code = "R-2"; rtB.startId = rtSocketB.id
var rtTwo = rtDesign
rtTwo.routes = [rtA, rtB]
let rtLanes = RouteDrawing.lanes(rtTwo.routes, in: rtTwo)
let rtLaneA = rtLanes[rtA.id]!, rtLaneB = rtLanes[rtB.id]!
check(rtLaneA.contains { a in a.y == 2 } && rtLaneB.contains { b in abs(b.y - 2 - RouteDrawing.laneGap) < 1e-6 || abs(b.y - 2 + RouteDrawing.laneGap) < 1e-6 },
      "runs sharing a stretch are drawn side by side: \(rtLaneB)")
let rtShapes = RouteDrawing.shapes(rtA, path: rtLaneA, in: rtTwo)
let rtSlashes = rtShapes.filter { if case .line = $0 { return true } else { return false } }.count
let rtRisers = rtShapes.filter { if case .circle(_, _, false) = $0 { return true } else { return false } }.count
check(rtSlashes == 3 && rtRisers == 2 && rtShapes.contains { if case .text(let t, _, _, _, _) = $0 { return t.contains("3×2.5") } else { return false } },
      "a slash per wire, risers and the label")
var rtUnder = rtA
rtUnder.underFloor = true; rtUnder.elevation = 0
check(RouteDrawing.shapes(rtUnder, path: rtLaneA, in: rtTwo).filter { if case .line = $0 { return true } else { return false } }.count > 10,
      "under the floor drawn dashed")
check(RouteDrawing.path3D(rtA, lane: rtLaneA, in: rtTwo).first == rtSocketA.position, "3D run starts at the element")

// The building's direction: a plan turned 30° is routed at 30°
var rtTurned = testPlan()
let rtC = cos(Double.pi / 6), rtS = sin(Double.pi / 6)
func rtTurn(_ p: Vec2) -> Vec2 { Vec2(p.x * rtC - p.y * rtS, p.x * rtS + p.y * rtC) }
for i in rtTurned.walls.indices { rtTurned.walls[i].start = rtTurn(rtTurned.walls[i].start); rtTurned.walls[i].end = rtTurn(rtTurned.walls[i].end) }
check(close(RoutePlanner.buildingAngle(rtTurned), Double.pi / 6, 1e-6) && close(RoutePlanner.buildingAngle(rtPlan), 0, 1e-9), "building direction")

// Plumbing: valve to the points, heater to the hot points, fittings to the floor drain and the chamber
var rtWet = TradeDesign()
func rtWetPut(_ typeId: String, _ p: Vec3, _ wall: String?) -> PlanItem {
    let item = PlanItem(code: rtWet.newCode(for: .plumbing), typeId: typeId, position: p, wallId: wall, roomId: "R1")
    rtWet.put(item)
    return item
}
let rtValve = rtWetPut("pl.valve", Vec3(0, 1, 0.4), "W4")
let rtCold = rtWetPut("pl.cold", Vec3(1, 3, 0.6), "W3")
let rtMixer = rtWetPut("pl.mixer", Vec3(3, 3, 1.0), "W3")
let rtHeater = rtWetPut("pl.heater", Vec3(4, 2.5, 1.8), "W2")
let rtBasin = rtWetPut("pl.basin", Vec3(1.5, 3, 0.85), "W3")
let rtFloorDrain = rtWetPut("pl.floordrain", Vec3(2, 1.5, 0), nil)
let rtWC = rtWetPut("pl.wc", Vec3(3.5, 0.4, 0), nil)
let rtChamber = PlanItem(code: "P-99", typeId: "pl.manhole", position: Vec3(2, -1, 0))
rtWet.put(rtChamber)
let rtWetD = RoutePlanner.run(rtPlan, design: rtWet, trade: .plumbing, settings: WiringSettings()).design
func rtWetRun(_ a: PlanItem, _ b: PlanItem) -> TradeRoute? { rtWetD.routes.first { Set([$0.startId, $0.endId]) == Set([a.id, b.id]) } }
check(rtWetRun(rtValve, rtCold)?.layer == .coldWater && rtWetRun(rtValve, rtMixer)?.layer == .coldWater
      && rtWetRun(rtValve, rtHeater)?.layer == .coldWater && rtWetRun(rtHeater, rtMixer)?.layer == .hotWater, "water from the valve and the heater")
check(rtWetRun(rtBasin, rtFloorDrain)?.underFloor == true && rtWetRun(rtFloorDrain, rtChamber)?.kind == .drain
      && rtWetRun(rtWC, rtChamber)?.diameterMM == 110, "drains under the floor, WC 110 mm")
check(rtWetD.routes.allSatisfy { $0.layer.trade == .plumbing && $0.conductors.isEmpty }, "pipes carry no wires")
print("PASS runs")

// Cooling and power saving while scanning
let csDefault = CoolScanSettings()
let csCool = CoolScan.decide(.normal, lowPower: false, charging: false, settings: csDefault)
check(!csCool.active && csCool.dimTo == nil && csCool.photoInterval == 0.4 && !csCool.stopNow, "automatic: nothing eased while cool")
let csWarm = CoolScan.decide(.warm, lowPower: false, charging: false, settings: csDefault)
check(csWarm.active && csWarm.dimTo == 0.4 && csWarm.photosPerRoom == 15 && !csWarm.photosPaused && !csWarm.torchBlocked
      && !csWarm.finishRoomSoon && csWarm.canResume, "warm: dimmer screen and fewer photos")
let csLowPower = CoolScan.decide(.normal, lowPower: true, charging: false, settings: csDefault)
check(csLowPower.active, "Low Power Mode eases off too")
let csHot = CoolScan.decide(.hot, lowPower: false, charging: true, settings: csDefault)
check(csHot.finishRoomSoon && !csHot.stopNow && csHot.torchBlocked && csHot.photosPaused && !csHot.canResume && csHot.warnCharging,
      "hot: finish the room soon, torch and photos off, not cool enough to go on")
let csCritical = CoolScan.decide(.critical, lowPower: false, charging: false, settings: csDefault)
check(csCritical.stopNow && !csCritical.finishRoomSoon, "too hot: stop and rest now")
var csOff = csDefault
csOff.mode = .off
let csOffHot = CoolScan.decide(.critical, lowPower: true, charging: true, settings: csOff)
check(!csOffHot.active && !csOffHot.stopNow && !csOffHot.warnCharging && !csOffHot.canResume, "off: nothing changes")
var csAlways = csDefault
csAlways.mode = .always
csAlways.autoPause = false
csAlways.dimScreen = false
let csAlwaysHot = CoolScan.decide(.hot, lowPower: false, charging: false, settings: csAlways)
check(csAlwaysHot.active && csAlwaysHot.dimTo == nil && !csAlwaysHot.finishRoomSoon, "each option can be turned off")
check(CoolScan.useLightPreview(.normal, lowPower: false, settings: csAlways)
      && !CoolScan.useLightPreview(.normal, lowPower: false, settings: csDefault)
      && CoolScan.useLightPreview(.warm, lowPower: false, settings: csDefault), "light preview when easing off")
let csStore = UserDefaults(suiteName: "coolscan-test")!
csStore.removePersistentDomain(forName: "coolscan-test")
check(CoolScanSettings.load(csStore) == CoolScanSettings(), "defaults when nothing is saved")
csStore.set("always", forKey: CoolScanSettings.Key.mode)
csStore.set(false, forKey: CoolScanSettings.Key.lightPreview)
csStore.set(0.25, forKey: CoolScanSettings.Key.dimLevel)
let csLoaded = CoolScanSettings.load(csStore)
check(csLoaded.mode == .always && !csLoaded.lightPreview && csLoaded.dimLevel == 0.25 && csLoaded.autoPause, "settings read back")
print("PASS cooling")

// North and lining the camera up with two corners
var naNorth = NorthEstimate()
for (i, deg) in [80.0, 100, 92, 88, 95, 85, 90, 91, 89].enumerated() { naNorth.add(angle: deg * .pi / 180, weight: i == 0 ? 0.5 : 1) }
check(close(naNorth.angle! * 180 / .pi, 90, 0.8) && naNorth.isReliable && naNorth.spreadDegrees < 10, "north from compass readings")
check(close(naNorth.bearing(of: Vec2(1, 0))!, 90, 1) && close(naNorth.bearing(of: Vec2(0, -1))!, 180, 1), "bearings from north")
check(SpatialAlign.compassName(350) == tr("north", "الشمال") && SpatialAlign.compassName(100) == tr("east", "الشرق"), "compass names")
var naScattered = NorthEstimate()
for deg in stride(from: 0.0, to: 360, by: 40) { naScattered.add(angle: deg * .pi / 180) }
check(!naScattered.isReliable, "scattered readings are not trusted")
let naTurned = naNorth.turned(by: -0.7)
check(close(naTurned.angle!, naNorth.angle! - 0.7, 1e-9) && close(naTurned.spreadDegrees, naNorth.spreadDegrees, 1e-9), "north turned into the plan's axes")
var naMerged = naNorth
naMerged.merge(naNorth)
check(naMerged.samples == 18 && close(naMerged.angle!, naNorth.angle!, 1e-9), "sessions add up")
var naHeavy = NorthEstimate()
for _ in 0..<800 { naHeavy.add(angle: 0) }
check(naHeavy.weight <= NorthEstimate.maxWeight && close(naHeavy.angle!, 0, 1e-9), "old readings fade")

let naTrue = PlanPlacement(yaw: 0.7, origin: Vec2(2, -1))
let naFit = PlanPlacement.fit(plan: Vec2(0, 0), Vec2(4, 0), found: naTrue.apply(Vec2(0, 0)), naTrue.apply(Vec2(4, 0)))
check(close(naFit.yaw, 0.7, 1e-9) && close(naFit.origin.x, 2, 1e-9) && close(naFit.origin.y, -1, 1e-9), "two points give the turn and shift")
let naPoint = Vec2(1.3, 2.2)
check(close(naTrue.inverse(naTrue.apply(naPoint)).x, 1.3, 1e-9) && close(naTrue.inverse(naTrue.apply(naPoint)).y, 2.2, 1e-9), "placement inverse")

let naPlan = testPlan()
let naSouth = naPlan.wall("W1")!
let naEnds = SpatialAlign.face(of: naSouth, in: naPlan.rooms[0])
check(naEnds.left == Vec2(4, 0) && naEnds.right == Vec2(0, 0) && naEnds.outward == Vec2(0, -1), "left and right ends facing the wall from inside")
// The same wall from a room south of it: a wall thickness further out, ends swapped
let naNeighbour = FloorPlanData.Room(id: "R2", name: "South", category: "bedroom",
                                     floorPolygon: [Vec2(0, -3.12), Vec2(4, -3.12), Vec2(4, -0.12), Vec2(0, -0.12)], height: 2.7, area: 0)
let naOther = SpatialAlign.face(of: naSouth, in: naNeighbour)
check(close(naOther.left.x, 0, 1e-9) && close(naOther.left.y, -0.12, 1e-9) && close(naOther.right.x, 4, 1e-9)
      && naOther.outward == Vec2(0, 1), "a shared wall seen from the other room")
let naResult = SpatialAlign.align(face: naEnds, left: naTrue.apply(naEnds.left), right: naTrue.apply(naEnds.right), expectedYaw: 0.65)
check(close(naResult.placement.yaw, 0.7, 1e-9) && close(naResult.lengthError, 0, 1e-9) && naResult.isGood, "aligned on the south wall")
let naShort = SpatialAlign.align(face: naEnds, left: naTrue.apply(Vec2(4, 0)), right: naTrue.apply(Vec2(3.5, 0)))
check(!naShort.isGood && close(naShort.lengthError, -3.5, 1e-9), "a wrong wall shows in the length")
let naWrongWay = SpatialAlign.align(face: naEnds, left: naTrue.apply(naEnds.left), right: naTrue.apply(naEnds.right), expectedYaw: 0.7 + .pi / 2)
check(!naWrongWay.isGood, "north disagrees with a wall at right angles")
// Standing in the room facing south, in a session where the plan is turned by 0.7
let naFacingSouth = naTrue.applyDirection(Vec2(0, -1))
let naFaces = naPlan.walls.map { SpatialAlign.face(of: $0, in: naPlan.rooms[0]) }
check(SpatialAlign.facingWall(naFaces, cameraDirection: naFacingSouth, yaw: 0.7)?.face.wallId == "W1", "the wall the camera faces")
let naTurn = SpatialAlign.turn(toFace: SpatialAlign.face(of: naPlan.wall("W2")!, in: naPlan.rooms[0]), cameraDirection: naFacingSouth, yaw: 0.7)
check(close(naTurn, .pi / 2, 1e-9), "turn left to face the east wall")
check(close(SpatialAlign.northAngle(cameraDirection: Vec2(1, 0), bearing: .pi / 2), .pi / 2, 1e-9), "north from a camera facing east")
check(close(SpatialAlign.expectedYaw(northOnPlan: 1.2, northInSession: 1.9), 0.7, 1e-9), "expected turn from north")
check(close(SpatialAlign.wrap(3 * .pi), .pi, 1e-9) && close(SpatialAlign.wrap(-3.5 * .pi), 0.5 * .pi, 1e-9), "angles wrap")

// Chaining placements, as when ARKit moves the plan's anchor
let naMove = PlanPlacement(yaw: -0.3, origin: Vec2(0.4, 1.1))
check((naMove.after(naTrue).apply(naPoint) - naMove.apply(naTrue.apply(naPoint))).length < 1e-9
      && (naTrue.inverted.apply(naTrue.apply(naPoint)) - naPoint).length < 1e-9
      && naTrue.after(naTrue.inverted).difference(.identity).shift < 1e-9, "placements chain and undo")

// Locking on the wall surfaces the camera sees: the taps were 2° and 7 cm off
func naSeen(_ id: String, in placement: PlanPlacement) -> SpatialAlign.SeenWall {
    let f = SpatialAlign.face(of: naPlan.wall(id)!, in: naPlan.rooms[0])
    return SpatialAlign.SeenWall(center: placement.apply((f.left + f.right) * 0.5),
                                 direction: placement.applyDirection((f.right - f.left).normalized), length: f.length * 0.8)
}
let naOff = PlanPlacement(yaw: 0.7 + 2 * .pi / 180, origin: Vec2(2.06, -1.04))
let naInside = naTrue.apply(Vec2(2, 1.5))
let naBoth = SpatialAlign.refine(naOff, faces: naFaces, seen: [naSeen("W1", in: naTrue), naSeen("W2", in: naTrue)], camera: naInside)
check(naBoth != nil && naBoth!.walls == 2 && close(naBoth!.placement.yaw, 0.7, 1e-6)
      && (naBoth!.placement.origin - Vec2(2, -1)).length < 0.002, "two real walls fix the turn and the shift")
for p in [Vec2(0, 0), Vec2(4, 3), Vec2(1, 2.5)] {
    check((naBoth!.placement.apply(p) - naTrue.apply(p)).length < 0.002, "every corner lands on the real one")
}
let naOne = SpatialAlign.refine(naOff, faces: naFaces, seen: [naSeen("W1", in: naTrue)], camera: naInside)!
let naOneFace = SpatialAlign.face(of: naSouth, in: naPlan.rooms[0])
let naGap = naTrue.applyDirection(naOneFace.outward).dot(naOne.placement.apply(naOneFace.left) - naTrue.apply(naOneFace.left))
check(naOne.walls == 1 && close(naOne.placement.yaw, 0.7, 1e-6) && abs(naGap) < 0.002, "one real wall fixes its distance and angle")
var naFurniture = naSeen("W1", in: naTrue)
naFurniture.center = naFurniture.center + naTrue.applyDirection(Vec2(0, 0.5))
check(SpatialAlign.refine(naOff, faces: naFaces, seen: [naFurniture], camera: naInside) == nil, "a surface half a metre in front is not a wall")
check(SpatialAlign.refine(naOff, faces: naFaces, seen: [naSeen("W1", in: naTrue)], camera: naTrue.apply(Vec2(2, -1))) == nil,
      "the wall's other side is not matched from outside")
let naFarOff = PlanPlacement(yaw: 0.7 + 8 * .pi / 180, origin: Vec2(2, -1))
check(SpatialAlign.refine(naFarOff, faces: naFaces, seen: [naSeen("W1", in: naTrue), naSeen("W2", in: naTrue)], camera: naInside) == nil,
      "too big a turn is not taken")

var naSaved = naPlan
naSaved.north = naNorth
let naData = try! JSONEncoder().encode(naSaved)
let naBack = try! JSONDecoder().decode(FloorPlanData.self, from: naData)
check(naBack.north?.samples == naNorth.samples && close(naBack.north!.angle!, naNorth.angle!, 1e-9)
      && close(naBack.north!.weight, naNorth.weight, 1e-9), "north is saved with the plan")
check(try! JSONDecoder().decode(FloorPlanData.self, from: JSONEncoder().encode(naPlan)).north == nil, "plans without north still open")
check(PlanDrawing.build(plan: naSaved, design: TradeDesign(), stamp: stamp).shapes(in: PlanLayers.north).count == 4
      && PlanDrawing.build(plan: naPlan, design: TradeDesign(), stamp: stamp).shapes(in: PlanLayers.north).isEmpty
      && PlanDrawing.build(plan: { var p = naPlan; p.north = naScattered; return p }(), design: TradeDesign(), stamp: stamp)
        .shapes(in: PlanLayers.north).isEmpty, "north arrow in the drawing only when north is known")
print("PASS north and quick alignment")
// MARK: - Lighting
let liMade = Photometry.made(beam: 40, field: 70, shape: .down)
check(close(liMade.beam, 40, 1.5) && close(liMade.field, 70, 2.5), "a made lamp keeps its angles")
check(Photometry.made(beam: 360, field: 360, shape: .round).beam == 360, "a bare bulb shines all around")
let liIES = try! Photometry.read(Data(BuiltInLights.photometry("std:spot38")!.iesText().utf8), fileName: "spot.ies")
check(close(liIES.lumens, 600, 12) && close(liIES.beam, 38, 2) && close(liIES.watts, 7, 0.01) && liIES.format == .ies, "IES file written and read")
let liText = "IESNA:LM-63-1995\r\n[MANUFAC] Maker\r\n[LUMINAIRE] Asymmetric 3000K\r\nTILT=NONE\r\n1 1000 2.0 3 2 1 2 0.1 0.6 0\r\n1.0 1.0 18.5\r\n0 45 90\r\n0 90\r\n"
    + "100 50 0\r\n100, 20, 0\r\n"
let liAsym = try! Photometry.read(Data(liText.utf8), fileName: "a.ies")
check(liAsym.planes == [0, 90, 180, 270] && close(liAsym.value(plane: 0, gamma: 45), 100) && close(liAsym.value(plane: 270, gamma: 45), 40)
      && close(liAsym.value(plane: 45, gamma: 45), 70) && liAsym.name == "Asymmetric 3000K" && liAsym.kelvin == 3000 && close(liAsym.length, 0.6),
      "IES quarter turn mirrored, multiplier taken")
func liLDT(symmetry: Int, planes: Int, rows: [[Double]], angles: [Double]) -> String {
    var l = ["Maker", "1", String(symmetry), String(planes), String(360 / Double(planes)), String(angles.count), "90", "", "Lamp, one", "X-1", "a.ldt", "", "600", "100", "50",
             "600", "100", "0", "0", "0", "0", "100", "100", "1.0", "0", "1", "1", "LED", "1500", "830", "1B", "14,5"]
    l += Array(repeating: "0", count: 10)
    l += (0..<planes).map { String(Double($0) * 360 / Double(planes)) }
    l += angles.map { String($0) }
    for r in rows { l += r.map { String($0).replacingOccurrences(of: ".", with: ",") } }
    return l.joined(separator: "\r\n")
}
let liAngles = (0...18).map { Double($0) * 10 }
let liCosine = liAngles.map { max(0, cos($0 * .pi / 180)) * 1000 / Double.pi }
let liRound = try! Photometry.read(Data(liLDT(symmetry: 1, planes: 24, rows: [liCosine], angles: liAngles).utf8), fileName: "a.ldt")
check(close(liRound.lumens, 1500, 30) && close(liRound.watts, 14.5) && liRound.kelvin == 3000 && liRound.name == "Lamp, one" && liRound.planes == [0],
      "EULUMDAT file read, decimal commas too")
let liLong = try! Photometry.read(Data(liLDT(symmetry: 4, planes: 8, rows: [liCosine, liCosine.map { $0 * 2 }, liCosine.map { $0 * 3 }], angles: liAngles).utf8), fileName: "b.ldt")
check(close(liLong.value(plane: 0, gamma: 0), 3 * 477.46, 2) && close(liLong.value(plane: 90, gamma: 0), 477.46, 1) && close(liLong.value(plane: 180, gamma: 0), 3 * 477.46, 2),
      "EULUMDAT turned so that 0 is along the lamp")
check((try? Photometry.read(Data("hello".utf8), fileName: "x.ies")) == nil && (try? Photometry.read(Data([0xff, 0xfe, 0]), fileName: "x.ldt")) == nil, "other files are refused")
let liTable = LightTable(liMade)
check(liTable.planeCount == 1 && liTable.values.count == LightTable.angleCount, "lookup table")

// Lamp settings saved with the project; older ones open without
var liItem = rtLampA
liItem.light = LightSpec(watts: 10, lumens: 900, kelvin: 4000, beam: 24, field: 40)
liItem.light?.ies = "a.ies"
let liBack = try! JSONDecoder().decode(PlanItem.self, from: JSONEncoder().encode(liItem))
check(liBack.light == liItem.light && (try! JSONDecoder().decode(PlanItem.self, from: JSONEncoder().encode(rtLampA))).light == nil, "lamp settings saved and read")
check((try! JSONDecoder().decode(LightSpec.self, from: Data("{\"watts\":5,\"shape\":\"?\"}".utf8))).lumens == 800, "lamp settings missing a value open")
var liWarm = LightSpec(), liCool = LightSpec()
liWarm.kelvin = 2700
liCool.kelvin = 6500
check(liWarm.rgb.r > liWarm.rgb.b && liCool.rgb.b > liCool.rgb.r, "warm is redder, cool is bluer")

// Circuits: a lamp lights only with its runs laid to a switch that is fed
let liOn = LightingCircuits.build(rtD)
check(liOn.lamps.count == 2 && liOn.lamps.allSatisfy { $0.problem == nil && $0.switches == [rtSwitch.id] }
      && liOn.lightSwitch(rtSwitch.id)?.gangs.first?.count == 2, "lamps work from their switch")
check(LightingCircuits.build(rtDesign).lamps.allSatisfy { $0.problem == .noSwitch }, "no runs, no light")
func liWithout(_ kind: CircuitKind) -> LightingCircuits.Problem? {
    var d = rtD
    d.routes.removeAll { $0.kind == kind }
    return LightingCircuits.build(d).lamp(rtLampA.id)?.problem
}
check(liWithout(.switchFeed) == .switchNotFed && liWithout(.homeRun) == .boxNotWired && liWithout(.lighting) == .noSwitch, "why a lamp stays dark")
var liNoPanel = rtD
liNoPanel.removeItem(rtPanel.id)
check(LightingCircuits.build(liNoPanel).lamp(rtLampA.id)?.problem == .noPanel, "no panel, no light")
var liBare = rtD
for i in liBare.routes.indices where liBare.routes[i].kind == .lighting { liBare.routes[i].conductors = [.wire(.neutral, .black, 1.5)] }
check(LightingCircuits.build(liBare).lamp(rtLampA.id)?.problem == .wires, "a run with no live wire")
var liState = LightingState()
check(liOn.levels(liState, design: rtD)[rtLampA.id] == 1, "on at first")
liState.off = [LightingCircuits.key(rtSwitch.id, 0)]
check(liOn.levels(liState, design: rtD)[rtLampA.id] == 0, "turned off at its switch")
liState = LightingState()
check(LightingCircuits.build(rtDesign).levels(liState, design: rtDesign).values.allSatisfy { $0 == 0 }, "dark without runs")
liState.needsRuns = false
check(LightingCircuits.build(rtDesign).levels(liState, design: rtDesign).values.allSatisfy { $0 == 1 }, "unless runs are not asked for")
let liStateBack = try! JSONDecoder().decode(LightingState.self, from: JSONEncoder().encode(liState))
check(liStateBack == liState && (try! JSONDecoder().decode(LightingState.self, from: Data("{}".utf8))) == LightingState(), "lighting state saved and read")

// Two-way switches and a double switch
var liTwo = rtDesign
liTwo.removeItem(rtSwitch.id)
func liPut(_ type: String, _ at: Vec3, _ wall: String) -> PlanItem {
    var item = PlanItem(code: "L-\(liTwo.items.count)", typeId: type, position: at)
    item.roomId = "R1"
    item.wallId = wall
    liTwo.put(item)
    return item
}
let liWayA = liPut("el.sw2way", Vec3(2.6, 0, 1.2), "W1"), liWayB = liPut("el.sw2way", Vec3(0, 2.5, 1.2), "W4")
let liTwoD = RoutePlanner.run(rtPlan, design: liTwo, trade: .electrical, settings: rtWiring).design
let liTwoC = LightingCircuits.build(liTwoD)
check(Set(liTwoC.lamp(rtLampA.id)?.switches ?? []) == Set([liWayA.id, liWayB.id]) && liTwoC.lamp(rtLampA.id)?.problem == nil, "two switches work one lamp")
var liFlip = LightingState()
liFlip.off = [LightingCircuits.key(liWayA.id, 0)]
check(liTwoC.levels(liFlip, design: liTwoD)[rtLampA.id] == 0, "off from one end")
liFlip.off.insert(LightingCircuits.key(liWayB.id, 0))
check(liTwoC.levels(liFlip, design: liTwoD)[rtLampA.id] == 1, "and on from the other")
var liDouble = rtDesign
if let i = liDouble.items.firstIndex(where: { $0.id == rtSwitch.id }) { liDouble.items[i].typeId = "el.sw2" }
let liDoubleC = LightingCircuits.build(RoutePlanner.run(rtPlan, design: liDouble, trade: .electrical, settings: rtWiring).design)
check(liDoubleC.lightSwitch(rtSwitch.id)?.gangs.map(\.count) == [1, 1], "a double switch has a lamp on each button")

// Lamps given to the buttons of a switch
var lkPlain = rtDesign
if let i = lkPlain.items.firstIndex(where: { $0.id == rtSwitch.id }) { lkPlain.items[i].typeId = "el.sw3" }
func lkPut(_ type: String, _ at: Vec3, _ wall: String?) -> PlanItem {
    var item = PlanItem(code: lkPlain.newCode(for: .electrical), typeId: type, position: at)
    item.roomId = "R1"
    item.wallId = wall
    lkPlain.put(item)
    return item
}
let lkLampC = lkPut("el.lspot", Vec3(2, 2.4, 2.7), nil)
let lkOther = lkPut("el.sw1", Vec3(0, 2.2, 1.2), "W4")
let lkLaid = RoutePlanner.run(rtPlan, design: lkPlain, trade: .electrical, settings: rtWiring).design
func lkGive(_ d: TradeDesign, _ lamp: UUID, _ choice: LampChoice) -> TradeDesign {
    LampLinks.apply([LampLinks.Change(lamps: [lamp], choice: choice)], to: d, plan: rtPlan, wiring: rtWiring)
}
func lkJoined(_ d: TradeDesign, _ a: UUID, _ b: UUID) -> Bool { d.routes.contains { Set([$0.startId, $0.endId]) == Set([a, b]) } }
var lkD = lkLaid
for (lamp, g) in [(rtLampA.id, 0), (rtLampB.id, 1), (lkLampC.id, 2)] { lkD = lkGive(lkD, lamp, .button(rtSwitch.id, g)) }
let lkC = LightingCircuits.build(lkD)
check(lkC.lightSwitch(rtSwitch.id)?.gangs == [[rtLampA.id], [rtLampB.id], [lkLampC.id]] && lkC.lamps.allSatisfy { $0.problem == nil }
      && lkC.lightSwitch(lkOther.id)?.allLamps == [], "three buttons, a lamp on each: \(lkC.lamps)")
check([rtLampA.id, rtLampB.id, lkLampC.id].allSatisfy { lkJoined(lkD, rtSwitch.id, $0) } && !lkD.routes.contains { $0.kind == .lightingChain }, "each button has its own wire")
check(lkLaid.routes.filter { $0.layer != .lighting }.allSatisfy { lkD.routes.contains($0) } && Set(lkD.routes.map(\.code)).count == lkD.routes.count,
      "the other runs stay as they were")
var lkState = LightingState()
lkState.off = [LightingCircuits.key(rtSwitch.id, 1)]
let lkLevels = lkC.levels(lkState, design: lkD)
check(lkLevels[rtLampA.id] == 1 && lkLevels[rtLampB.id] == 0 && lkLevels[lkLampC.id] == 1, "a button works its own lamp only")
// To another switch, to the same button, to none and back
let lkMoved = lkGive(lkD, rtLampB.id, .button(lkOther.id, 0)), lkMovedC = LightingCircuits.build(lkMoved)
check(lkMovedC.lamp(rtLampB.id)?.switches == [lkOther.id] && lkMovedC.lamp(rtLampB.id)?.problem == nil && !lkJoined(lkMoved, rtSwitch.id, rtLampB.id)
      && lkJoined(lkMoved, lkOther.id, rtLampB.id) && lkMovedC.lightSwitch(rtSwitch.id)?.gangs == [[rtLampA.id], [], [lkLampC.id]], "a lamp moves to another switch with its wire")
let lkSame = lkGive(lkD, rtLampB.id, .button(rtSwitch.id, 0)), lkSameC = LightingCircuits.build(lkSame)
check(Set(lkSameC.lightSwitch(rtSwitch.id)?.gangs.first ?? []) == Set([rtLampA.id, rtLampB.id]) && lkJoined(lkSame, rtLampA.id, rtLampB.id), "two lamps on one button follow one another")
let lkOff = LampLinks.toggle(rtLampB.id, on: rtSwitch.id, 1, in: lkD, plan: rtPlan, wiring: rtWiring), lkOffC = LightingCircuits.build(lkOff)
check(lkOffC.lamp(rtLampB.id)?.problem == .unlinked && !lkOff.routes.contains { [$0.startId, $0.endId].contains(rtLampB.id) }
      && RoutePlanner.run(rtPlan, design: lkOff, trade: .electrical, settings: rtWiring).design.routes.allSatisfy { ![$0.startId, $0.endId].contains(rtLampB.id) },
      "a lamp taken off its switch has no wire")
check(lkGive(lkOff, rtLampB.id, .button(rtSwitch.id, 1)).item(rtLampB.id)?.light?.choice == .button(rtSwitch.id, 1)
      && lkGive(lkD, lkLampC.id, .button(lkOther.id, 0)).item(lkLampC.id)?.light?.gang == nil, "a button is kept only where there are several")
check(lkGive(lkMoved, rtLampB.id, .automatic).item(rtLampB.id)?.light == nil, "automatic again")
// Laid again by the app, they stay as chosen
let lkAgain = LightingCircuits.build(RoutePlanner.run(rtPlan, design: lkD, trade: .electrical, settings: rtWiring).design)
check(lkAgain.lightSwitch(rtSwitch.id)?.gangs == [[rtLampA.id], [rtLampB.id], [lkLampC.id]], "laying the runs again keeps the buttons")
// Before any run is laid
let lkBare = lkGive(lkPlain, rtLampB.id, .button(rtSwitch.id, 2)), lkBareC = LightingCircuits.build(lkBare)
check(lkBare.routes.isEmpty && lkBareC.lamp(rtLampB.id)?.problem == .otherSwitch && lkBareC.lightSwitch(rtSwitch.id)?.lamps(2) == [rtLampB.id]
      && lkBareC.lightSwitch(rtSwitch.id)?.gangs[2] == [], "a lamp waits for its runs")
// Changing one lamp leaves the others on their buttons
let lkAuto = LightingCircuits.build(lkLaid)
if let s = lkAuto.lightSwitch(rtSwitch.id), let one = s.allLamps.first {
    let after = LightingCircuits.build(lkGive(lkLaid, one, .button(lkOther.id, 0)))
    check(s.gangs.indices.allSatisfy { g in after.lightSwitch(rtSwitch.id)?.gangs[g] == s.gangs[g].filter { $0 != one } }, "the other lamps stay on their buttons")
}
// Shared out: a kind to each button, then the same number to each
let lkSpread = LightingCircuits.build(LampLinks.spread(rtSwitch.id, in: lkGive(lkGive(lkD, rtLampA.id, .noSwitch), lkLampC.id, .button(rtSwitch.id, 1)), plan: rtPlan, wiring: rtWiring))
check(lkSpread.lightSwitch(rtSwitch.id)?.gangs.map(\.count) == [1, 1, 1] && lkSpread.lamps.allSatisfy { $0.problem == nil }, "lamps shared out over the buttons")
var lkDouble = rtSwitch
lkDouble.typeId = "el.sw2"
let lkFour = (0..<4).map { PlanItem(code: "S-\($0)", typeId: "el.lspot", position: Vec3(1, Double($0), 2.7)) }
check(LampLinks.shares(lkFour, of: lkDouble).map(\.count) == [2, 2] && LampLinks.shares(lkFour + [rtLampA], of: lkDouble).map(\.count).sorted() == [1, 4], "a kind of lamp to each button")
// A copy in the same room keeps its switch, and a lamp keeps it when its light is set back to the usual
var lkReset = lkD.item(rtLampA.id)!
lkReset.light?.watts = 99
lkReset.resetLight()
check(lkReset.light?.choice == .button(rtSwitch.id, 0) && lkReset.lightSpec.watts == 18, "the usual light again, on the same button")
check(LampLinks.caption(rtLampB.id, lkC, lkD) == rtSwitch.code + " · " + LampLinks.buttonName(1), "where a lamp is worked from")

// Time of day
check(DayLight.at(hour: 12).share > 0.9 && DayLight.at(hour: 23).share == 0 && DayLight.at(hour: 12, amount: 0).share == 0 && DayLight.at(hour: 23).sun == nil, "day and night")
check(DayLight.at(hour: 9, north: Vec2(0, 1)).sun!.x > 0 && DayLight.at(hour: 15, north: Vec2(0, 1)).sun!.x < 0 && DayLight.at(hour: 12).sun!.y < 0, "the sun goes from east to west, by the south")

// Light on the surfaces
check(RoomMap(plan).at(2, 1.5) == 0 && RoomMap(plan).at(2, -2) == RoomMap.outside && RoomMap(plan).at(1, -0.06) == RoomMap.wall, "which room a spot is in")
let liBaker = LightBaker(plan: rtPlan, design: rtD, points: 4000)
let liStart = Date()
liBaker.finishAll()
let liNight = LightingState()
let liLit = liBaker.colors(liNight, design: rtD)
check(liBaker.isDone && liLit.count == liBaker.mesh.count * 3 && liBaker.mesh.model.parts.reduce(0) { $0 + $1.positions.count } == liBaker.mesh.count, "every point of the model has its light")
let liRoom = liBaker.report(liNight, design: rtD).first!
check(liRoom.lamps == 2 && liRoom.working == 2 && liRoom.average > 60 && liRoom.average < 500 && close(liRoom.now, liRoom.average, 0.01) && liRoom.lowest > 10, "light of a room in lux")
// Straight under one lamp of 1600 lm over 120 degrees: about 1600 / 3 candela
let liOne = LightBaker(plan: rtPlan, design: rtDesign, points: 2000)
liOne.finishAll()
var liAll = LightingState()
liAll.needsRuns = false
check(close(liOne.report(liAll, design: rtDesign).first!.average, liRoom.average, 1), "the same with the runs left out")
var liDark = LightingState()
liDark.off = [LightingCircuits.key(rtSwitch.id, 0)]
check(liBaker.colors(liDark, design: rtD).allSatisfy { $0 == 0 }, "at night with the lamps off it is dark")
check(liBaker.colors(liNight, design: rtDesign).allSatisfy { $0 == 0 }, "and with no runs laid")
var liNoon = liDark
liNoon.hour = 12
liBaker.setSun(DayLight.at(hour: 12).sun)
liBaker.finishAll()
let liDay = liBaker.colors(liNoon, design: rtD)
check(liDay.contains { $0 > 100 } && liDay.allSatisfy { $0.isFinite && $0 >= 0 }, "daylight at noon")
// Turning a lamp down keeps what was worked out
var liDim = rtD
for i in liDim.items.indices where liDim.items[i].isLamp { liDim.items[i].light = LightSpec.standard("el.lceil"); liDim.items[i].light!.lumens = 800 }
let liKept = LightBaker(plan: rtPlan, design: liDim, points: 4000, reuse: liBaker)
check(liKept.isDone && close(liKept.report(liNight, design: liDim).first!.average, liRoom.average / 2, 0.5), "half the lumens, half the lux, at once")
for i in liDim.items.indices where liDim.items[i].isLamp { liDim.items[i].light!.beam = 30; liDim.items[i].light!.field = 50 }
let liNarrow = LightBaker(plan: rtPlan, design: liDim, points: 4000, reuse: liBaker)
check(!liNarrow.isDone, "another beam is worked out again")
liNarrow.finishAll()
check(liNarrow.report(liNight, design: liDim).first!.highest > 400, "a narrow beam is brighter under the lamp")
let liGLB = liBaker.mesh.model.glb()
check(liGLB.count > 10000 && liBaker.mesh.model.parts.allSatisfy { $0.info.contains { $0.0 == "v0" } }, "the lit model as a file")
print("PASS lighting (\(liBaker.mesh.count) points, \(String(format: "%.1f", Date().timeIntervalSince(liStart))) s, \(Int(liRoom.average)) lux)")
// MARK: - The viewer file: the package lights the model as the core does
struct VwSource: Decodable { var lamp: UUID?; var sky: Double; var count: Int }
struct VwLamp: Decodable { var id: UUID; var rgb: [Double]; var lumens: Double; var maintenance: Double; var level: Double; var switches: [UUID]; var gang: Int; var problem: String? }
struct VwMoment: Decodable { var id: String; var share: Double; var sunLux: Double; var skyLux: Double; var fillLux: Double; var sunRGB: [Double]; var skyRGB: [Double]; var given: [Float]? }
struct VwLayer: Decodable { var id: String }
struct VwSwitch: Decodable { var id: UUID; var gangs: [[UUID]] }
struct VwHead: Decodable {
    var points: Int; var chunks: [String: [Int]]; var meshLamps: [UUID]; var sources: [VwSource]; var lamps: [VwLamp]
    var moments: [VwMoment]; var layers: [VwLayer]; var switches: [VwSwitch]
}
let vwJob = ProjectViewer.Job(plan: rtPlan, design: rtD, points: 3000)
var vwSteps = 0
while !vwJob.isDone && vwSteps < 100_000 {
    vwJob.step(seconds: 0.05)
    vwSteps += 1
}
check(vwJob.isDone && vwJob.progress == 1, "the viewer's light is all worked out")
check(vwJob.suns["noon"] != nil && vwJob.suns["night"] == nil && vwJob.suns["dawn"] == nil, "the sun at the times it is up")
let vwStamp = ExportStamp(projectName: "Test", projectCreatedAt: Date(timeIntervalSince1970: 1_700_000_000))
let vwData = ProjectViewer.package(vwJob, plan: rtPlan, design: rtD, stamp: vwStamp, state: LightingState())
check(vwData.prefix(4) == Data("E3V1".utf8), "the package starts with its mark")
let vwLength = Int(vwData[4]) | Int(vwData[5]) << 8 | Int(vwData[6]) << 16 | Int(vwData[7]) << 24
check(vwLength % 4 == 0, "the chunks start on a multiple of four")
let vwHead = try! JSONDecoder().decode(VwHead.self, from: vwData.subdata(in: 8..<(8 + vwLength)))
let vwBody = vwData.subdata(in: (8 + vwLength)..<vwData.count)
func vwChunk(_ name: String) -> Data {
    guard let c = vwHead.chunks[name] else { return Data() }
    return vwBody.subdata(in: c[0]..<(c[0] + c[1]))
}
func vwList<T: FixedWidthInteger>(_ name: String, _ type: T.Type) -> [T] {
    let size = MemoryLayout<T>.size
    return vwChunk(name).withUnsafeBytes { raw in (0..<(raw.count / size)).map { raw.loadUnaligned(fromByteOffset: $0 * size, as: T.self) } }
}
check(vwHead.points == vwJob.baker.mesh.count && vwHead.chunks.values.allSatisfy { $0[0] % 4 == 0 }, "one light for each point of the model")
check(vwChunk("glb").prefix(4) == Data("glTF".utf8) && vwChunk("glb").count == vwJob.baker.mesh.model.glb().count, "the lit model in the file")
let vwSVG = String(decoding: vwChunk("svg"), as: UTF8.self)
check(vwSVG.hasPrefix("<svg") && vwSVG.contains("data-layer=\"A-WALL\"") && vwSVG.hasSuffix("</svg>") && vwHead.layers.contains { $0.id == "A-WALL" }, "the plan by its layers")
check(PlanDrawing.n(1.5) == "1.5" && PlanDrawing.n(-0.0004) == "0" && PlanDrawing.n(-2.05) == "-2.05" && PlanDrawing.n(3) == "3", "numbers of the plan")
check(ProjectViewer.unquantize(ProjectViewer.quantize(0.0123)) > 0.01229 && ProjectViewer.unquantize(ProjectViewer.quantize(0.0123)) < 0.01231 && ProjectViewer.quantize(0) == 0, "light kept to a few parts in ten thousand")

let vwRoom = vwList("room", Int16.self), vwUp = vwList("up", Int8.self), vwShade = vwList("shade", UInt8.self)
let vwBorrow = vwList("borrow", Int32.self), vwGlow = vwList("glow", Int32.self)
let vwPoints = vwList("points", UInt32.self), vwCast = vwList("cast", UInt16.self)
/// As the page works out a lamp's level
func vwLevel(_ l: VwLamp, _ off: Set<String>, _ needsRuns: Bool) -> Double {
    let own = min(max(l.level, 0), 1)
    if l.problem != nil {
        if needsRuns { return 0 }
        if l.switches.isEmpty { return own }
    }
    if l.switches.isEmpty { return needsRuns ? 0 : own }
    var on = true
    for id in l.switches where off.contains(id.uuidString + "/" + String(l.gang)) { on.toggle() }
    return on ? own : 0
}
/// As the page sums the light
func vwColors(_ off: Set<String>, _ moment: VwMoment) -> [Float] {
    let n = vwHead.points
    var o = [Float](repeating: 0, count: n * 3)
    var glow = [[Float]](repeating: [0, 0, 0], count: vwHead.meshLamps.count)
    var at = 0
    for s in vwHead.sources {
        let first = at
        at += s.count
        var c: [Float] = [0, 0, 0]
        if let id = s.lamp {
            guard let l = vwHead.lamps.first(where: { $0.id == id }) else { continue }
            let level = vwLevel(l, off, true)
            guard level > 0 else { continue }
            let power = l.lumens * level * min(max(l.maintenance, 0.1), 1)
            c = l.rgb.map { Float($0 * power) }
            if let k = vwHead.meshLamps.firstIndex(of: id) {
                let shine = 900 + 1600 * min(power / 1500, 1)
                glow[k] = l.rgb.map { Float($0 * shine) }
            }
        } else {
            let power = moment.skyLux * s.sky * 0.6
            guard power > 0 else { continue }
            c = moment.skyRGB.map { Float($0 * power) }
        }
        var p = 0
        for k in first..<(first + s.count) {
            p += Int(vwPoints[k])
            let e = ProjectViewer.unquantize(vwCast[k])
            o[p * 3] += e * c[0]
            o[p * 3 + 1] += e * c[1]
            o[p * 3 + 2] += e * c[2]
        }
    }
    if moment.share > 0 {
        let sunCast = vwList("sun." + moment.id, UInt8.self)
        let sun = Float(sunCast.count == n ? moment.sunLux : 0)
        let fill = Float(moment.fillLux), sky = Float(moment.skyLux)
        for v in 0..<n {
            let room = Int(vwRoom[v])
            if room == RoomMap.wall { continue }
            let up = Float(vwUp[v]) / 127, shade = Float(vwShade[v]) / 255
            var soft = fill * (0.75 + 0.25 * up)
            if room >= 0 { soft *= shade } else { soft += sky * (0.3 + 0.3 * up) }
            var straight: Float = 0
            if sun > 0 {
                straight = Float(sunCast[v]) / 255 * sun
                if room >= 0, let given = moment.given, room < given.count { straight += given[room] * sun * shade }
            }
            for k in 0..<3 { o[v * 3 + k] += soft * Float(moment.skyRGB[k]) + straight * Float(moment.sunRGB[k]) }
        }
    }
    for i in stride(from: 0, to: vwBorrow.count, by: 2) {
        let v = Int(vwBorrow[i]), from = Int(vwBorrow[i + 1])
        for k in 0..<3 { o[v * 3 + k] = o[from * 3 + k] }
    }
    for i in stride(from: 0, to: vwGlow.count, by: 2) {
        let v = Int(vwGlow[i]), g = glow[Int(vwGlow[i + 1])]
        if g[0] + g[1] + g[2] > 0 { for k in 0..<3 { o[v * 3 + k] = g[k] } }
    }
    return o
}
func vwSame(_ a: [Float], _ b: [Float], _ slack: Float) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 0.003 * abs($1) + slack }
}
let vwNight = vwHead.moments.first { $0.id == "night" }!
check(vwHead.moments.count == DayLight.moments.count && vwNight.share == 0, "the times of day, night without daylight")
check(vwSame(vwColors([], vwNight), vwJob.baker.colors(LightingState(), design: rtD), 0.01), "the page lights the lamps as the core does")
var vwOff = LightingState()
vwOff.off = [LightingCircuits.key(rtSwitch.id, 0)]
check(vwSame(vwColors(vwOff.off, vwNight), vwJob.baker.colors(vwOff, design: rtD), 0.01), "and turns them off by their switch")
let vwLevels = LightingCircuits.build(rtD).levels(LightingState(), design: rtD)
check(vwHead.lamps.allSatisfy { close(vwLevel($0, [], true), vwLevels[$0.id] ?? -1) }, "lamp levels as the core gives them")
var vwNoon = LightingState()
vwNoon.hour = 12
vwJob.baker.setSun(DayLight.at(hour: 12, amount: 1, north: rtPlan.north?.unit).sun)
vwJob.baker.finishAll()
let vwNoonMoment = vwHead.moments.first { $0.id == "noon" }!
check(vwNoonMoment.sunLux > 0 && vwNoonMoment.given != nil, "the sun at noon")
check(vwSame(vwColors([], vwNoonMoment), vwJob.baker.colors(vwNoon, design: rtD), 8), "and the daylight at noon as the core gives it")
let vwPage = ProjectViewer.page(title: "A <b>", script: "var a='</script>'", packed: "QUJD")
check(vwPage.hasPrefix("<!DOCTYPE html>") && vwPage.contains("A &lt;b&gt;") && vwPage.contains("<\\/script>'") && !vwPage.contains("'</script>'")
      && vwPage.contains("id=\"e3data\">QUJD</script>"), "the page around it")
print("PASS viewer file (\(vwData.count / 1024) KB, \(vwHead.sources.count) sources)")
print("ALL PASS")
