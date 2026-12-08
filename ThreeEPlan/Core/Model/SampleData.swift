import Foundation

/// Sample plan: living room + master bedroom + bathroom. Used on devices without LiDAR, in the simulator and in unit tests.
enum SampleData {
    /// Elements of every trade for the sample plan, placed with the same rules as the editor.
    static func design(for plan: FloorPlanData) -> TradeDesign {
        var d = TradeDesign()
        let s = TradeSettings()

        @discardableResult
        func onWall(_ type: String, _ wallId: String, _ offset: Double, _ status: ItemStatus = .proposed, height: Double? = nil) -> PlanItem? {
            guard let wall = plan.wall(wallId) else { return nil }
            var (draft, question) = PlacementEngine.begin(typeId: type, status: status, wall: wall, tapOffset: offset, tapHeight: height,
                                                          design: d, plan: plan, settings: s, source: "sample")
            if let q = question, case .nearDoor = q {
                (draft, question) = PlacementEngine.answerDoor(draft, snap: true, question: q, wall: wall, design: d, settings: s)
            }
            if let q = question, case .socketNearSwitch(let id, _) = q, let sw = d.item(id) {
                draft = PlacementEngine.answerSocket(draft, action: .shiftRight, switchItem: sw, wall: wall, settings: s)
            }
            guard case .success(let item) = PlacementEngine.finalize(draft, design: d, plan: plan, settings: s) else { return nil }
            PlacementEngine.commit(item, into: &d, partner: draft.groupWith)
            return item
        }

        func free(_ type: String, _ p: Vec2, _ status: ItemStatus = .proposed, rotation: Double = 0) {
            var item = PlacementEngine.makeFreeItem(typeId: type, status: status, at: p, design: d, plan: plan, source: "sample")
            item.rotation = rotation
            d.put(item)
        }

        // Living room: switch beside the door, sockets, TV point, split AC, panel and a 2×2 spot grid
        onWall("el.sw2", "W02", 2.3)
        let socket = onWall("el.so2", "W01", 0.7)
        onWall("el.so1", "W01", 3.6, .existing, height: 0.35)
        onWall("el.tv", "W04", 2.5)
        onWall("el.so2", "W04", 2.9)
        onWall("el.acsplit", "W03", 1.4)
        let panel = onWall("el.db", "W04", 3.3)
        if let room = plan.room("R1") {
            for p in PlacementEngine.lightGrid(room: room, rows: 2, columns: 2, angle: 0) { free("el.lspot", p) }
        }
        free("fu.sofa", Vec2(2.1, 3.05), .existing, rotation: 180)
        free("fu.coffeetable", Vec2(2.1, 2.1))
        free("cp.tvunit", Vec2(0.3, 2.5), .proposed, rotation: 90)

        // Bedroom
        onWall("el.sw1", "W07", 2.0)
        onWall("el.so1", "W06", 0.8)
        onWall("el.so1", "W06", 2.8)
        free("el.lceil", Vec2(5.8, 1.8))
        free("fu.bed", Vec2(6.4, 1.8), .proposed, rotation: 90)
        free("cp.wardrobe", Vec2(5.0, 3.3))

        // Bathroom
        free("pl.wc", Vec2(0.45, 5.15), .existing)
        onWall("pl.basin", "W08", 0.6, .existing)
        onWall("pl.heater", "W10", 0.6)
        onWall("pl.cold", "W08", 1.4)
        free("pl.floordrain", Vec2(0.9, 4.6))

        if let panel, let socket {
            d.put(TradeRoute(code: d.newRouteCode(for: .power), layer: .power, startId: panel.id, endId: socket.id,
                             waypoints: [Vec2(0.15, 0.15)], elevation: 2.55, diameterMM: 20))
        }

        d.put(RoomFinish(roomId: "R1", walls: "fin.plastic", ceiling: "fin.ceilpaint", floor: "fin.floortile"))
        d.put(RoomFinish(roomId: "R2", walls: "fin.plastic", ceiling: "fin.gypsum", floor: "fin.parquet"))
        d.put(RoomFinish(roomId: "R3", walls: "fin.walltile", ceiling: "fin.ceilpaint", floor: "fin.floortile"))
        return d
    }

