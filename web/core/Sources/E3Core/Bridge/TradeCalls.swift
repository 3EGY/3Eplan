import FoundationEssentials
import WASILibc

// Placing elements with the rules, runs, finishes and the takeoff

extension Bridge {
    private struct ItemIdIn: Decodable { var id: UUID }

    private struct AtIn: Decodable {
        var id: UUID
        var x: Double
        var y: Double
        var tolerance: Double?
        var grid: Double?
        var p: Vec2 { Vec2(x, y) }
        var step: Double { grid ?? 0 }
    }

    static func registerTrades(_ t: inout [String: Handler]) {
        registerPlacement(&t)
        registerItems(&t)
        registerRuns(&t)
        registerQuantities(&t)
    }

    private static var closeToWall: Refusal { Refusal(tr("Tap close to a wall", "اضغط قريبًا من الحائط")) }
    private static var insideRoom: Refusal { Refusal(tr("Tap inside a room", "اضغط داخل إحدى الغرف")) }

    private static func snapped(_ p: Vec2, _ step: Double) -> Vec2 {
        PlanGeometry.clamp(PlanGeometry.grid(p, step: step), bounds: Session.plan.bounds)
    }

    private static func nearWall(_ p: Vec2, _ tolerance: Double?) throws -> FloorPlanData.Wall {
        let reach = max((tolerance ?? 0.2) * 3, 0.6)
        guard let w = PlanGeometry.nearestWall(p, in: Session.plan.walls, tolerance: reach) else { throw closeToWall }
        return w
    }

    private static func along(_ wall: FloorPlanData.Wall, _ p: Vec2, _ step: Double) -> Double {
        let x = PlacementEngine.offset(of: p, on: wall)
        return step > 0 ? (x / step).rounded() * step : x
    }

    private static func isInside(_ p: Vec2) -> Bool {
        Session.plan.rooms.isEmpty || Session.plan.rooms.contains { Geo.pointInPolygon(p, $0.floorPolygon) }
    }

    private static func normalizeGroups(_ d: inout TradeDesign) {
        var counts: [UUID: Int] = [:]
        for item in d.items { if let g = item.groupId { counts[g, default: 0] += 1 } }
        for i in d.items.indices {
            if let g = d.items[i].groupId, (counts[g] ?? 0) < 2 { d.items[i].groupId = nil }
        }
    }

    private static func refuse(_ o: FloorPlanData.Opening) -> PlacementError {
        .insideOpening(o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب"))
    }

    // MARK: - Placing

    private struct PlaceOut: Encodable {
        struct Question: Encodable {
            /// nearDoor or socketNearSwitch
            var kind: String
            var distance: Double
            var switchTitle: String?
        }
        var question: Question?
        var item: PlanItem?
        var notes: [String]?
    }

    private static func settle(_ draft: PlacementDraft, _ question: PlacementQuestion?) throws -> Answer {
        if let question {
            Session.pending = (draft, question)
            let q: PlaceOut.Question
            switch question {
            case .nearDoor(_, let distance, _):
                q = PlaceOut.Question(kind: "nearDoor", distance: distance, switchTitle: nil)
            case .socketNearSwitch(let id, let distance):
                q = PlaceOut.Question(kind: "socketNearSwitch", distance: distance, switchTitle: Session.design.item(id)?.catalog.title)
            }
            return try json(Changed(plan: nil, design: nil, result: PlaceOut(question: q, item: nil, notes: nil)))
        }
        Session.pending = nil
        let element = try PlacementEngine.finalize(draft, design: Session.design, plan: Session.plan, settings: Session.settings).get()
        PlacementEngine.commit(element, into: &Session.design, partner: draft.groupWith)
        return try designChanged(PlaceOut(question: nil, item: Session.design.item(element.id) ?? element, notes: draft.notes))
    }

    /// On a wall: by a point on the plan, or by the place on the wall (its distance from the left corner and height)
    private struct PlaceIn: Decodable {
        var typeId: String
        var status: ItemStatus
        var x: Double?
        var y: Double?
        var tolerance: Double?
        var grid: Double?
        var wallId: String?
        var fromLeft: Double?
        var height: Double?
        var source: String?
    }

    private struct AnswerIn: Decodable { var choice: String }
    private struct FreeIn: Decodable { var typeId: String; var status: ItemStatus; var x: Double; var y: Double; var grid: Double?; var source: String? }
    private struct LightsIn: Decodable { var roomId: String; var typeId: String?; var rows: Int; var columns: Int }

    private static func lightPoints(_ q: LightsIn) throws -> (FloorPlanData.Room, [Vec2]) {
        guard let room = Session.plan.room(q.roomId) else { throw insideRoom }
        let points = PlacementEngine.lightGrid(room: room, rows: min(max(q.rows, 1), 12), columns: min(max(q.columns, 1), 12),
                                               angle: WallCleanup.dominantAngle(Session.plan.walls))
        return (room, points)
    }

    private static func registerPlacement(_ t: inout [String: Handler]) {
        t["place.wall"] = { data in
            let q = try decode(PlaceIn.self, data)
            let wall: FloorPlanData.Wall
            let offset: Double
            if let id = q.wallId, let left = q.fromLeft {
                wall = try Session.wall(id)
                offset = PlacementEngine.rightSign(wall) > 0 ? left : PlacementEngine.wallLength(wall) - left
            } else {
                let p = Vec2(q.x ?? 0, q.y ?? 0)
                wall = try nearWall(p, q.tolerance)
                offset = along(wall, p, q.grid ?? 0)
            }
            let (draft, question) = PlacementEngine.begin(typeId: q.typeId, status: q.status, wall: wall, tapOffset: offset,
                                                          tapHeight: q.height, design: Session.design, plan: Session.plan,
                                                          settings: Session.settings, source: q.source ?? "plan")
            return try settle(draft, question)
        }
        t["place.answer"] = { data in
            let choice = try decode(AnswerIn.self, data).choice
            guard let pending = Session.pending else { throw Refusal(tr("Tap again", "اضغط مرة أخرى")) }
            let wall = try Session.wall(pending.draft.wallId)
            switch pending.question {
            case .nearDoor:
                let (draft, next) = PlacementEngine.answerDoor(pending.draft, snap: choice == "snap", question: pending.question,
                                                               wall: wall, design: Session.design, settings: Session.settings)
                return try settle(draft, next)
            case .socketNearSwitch(let id, _):
                guard let sw = Session.design.item(id) else { return try settle(pending.draft, nil) }
                let action = SocketNearSwitchAction(rawValue: choice) ?? .keep
                let draft = PlacementEngine.answerSocket(pending.draft, action: action, switchItem: sw, wall: wall, settings: Session.settings)
                return try settle(draft, nil)
            }
        }
        t["place.free"] = { data in
            let q = try decode(FreeIn.self, data)
            guard isInside(Vec2(q.x, q.y)) else { throw insideRoom }
            let item = PlacementEngine.makeFreeItem(typeId: q.typeId, status: q.status, at: snapped(Vec2(q.x, q.y), q.grid ?? 0),
                                                    design: Session.design, plan: Session.plan, source: q.source ?? "plan")
            Session.design.put(item)
            return try designChanged(PlaceOut(question: nil, item: item, notes: []))
        }
        t["lights.preview"] = { data in try json(lightPoints(decode(LightsIn.self, data)).1) }
        t["lights.add"] = { data in
            let q = try decode(LightsIn.self, data)
            let (room, list) = try lightPoints(q)
            for p in list {
                let item = PlacementEngine.makeFreeItem(typeId: q.typeId ?? "el.lspot", status: .proposed, at: p, design: Session.design,
                                                        plan: Session.plan, source: "layout")
                Session.design.put(item)
            }
            return try designChanged(["count": String(list.count), "room": room.name])
        }
    }

    // MARK: - Elements

    private struct ItemIn: Decodable { var item: PlanItem }
    private struct ShiftIn: Decodable { var id: UUID; var along: Double; var up: Double }

    private static func moveItem(_ q: AtIn) throws -> Answer {
        let item = try Session.item(q.id)
        var moved = item
        if item.catalog.mount == .wall {
            let wall = try nearWall(q.p, q.tolerance)
            let half = item.catalog.size.x / 2
            let x = PlacementEngine.clampOffset(along(wall, q.p, q.step), wall: wall, halfWidth: half)
            let z = min(item.position.z, wall.height)
            if item.status == .proposed, Session.settings.electrical.avoidOpenings,
               let o = PlacementEngine.opening(containing: x, height: z, halfWidth: half, wall: wall, plan: Session.plan) {
                throw refuse(o)
            }
            let xy = PlacementEngine.point(on: wall, offset: x)
            moved.position = Vec3(xy.x, xy.y, z)
            moved.wallId = wall.id
            moved.roomId = PlacementEngine.roomId(for: wall)
        } else {
            let xy = snapped(q.p, q.step)
            moved.position.x = xy.x
            moved.position.y = xy.y
            if item.catalog.mount == .ceiling { moved.position.z = PlacementEngine.ceilingHeight(at: xy, plan: Session.plan) }
            moved.roomId = PlacementEngine.roomId(at: xy, plan: Session.plan)
        }
        moved.groupId = nil
        Session.design.put(moved)
        normalizeGroups(&Session.design)
        return try designChanged(["code": moved.code])
    }

    /// On its wall: to the right as seen from the room, and up; the whole plate moves together
    private static func shiftItem(_ q: ShiftIn) throws -> Answer {
        let item = try Session.item(q.id)
        guard let wallId = item.wallId else { throw PlacementError.wallMissing }
        let wall = try Session.wall(wallId)
        let sign = PlacementEngine.rightSign(wall)
        var d = Session.design
        for m in Session.design.items(onWall: wallId) where m.id == q.id || (item.groupId != nil && m.groupId == item.groupId) {
            let half = m.catalog.size.x / 2
            let wanted = PlacementEngine.offset(of: m.position.xy, on: wall) + q.along * sign
            let x = PlacementEngine.clampOffset(wanted, wall: wall, halfWidth: half)
            let z = min(max(m.position.z + q.up, 0), wall.height)
            if m.status == .proposed, Session.settings.electrical.avoidOpenings,
               let o = PlacementEngine.opening(containing: x, height: z, halfWidth: half, wall: wall, plan: Session.plan) {
                throw refuse(o)
            }
            var moved = m
            let xy = PlacementEngine.point(on: wall, offset: x)
            moved.position = Vec3(xy.x, xy.y, z)
            moved.autoAdjusted = false
            d.put(moved)
        }
        Session.design = d
        return try designChanged(Nothing())
    }

    private static func registerItems(_ t: inout [String: Handler]) {
        t["item.put"] = { data in
            Session.design.put(try decode(ItemIn.self, data).item)
            normalizeGroups(&Session.design)
            return try designChanged(Nothing())
        }
        t["item.delete"] = { data in
            Session.design.removeItem(try decode(ItemIdIn.self, data).id)
            return try designChanged(Nothing())
        }
        // Does it overlap a door or window?
        t["item.check"] = { data in
            let item = try decode(ItemIn.self, data).item
            guard let id = item.wallId, let w = Session.plan.wall(id), item.catalog.mount == .wall else { return try json(["overlaps": false]) }
            let o = PlacementEngine.opening(containing: PlacementEngine.offset(of: item.position.xy, on: w), height: item.position.z,
                                            halfWidth: item.catalog.size.x / 2, wall: w, plan: Session.plan)
            return try json(["overlaps": o != nil])
        }
        t["item.move"] = { data in try moveItem(decode(AtIn.self, data)) }
        t["item.shift"] = { data in try shiftItem(decode(ShiftIn.self, data)) }
        t["item.copy"] = { data in
            let q = try decode(AtIn.self, data)
            let item = try Session.item(q.id)
            let target: CopyTarget
            if item.catalog.mount == .wall {
                let wall = try nearWall(q.p, q.tolerance)
                target = .wall(wall.id, at: along(wall, q.p, q.step))
            } else {
                guard isInside(q.p) else { throw insideRoom }
                target = .point(snapped(q.p, q.step))
            }
            let made = try PlacementEngine.copy(q.id, to: target, design: &Session.design, plan: Session.plan, settings: Session.settings).get()
            return try designChanged(made.map(\.code))
        }
        t["item.duplicate"] = { data in
            let id = try decode(ItemIdIn.self, data).id
            let made = try PlacementEngine.duplicate(id, design: &Session.design, plan: Session.plan, settings: Session.settings).get()
            return try designChanged(made)
        }
    }

    // MARK: - Runs

    private struct RunInfo: Encodable {
        var id: UUID
        var length: Double
        var total: Double
        var bends: Int
        var warning: Bool
        var wires: String
        var wireLength: Double
        init(_ r: TradeRoute, in d: TradeDesign) {
            id = r.id
            length = r.length(in: d)
            total = r.length(in: d) * Double(r.quantity)
            bends = r.bendCount(in: d)
            warning = d.warning(r)
            wires = r.conductorSummary
            wireLength = r.conductorLength(in: d, slack: Session.settings.wiring.slack)
        }
    }

    private struct TradeIn: Decodable { var trade: Trade }
    private struct RouteIn: Decodable { var route: TradeRoute }
    private struct LimitsIn: Decodable { var maxRunMeters: Double; var maxBends: Int }

    /// Drawing a run by hand: a tap gives its start, a bend, or its end
    private struct TapIn: Decodable {
        var x: Double
        var y: Double
        var tolerance: Double
        var grid: Double?
        var trade: Trade
        var layer: SystemLayer
        var startId: UUID?
        var bends: [Vec2]
        var orthogonal: Bool
    }

    private struct TapOut: Encodable { var start: UUID?; var bend: Vec2?; var route: TradeRoute? }
    private struct PathIn: Decodable { var points: [Vec2]; var orthogonal: Bool }
    private struct HitIn: Decodable { var x: Double; var y: Double; var tolerance: Double; var trade: Trade; var layers: [String]? }

    private static func tapRun(_ q: TapIn) throws -> Answer {
        let p = Vec2(q.x, q.y)
        let design = Session.design, plan = Session.plan, settings = Session.settings
        let reach = max(q.tolerance, 0.25)
        let joinable = design.items(for: q.trade).filter { $0.catalog.mount != .floor || $0.catalog.isSource || $0.layer != .none }
        let nearest = joinable.filter { ($0.position.xy - p).length <= reach }
            .min { ($0.position.xy - p).length < ($1.position.xy - p).length }
        guard let nearest else {
            guard q.startId != nil else { throw Refusal(tr("Tap an element first", "اضغط على عنصر أولًا")) }
            return try json(TapOut(start: nil, bend: snapped(p, q.grid ?? 0), route: nil))
        }
        guard let start = q.startId, let a = design.item(start) else {
            guard nearest.layer == q.layer || (nearest.catalog.isSource && nearest.trade == q.layer.trade) else {
                throw Refusal(tr("Choose an element of the selected network", "اختر عنصرًا من الشبكة المحددة"))
            }
            return try json(TapOut(start: nearest.id, bend: nil, route: nil))
        }
        guard design.canConnect(a, nearest, layer: q.layer) else {
            throw Refusal(tr("Choose an element of the same network", "اختر عنصرًا من نفس الشبكة"))
        }
        let plumbing = q.trade == .plumbing
        let bends = PlanGeometry.waypoints(start: a.position.xy, vertices: q.bends, end: nearest.position.xy, orthogonal: q.orthogonal)
        let route = TradeRoute(code: design.newRouteCode(for: q.layer), layer: q.layer, startId: a.id, endId: nearest.id, waypoints: bends,
                               elevation: plumbing ? settings.plumbing.pipeElevation : max(0, plan.maxHeight - 0.15),
                               diameterMM: plumbing ? settings.plumbing.defaultPipeDiameter : settings.wiring.conduit(.manual),
                               kind: .manual, conductors: plumbing ? [] : settings.wiring.conductors(.manual))
        return try json(TapOut(start: nil, bend: nil, route: route))
    }

    private static func registerRuns(_ t: inout [String: Handler]) {
        t["runs.auto"] = { data in
            let trade = try decode(TradeIn.self, data).trade
            let out = RoutePlanner.run(Session.plan, design: Session.design, trade: trade, settings: Session.settings.wiring)
            Session.design = out.design
            return try designChanged(["made": out.made, "kept": out.kept, "boxes": out.boxes])
        }
        t["runs.clear"] = { data in
            Session.design = RoutePlanner.clear(Session.design, trade: try decode(TradeIn.self, data).trade)
            return try designChanged(Nothing())
        }
        t["runs.info"] = { _ in try json(Session.design.routes.map { RunInfo($0, in: Session.design) }) }
        t["run.info"] = { data in try json(RunInfo(decode(RouteIn.self, data).route, in: Session.design)) }
        t["run.put"] = { data in
            Session.design.put(try decode(RouteIn.self, data).route)
            return try designChanged(Nothing())
        }
        t["run.delete"] = { data in
            let id = try decode(ItemIdIn.self, data).id
            Session.design.routes.removeAll { $0.id == id }
            return try designChanged(Nothing())
        }
        t["runs.limits"] = { data in
            let q = try decode(LimitsIn.self, data)
            Session.design.maxRunMeters = q.maxRunMeters
            Session.design.maxBends = q.maxBends
            return try designChanged(Nothing())
        }
        t["run.tap"] = { data in try tapRun(decode(TapIn.self, data)) }
        t["run.path"] = { data in
            let q = try decode(PathIn.self, data)
            return try json(PlanGeometry.path(q.points, orthogonal: q.orthogonal))
        }
        t["run.hit"] = { data in
            let q = try decode(HitIn.self, data)
            let p = Vec2(q.x, q.y)
            let d = Session.design
            var found: String?
            var best = q.tolerance
            for r in d.routes where r.layer.trade == q.trade {
                if let shown = q.layers, !shown.contains(r.layer.rawValue) { continue }
                let path = r.horizontalPath(in: d)
                for (a, b) in zip(path, path.dropFirst()) {
                    let near = Geo.distance(p, segment: a, b)
                    if near <= best { best = near; found = r.id.uuidString }
                }
            }
            return try json(["id": found])
        }
    }

    // MARK: - Finishes and quantities

    private struct FinishIn: Decodable { var finish: RoomFinish; var all: Bool? }

    private struct SurfaceOut: Encodable {
        var id: String
        var name: String
        var height: Double
        var floorArea: Double
        var perimeter: Double
        var wallGross: Double
        var openingArea: Double
        var wallNet: Double
        init(_ s: RoomSurfaces) {
            id = s.id
            name = s.name
            height = s.height
            floorArea = s.floorArea
            perimeter = s.perimeter
            wallGross = s.wallGross
            openingArea = s.openingArea
            wallNet = s.wallNet
        }
    }

    private struct TakeoffIn: Decodable { var trade: Trade; var roomId: String? }

    private struct RowOut: Encodable {
        var id: String
        var title: String
        var detail: String?
        var unit: String
        var existing: Double?
        var proposed: Double?
        var quantity: Double
        init(_ r: QuantityRow) {
            id = r.id
            title = r.title
            detail = r.detail
            unit = r.unit
            existing = r.existing
            proposed = r.proposed
            quantity = r.quantity
        }
    }

    private struct SectionOut: Encodable { var id: String; var title: String; var rows: [RowOut] }

    private static func registerQuantities(_ t: inout [String: Handler]) {
        t["finish.put"] = { data in
            let q = try decode(FinishIn.self, data)
            let rooms = q.all == true ? Session.plan.rooms.map(\.id) : [q.finish.roomId]
            for id in rooms {
                var f = q.finish
                f.roomId = id
                Session.design.put(f)
            }
            return try designChanged(Nothing())
        }
        t["surfaces"] = { _ in try json(Takeoff.surfaces(Session.plan).map(SurfaceOut.init)) }
        t["takeoff"] = { data in
            let q = try decode(TakeoffIn.self, data)
            let sections = Takeoff.sections(for: q.trade, plan: Session.plan, design: Session.design, settings: Session.settings, roomId: q.roomId)
            return try json(sections.map { SectionOut(id: $0.id, title: $0.title, rows: $0.rows.map(RowOut.init)) })
        }
    }
}