    static func plan() -> FloorPlanData {
        typealias W = FloorPlanData.Wall
        func wall(_ id: String, _ rooms: [String], _ a: Vec2, _ b: Vec2) -> W {
            W(id: id, roomIds: rooms, start: a, end: b, length: 0, height: 2.7, thickness: 0.12,
              outward: Vec2(0, 0), measuredLength: nil, isCurved: false)
        }

        let rooms = [
            FloorPlanData.Room(id: "R1", name: RoomName.living, category: "livingRoom",
                               floorPolygon: [Vec2(0, 0), Vec2(4.2, 0), Vec2(4.2, 3.6), Vec2(0, 3.6)], height: 2.7, area: 0),
            FloorPlanData.Room(id: "R2", name: RoomName.masterBedroom, category: "bedroom",
                               floorPolygon: [Vec2(4.2, 0), Vec2(7.4, 0), Vec2(7.4, 3.6), Vec2(4.2, 3.6)], height: 2.7, area: 0),
            FloorPlanData.Room(id: "R3", name: RoomName.bathroom, category: "bathroom",
                               floorPolygon: [Vec2(0, 3.6), Vec2(1.8, 3.6), Vec2(1.8, 5.6), Vec2(0, 5.6)], height: 2.5, area: 0),
        ]

        var walls = [
            wall("W01", ["R1"], Vec2(0, 0), Vec2(4.2, 0)),
            wall("W02", ["R1", "R2"], Vec2(4.2, 0), Vec2(4.2, 3.6)),
            wall("W03", ["R1", "R3"], Vec2(4.2, 3.6), Vec2(0, 3.6)),
            wall("W04", ["R1"], Vec2(0, 3.6), Vec2(0, 0)),
            wall("W05", ["R2"], Vec2(4.2, 0), Vec2(7.4, 0)),
            wall("W06", ["R2"], Vec2(7.4, 0), Vec2(7.4, 3.6)),
            wall("W07", ["R2"], Vec2(7.4, 3.6), Vec2(4.2, 3.6)),
            wall("W08", ["R3"], Vec2(1.8, 3.6), Vec2(1.8, 5.6)),
            wall("W09", ["R3"], Vec2(1.8, 5.6), Vec2(0, 5.6)),
            wall("W10", ["R3"], Vec2(0, 5.6), Vec2(0, 3.6)),
        ]
        for i in walls.indices where walls[i].roomIds.contains("R3") { walls[i].height = 2.5 }
        walls[2].height = 2.7

        let openings = [
            FloorPlanData.Opening(id: "WIN1", kind: .window, wallId: "W01", centerOffset: 2.1, width: 1.4, height: 1.2, sillHeight: 0.9, isOpen: nil, style: .slidingWindow),
            FloorPlanData.Opening(id: "D1", kind: .door, wallId: "W02", centerOffset: 3.0, width: 0.9, height: 2.1, sillHeight: 0, isOpen: true, style: .swingDoor, hinge: .left),
            FloorPlanData.Opening(id: "D2", kind: .door, wallId: "W03", centerOffset: 3.4, width: 0.8, height: 2.1, sillHeight: 0, isOpen: false, style: .slidingDoor),
            FloorPlanData.Opening(id: "D3", kind: .door, wallId: "W04", centerOffset: 1.0, width: 1.0, height: 2.1, sillHeight: 0, isOpen: false, style: .swingDoor, hinge: .right),
            FloorPlanData.Opening(id: "WIN2", kind: .window, wallId: "W05", centerOffset: 1.6, width: 1.6, height: 1.5, sillHeight: 0.6, isOpen: nil, style: .casementWindow),
            FloorPlanData.Opening(id: "WIN3", kind: .window, wallId: "W09", centerOffset: 0.9, width: 0.6, height: 0.6, sillHeight: 1.5, isOpen: nil),
        ]

        // A manually tagged pilaster on the living room's east wall
        let columns = [
            FloorPlanData.Column(id: "C1", kind: .pilaster, center: Vec2(3.98, 0.9), width: 0.4, depth: 0.44,
                                 yaw: .pi / 2, height: 2.7, wallIds: [], source: "manual"),
        ]

        let annotations = [
            FloorPlanData.Annotation(id: "A1", number: 1, kind: .note, text: String(localized: "TV wall, 3 outlets"),
                                     position: Vec3(2.1, 3.55, 0.6), endPosition: nil, distance: nil, photos: [],
                                     cameraPosition: nil, cameraDirection: nil, createdAt: Date(timeIntervalSince1970: 1_760_000_000)),
        ]

        var meta = FloorPlanData.Meta.make(projectName: String(localized: "Sample floor plan"))
        meta.createdAt = Date(timeIntervalSince1970: 1_760_000_000)
        var plan = FloorPlanData(schemaVersion: 1, meta: meta, rooms: rooms, walls: walls, openings: openings,
                                 fixtures: [], annotations: annotations)
        plan.columns = columns
        plan.recomputeDerived()
        return plan
    }
}
