import FoundationEssentials
import WASILibc

// Projects, the plan drawing and wall editing

extension Bridge {
    struct PointIn: Decodable {
        var x: Double
        var y: Double
        var tolerance: Double?
        var p: Vec2 { Vec2(x, y) }
    }

    struct IdIn: Decodable { var id: String }

    static func registerPlan(_ t: inout [String: Handler]) {
        registerProjects(&t)
        registerPlanDrawing(&t)
        registerWalls(&t)
        registerElevation(&t)
    }

    // MARK: - Projects

    private struct OpenIn: Decodable { var project: Project }
    private struct NameIn: Decodable { var name: String }

    /// The page's edits: a new plan, design or name
    private struct SetIn: Decodable {
        var plan: FloorPlanData?
        var design: TradeDesign?
        var name: String?
        /// Work out wall lengths, outward directions and room areas again
        var recompute: Bool?
    }

    /// A rectangular room drawn by its sizes, on its own or beside a room that is already there
    private struct RoomIn: Decodable {
        var name: String
        var category: String?
        var width: Double
        var depth: Double
        var height: Double
        var thickness: Double?
        var beside: String?
        /// right, left, up, down
        var side: String?
        /// Metres along that side
        var shift: Double?
    }

    private static func registerProjects(_ t: inout [String: Handler]) {
        t["project.open"] = { data in
            Session.project = try decode(OpenIn.self, data).project
            return try json(Session.project)
        }
        t["project.sample"] = { data in
            let name = try decode(NameIn.self, data).name
            var plan = SampleData.plan()
            plan.meta.projectName = name
            let now = Date()
            plan.meta.createdAt = now
            Session.project = Project(id: UUID(), name: name, createdAt: now, updatedAt: now, plan: plan, design: SampleData.design(for: plan))
            return try json(Session.project)
        }
        t["project.blank"] = { data in
            let name = try decode(NameIn.self, data).name
            let now = Date()
            Session.project = Project(id: UUID(), name: name, createdAt: now, updatedAt: now, plan: Session.emptyPlan(name))
            return try json(Session.project)
        }
        t["set"] = { data in
            let q = try decode(SetIn.self, data)
            if let p = q.plan { Session.plan = p }
            if let d = q.design { Session.design = d }
            if let n = q.name {
                Session.project.name = n
                Session.plan.meta.projectName = n
            }
            if q.recompute == true {
                Session.plan.recomputeDerived()
                return try allChanged(Nothing())
            }
            return try json(Nothing())
        }
        t["room.add"] = { data in try addRoom(decode(RoomIn.self, data)) }
        t["plan.cleanup"] = { _ in
            let r = WallCleanup.run(&Session.plan)
            PlacementEngine.reattach(&Session.design, plan: Session.plan)
            return try allChanged(["snapped": r.snapped, "merged": r.merged, "removed": r.removed, "columns": r.pilasters + r.freestanding])
        }
    }

    private struct MergeOut: Encodable {
        var rooms: Int
        var walls: Int
        var sharedWalls: Int
        init(_ r: PlanMerge.Report) { rooms = r.rooms; walls = r.walls; sharedWalls = r.sharedWalls }
    }

    private static func addRoom(_ q: RoomIn) throws -> Answer {
        let size = Vec2(min(max(q.width, 0.5), 60), min(max(q.depth, 0.5), 60))
        let thick = min(max(q.thickness ?? 0.12, 0.03), 1)
        var at = Vec2(0, 0)
        if let id = q.beside, let room = Session.plan.room(id), room.floorPolygon.count >= 3 {
            let xs = room.floorPolygon.map(\.x), ys = room.floorPolygon.map(\.y)
            let lo = Vec2(xs.min() ?? 0, ys.min() ?? 0), hi = Vec2(xs.max() ?? 0, ys.max() ?? 0)
            let s = q.shift ?? 0
            switch q.side ?? "right" {
            case "left": at = Vec2(lo.x - thick - size.x, lo.y + s)
            case "up": at = Vec2(lo.x + s, hi.y + thick)
            case "down": at = Vec2(lo.x + s, lo.y - thick - size.y)
            default: at = Vec2(hi.x + thick, lo.y + s)
            }
        }
        var addition = rectangle(q.name, category: q.category ?? "unidentified", at: at, size: size,
                                 height: min(max(q.height, 1), 10), thickness: thick)
        addition.recomputeDerived()
        if Session.plan.rooms.isEmpty && Session.plan.walls.isEmpty {
            addition.meta = Session.plan.meta
            addition.annotations = Session.plan.annotations
            Session.plan = addition
            return try allChanged(MergeOut(PlanMerge.Report(rooms: 1, walls: 4)))
        }
        if PlanMerge.overlaps(base: Session.plan, addition: addition) {
            throw Refusal(tr("There is already a room there. Choose another side or distance.",
                             "توجد غرفة في هذا المكان. اختر جهة أو مسافة أخرى."))
        }
        let merged = PlanMerge.merge(base: Session.plan, baseDesign: Session.design, addition: addition, additionDesign: TradeDesign())
        Session.plan = merged.plan
        Session.design = merged.design
        return try allChanged(MergeOut(merged.report))
    }

    private static func rectangle(_ name: String, category: String, at o: Vec2, size: Vec2, height: Double,
                                  thickness: Double) -> FloorPlanData {
        let c: [Vec2] = [o, o + Vec2(size.x, 0), o + size, o + Vec2(0, size.y)]
        var plan = Session.emptyPlan(name)
        plan.rooms = [FloorPlanData.Room(id: "R1", name: name, category: category, floorPolygon: c, height: height, area: size.x * size.y)]
        for i in 0..<4 {
            plan.walls.append(FloorPlanData.Wall(id: "W0\(i + 1)", roomIds: ["R1"], start: c[i], end: c[(i + 1) % 4], length: 0,
                                                 height: height, thickness: thickness, outward: Vec2(0, 0), measuredLength: nil,
                                                 isCurved: false))
        }
        return plan
    }

    // MARK: - The drawing

    struct StampOut: Encodable {
        var line: String
        var app: String
        var project: String
        var created: String
        var exported: String
        var createdLine: String
        var exportLine: String
        var fileBase: String
        init(_ s: ExportStamp) {
            line = s.line
            app = s.appLine
            project = s.projectName
            created = s.createdText
            exported = s.exportedText
            createdLine = s.createdLine
            exportLine = s.exportLine
            fileBase = s.fileBase
        }
    }

    private struct DrawingPage: Encodable {
        var layers: [LayerOut]
        var shapes: [String: [ShapeJSON]]
        var bounds: [Double]
        var stamp: StampOut
    }

    private struct SymbolsIn: Decodable {
        /// Screen points per metre
        var scale: Double
        /// Smallest radius on the screen, points
        var minimum: Double?
    }

    private struct SymbolOut: Encodable {
        var id: UUID
        var color: String
        var scaled: Bool
        var shapes: [ShapeJSON]
    }

    private struct RunOut: Encodable {
        var id: UUID
        var layer: String
        var color: String
        var shapes: [ShapeJSON]
    }

    private struct HitOut: Encodable {
        var stair: String?
        var room: String?
        var wall: String?
        var column: String?
        var opening: String?
    }

    private static func registerPlanDrawing(_ t: inout [String: Handler]) {
        t["drawing"] = { _ in
            let d = PlanDrawing.build(plan: Session.exportPlan, design: Session.design, stamp: Session.stamp)
            return try json(DrawingPage(layers: d.layers.map(LayerOut.init), shapes: d.shapes.mapValues(shapesJSON),
                                        bounds: [d.bounds.min.x, d.bounds.min.y, d.bounds.max.x, d.bounds.max.y], stamp: StampOut(d.stamp)))
        }
        t["stamp"] = { _ in try json(StampOut(Session.stamp)) }
        // The elements' symbols at a zoom: signs keep a readable size on small screens (as in the app)
        t["symbols"] = { data in
            let q = try decode(SymbolsIn.self, data)
            return try json(Session.design.items.map { symbol($0, q) })
        }
        // Every run as drawn on plans: lanes side by side, wire slashes, risers
        t["runs.drawing"] = { data in
            let perMetre = max(try decode(SymbolsIn.self, data).scale, 1)
            let runs = Session.design.routes.filter { $0.layer.isRoutable }
            // Kept readable when zoomed out, as in the app
            let lanes = RouteDrawing.lanes(runs, in: Session.design, gap: max(RouteDrawing.laneGap, 5 / perMetre))
            let enlarge = max(1, (7 / perMetre) / 0.07)
            var out: [RunOut] = []
            for route in runs {
                guard let path = lanes[route.id] else { continue }
                let color = Model3D.color(route.layer) ?? Model3D.color(.electrical)
                out.append(RunOut(id: route.id, layer: route.layer.rawValue, color: color.hex,
                                  shapes: shapesJSON(RouteDrawing.shapes(route, path: path, in: Session.design, scale: enlarge))))
            }
            return try json(out)
        }
        t["hit"] = { data in
            let q = try decode(PointIn.self, data)
            return try json(hit(q.p, q.tolerance ?? 0.2))
        }
    }

    private static func symbol(_ item: PlanItem, _ q: SymbolsIn) -> SymbolOut {
        let plan = Session.plan
        let toScale = PlanSymbolLibrary.isToScale(item.typeId)
        let shapes: [DrawingShape]
        if toScale {
            shapes = PlanSymbolLibrary.shapes(for: item, in: plan)
        } else {
            let look = TradeLook.current.scale(for: item.trade)
            let onScreen = TradeLook.symbolRadius * look * q.scale
            let grow = max(1, (q.minimum ?? 8) / max(onScreen, 0.01))
            shapes = PlanSymbolLibrary.shapes(typeId: item.typeId, size: item.resolvedSize,
                                              at: PlanSymbolLibrary.placement(of: item, in: plan), scale: look * grow)
        }
        return SymbolOut(id: item.id, color: item.drawingColor.hex, scaled: toScale, shapes: shapesJSON(shapes))
    }

    private static func hit(_ p: Vec2, _ tol: Double) -> HitOut {
        let plan = Session.plan
        var out = HitOut()
        out.stair = plan.stairs.last { $0.contains(p) }?.id
        out.room = plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.id
        out.column = plan.columns.first { c in
            let d = p - c.center
            let u = Vec2(cos(c.yaw), sin(c.yaw))
            return abs(d.dot(u)) <= c.width / 2 + tol * 0.4 && abs(d.dot(u.perpendicular)) <= c.depth / 2 + tol * 0.4
        }?.id
        var best = Double.infinity
        for o in plan.openings {
            guard let w = plan.wall(o.wallId), let (a, b) = plan.segment(of: o) else { continue }
            let shift = w.outward * w.thickness
            let d = min(Geo.distance(p, segment: a, b), Geo.distance(p, segment: a + shift, b + shift))
            if d <= max(tol, w.thickness), d < best {
                best = d
                out.opening = o.id
            }
        }
        if let w = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: tol) {
            out.wall = w.id
        } else {
            out.wall = plan.walls.first { w in
                let d = p - w.start
                let x = d.dot(w.direction), y = d.dot(w.outward)
                return x >= 0 && x <= w.length && y >= 0 && y <= w.thickness
            }?.id
        }
        return out
    }

    // MARK: - Walls

    private struct WallInfo: Encodable {
        struct Corner: Encodable { var end: String; var wall: String; var degrees: Double }
        var id: String
        var length: Double
        /// +1 when moving right (seen from the room) goes from the start to the end
        var rightSign: Double
        var leftEnd: String
        var skew: Double
        var corners: [Corner]
        var neighbours: [String: String]
        var followsThickness: Bool
        var followsHeight: Bool
    }

    private static func wallInfo(_ id: String) throws -> WallInfo {
        let plan = Session.plan
        let w = try Session.wall(id)
        var corners: [WallInfo.Corner] = []
        var neighbours: [String: String] = [:]
        for end in WallEnd.allCases {
            if let c = WallEdit.cornerAngle(w, at: end, in: plan) {
                corners.append(WallInfo.Corner(end: end.rawValue, wall: c.wallId, degrees: c.degrees))
            }
            if let n = WallEdit.neighbour(of: w, at: end, in: plan) { neighbours[end.rawValue] = n.id }
        }
        return WallInfo(id: id, length: PlacementEngine.wallLength(w), rightSign: PlacementEngine.rightSign(w),
                        leftEnd: WallEdit.leftEnd(of: w).rawValue, skew: WallEdit.skew(w, in: plan), corners: corners,
                        neighbours: neighbours, followsThickness: w.followsBuildingThickness, followsHeight: w.followsBuildingHeight)
    }

    private struct OpIn: Decodable {
        var id: String
        var kind: String
        /// left or right as seen from the room, or start / end
        var end: String?
        var value: Double?
        var followers: Bool?
        var snap: Bool?
        var linked: Bool?
    }

    private struct SnapIn: Decodable { var x: Double; var y: Double; var fromX: Double?; var fromY: Double? }
    private struct SegmentIn: Decodable { var ax: Double; var ay: Double; var bx: Double; var by: Double }

    private static func wallOperation(_ q: OpIn) throws -> Answer {
        let w = try Session.wall(q.id)
        let end: WallEnd
        if q.end == "left" || q.end == "right" {
            end = WallEdit.end(left: q.end == "left", of: w)
        } else {
            end = q.end == "start" ? .start : .end
        }
        let v = q.value ?? 0
        let follow = q.followers ?? true
        let b = Session.settings.building
        if q.kind == "move" {
            take(try WallEdit.move(q.id, by: v, plan: Session.plan, design: Session.design).get())
            return try allChanged(wallInfo(q.id))
        }
        let op: WallOperation
        switch q.kind {
        case "extend": op = .extend(end, by: v, followers: follow)
        case "length": op = .extend(end, by: v - w.length, followers: follow)
        case "rotate": op = .rotate(pivot: end, by: v, followers: follow, snap: q.snap ?? true)
        case "thickness": op = .thickness(v)
        case "height": op = .height(v)
        case "linkThickness": op = .linkThickness(q.linked ?? true, building: b.wallThickness)
        case "linkHeight": op = .linkHeight(q.linked ?? true, building: b.wallHeight)
        default: throw Refusal("Unknown wall operation")
        }
        take(try WallEdit.perform(op, on: q.id, plan: Session.plan, design: Session.design).get())
        return try allChanged(wallInfo(q.id))
    }

    private static func newColumn(_ p: Vec2) -> FloorPlanData.Column {
        let plan = Session.plan
        let size = 0.4
        let height = plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.height ?? plan.maxHeight
        let id = "C" + String(UUID().uuidString.prefix(4))
        let near = plan.walls.min { Geo.distance(p, segment: $0.start, $0.end) < Geo.distance(p, segment: $1.start, $1.end) }
        if let wall = near, Geo.distance(p, segment: wall.start, wall.end) < 0.6 {
            let along = (p - wall.start).dot(wall.direction)
            let x = min(max(along, size / 2), max(wall.length - size / 2, size / 2))
            let foot = wall.start + wall.direction * x
            return FloorPlanData.Column(id: id, kind: .pilaster, center: foot - wall.outward * (size / 2), width: size, depth: size,
                                        yaw: atan2(wall.direction.y, wall.direction.x), height: height, wallIds: [], source: "manual")
        }
        return FloorPlanData.Column(id: id, kind: .freestanding, center: p, width: size, depth: size,
                                    yaw: WallCleanup.dominantAngle(plan.walls), height: height, wallIds: [], source: "manual")
    }

    private static func registerWalls(_ t: inout [String: Handler]) {
        t["wall.info"] = { data in try json(wallInfo(decode(IdIn.self, data).id)) }
        t["wall.op"] = { data in try wallOperation(decode(OpIn.self, data)) }
        t["wall.snap"] = { data in
            let q = try decode(SnapIn.self, data)
            let p = Vec2(q.x, q.y)
            if let fx = q.fromX, let fy = q.fromY {
                return try json(WallEdit.snapEnd(from: Vec2(fx, fy), tapped: p, in: Session.plan))
            }
            return try json(WallEdit.snapStart(p, in: Session.plan))
        }
        t["wall.add"] = { data in
            let q = try decode(SegmentIn.self, data)
            let added = try WallEdit.add(from: Vec2(q.ax, q.ay), to: Vec2(q.bx, q.by), thickness: Session.settings.building.wallThickness,
                                         plan: Session.plan, design: Session.design).get()
            take(added.0)
            return try allChanged(["id": added.1])
        }
        t["wall.delete"] = { data in
            let removal = try WallEdit.delete(decode(IdIn.self, data).id, plan: Session.plan, design: Session.design).get()
            Session.plan = removal.plan
            Session.design = removal.design
            return try allChanged(["openings": removal.openings, "items": removal.items])
        }
        // Walls that follow the building's thickness and height take them
        t["wall.follow"] = { _ in
            let b = Session.settings.building
            if let edited = WallEdit.followBuilding(thickness: b.wallThickness, height: b.wallHeight, plan: Session.plan,
                                                    design: Session.design) {
                take(edited)
                return try allChanged(Nothing())
            }
            return try json(Changed<Nothing>(plan: nil, design: nil, result: nil))
        }
        // Elements go back onto their walls after the page changed doors, windows or walls
        t["reattach"] = { _ in
            PlacementEngine.reattach(&Session.design, plan: Session.plan)
            return try designChanged(Nothing())
        }
        registerStairs(&t)
        // A new column: against a wall within 60 cm, otherwise on its own
        t["column.new"] = { data in try json(newColumn(decode(PointIn.self, data).p)) }
    }

    // MARK: - Stairs and layers

    private struct StairIn: Decodable {
        var stair: Stair
        /// flip, rotate (degrees), move (x to the right, y forward), scale and unscale, shape, rise, riser, steps, winders, fit (a
        /// riser); anything else keeps its sizes within reason
        var op: String?
        var value: Double?
        var x: Double?
        var y: Double?
        var shape: Stair.Shape?
    }

    /// What the page shows about a stair (metres), and its steps from above
    private struct StairInfo: Encodable {
        struct Step: Encodable { var points: [Double]; var landing: Bool }
        var riser: Double
        var flights: [Int]
        var fewest: Int
        var landing: Double
        var gap: Double
        var keepsLength: Bool
        var good: Bool
        var advice: String
        var steps: [Step]
        var path: [Double]

        init(_ s: Stair) {
            riser = s.riser
            flights = s.flightSteps
            fewest = s.fewestSteps
            landing = s.landingDepth
            gap = s.flightGap
            keepsLength = s.keepsLength
            let comfort = s.comfort
            good = comfort.good
            advice = comfort.text
            let whole = s.layout
            steps = whole.steps.map { step in Step(points: step.polygon.flatMap { [$0.x, $0.y] }, landing: step.isLanding) }
            path = whole.path.flatMap { [$0.x, $0.y] }
        }
    }

    private struct StairShapes: Encodable { var id: String; var shapes: [ShapeJSON] }
    private struct RoomChange: Decodable { var id: String; var height: Double? }
    private struct MemberOut: Encodable { var kind: String; var id: String; var title: String; var detail: String }
    private struct SurveyLayerOut: Encodable {
        var id: String
        var title: String
        var section: String
        var color: String
        var count: Int
        var members: [MemberOut]
    }

    private static func registerStairs(_ t: inout [String: Handler]) {
        // A stair placed by hand: along the nearest wall when one is close, up to the ceiling
        t["stair.new"] = { data in
            let p = try decode(PointIn.self, data).p
            let plan = Session.plan
            let height = plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.height ?? max(plan.maxHeight, 2.8)
            return try json(Stair.placed(at: p, yaw: WallCleanup.dominantAngle(plan.walls), height: height,
                                         id: Stair.newId(in: plan.stairs.map(\.id))))
        }
        // The same stair changed; the page puts it back where it keeps it
        t["stair.change"] = { data in
            let q = try decode(StairIn.self, data)
            let s = q.stair
            switch q.op ?? "" {
            case "flip": return try json(s.flipped())
            case "shape": return try json(s.reshaped(q.shape ?? s.shape))
            case "rise": return try json(s.withRise(q.value ?? s.rise))
            case "riser": return try json(s.withRiser(q.value ?? s.riser))
            case "winders": return try json(s.withWinders(q.value.map { Int($0) }))
            case "steps": return try json(s.withSteps(Int(q.value ?? Double(s.steps))))
            case "fit": return try json(s.fitted(riser: q.value ?? Stair.usualRiser))
            case "rotate": return try json(s.rotated(by: (q.value ?? 90) * Double.pi / 180))
            case "move":
                let across: Vec2 = s.right * (q.x ?? 0)
                let ahead: Vec2 = s.direction * (q.y ?? 0)
                return try json(s.moved(by: across + ahead))
            case "scale": return try json(s.scaled(q.value ?? 1))
            case "unscale": return try json(s.unscaled(q.value ?? 1))
            default: return try json(s.sane())
            }
        }
        t["stair.info"] = { data in try json(StairInfo(decode(StairIn.self, data).stair)) }
        // Stairs the scanner saw become stairs of the plan
        t["stairs.find"] = { _ in
            var plan = Session.plan
            var design = Session.design
            let n = Stair.adopt(plan: &plan, design: &design)
            Session.plan = plan
            Session.design = design
            return try allChanged(["found": n])
        }
        // How each stair of the project is drawn on the plan
        t["stairs.shapes"] = { _ in
            try json(Session.plan.stairs.map { StairShapes(id: $0.id, shapes: shapesJSON($0.planShapes())) })
        }
        // A room's height (its walls follow), or the room taken away with what is in it
        t["room.height"] = { data in
            let q = try decode(RoomChange.self, data)
            var plan = Session.plan
            var design = Session.design
            RoomEdit.setHeight(q.id, q.height ?? 2.8, plan: &plan, design: &design)
            Session.plan = plan
            Session.design = design
            return try allChanged(Nothing())
        }
        t["room.delete"] = { data in
            let q = try decode(RoomChange.self, data)
            var plan = Session.plan
            var design = Session.design
            RoomEdit.delete(q.id, plan: &plan, design: &design)
            Session.plan = plan
            Session.design = design
            return try allChanged(Nothing())
        }
        t["survey.layers"] = { _ in
            try json(PlanLayers.survey(Session.plan, Session.design).map { l in
                SurveyLayerOut(id: l.id, title: l.title, section: l.section, color: l.color.hex, count: l.count,
                               members: l.members.map { MemberOut(kind: $0.kind.rawValue, id: $0.ref, title: $0.title, detail: $0.detail) })
            })
        }
    }

    // MARK: - A wall seen from its room

    private struct PartOut: Encodable {
        var round: Bool
        var x: Double
        var z: Double
        var w: Double
        var h: Double
        var color: String
        var opacity: Double
    }

    private struct ElevationItem: Encodable {
        var id: UUID
        /// Distance from the left corner and height of the centre
        var x: Double
        var z: Double
        var w: Double
        var h: Double
        var color: String
        var trade: String
        var parts: [PartOut]
    }

    private struct ElevationOpening: Encodable { var id: String; var kind: String; var x: Double; var w: Double; var sill: Double; var h: Double }

    private struct Elevation: Encodable {
        var id: String
        var length: Double
        var height: Double
        var rightSign: Double
        var openings: [ElevationOpening]
        var items: [ElevationItem]
    }

    private static func elevationItem(_ item: PlanItem, left: Double) -> ElevationItem {
        let accent: DrawingColor = item.status == .existing ? DrawingColor(0.20, 0.55, 0.30) : (Model3D.color(item.layer) ?? Model3D.color(item.trade))
        var parts: [PartOut] = []
        for p in ItemShapes.parts(for: item).sorted(by: { $0.center.y < $1.center.y }) {
            let color = ItemShapes.color(p.tone, typeId: item.typeId, accent: accent)
            parts.append(PartOut(round: p.kind == .cylinderY, x: -p.center.x - p.size.x / 2, z: p.center.z + p.size.z / 2,
                                 w: p.size.x, h: p.size.z, color: color.hex, opacity: p.tone.opacity < 1 ? 0.6 : 1))
        }
        let s = item.resolvedSize
        return ElevationItem(id: item.id, x: left, z: item.position.z, w: s.x, h: s.z, color: item.drawingColor.hex,
                             trade: item.trade.rawValue, parts: parts)
    }

    private static func registerElevation(_ t: inout [String: Handler]) {
        t["elevation"] = { data in
            let id = try decode(IdIn.self, data).id
            let wall = try Session.wall(id)
            let length = PlacementEngine.wallLength(wall)
            let sign = PlacementEngine.rightSign(wall)
            func left(_ offset: Double) -> Double { sign > 0 ? offset : length - offset }
            let items = Session.design.items(onWall: id).map {
                elevationItem($0, left: left(PlacementEngine.offset(of: $0.position.xy, on: wall)))
            }
            let openings = Session.plan.openings(on: id).map {
                ElevationOpening(id: $0.id, kind: $0.kind.rawValue, x: left($0.centerOffset) - $0.width / 2, w: $0.width,
                                 sill: $0.sillHeight, h: $0.height)
            }
            return try json(Elevation(id: id, length: length, height: wall.height, rightSign: sign, openings: openings, items: items))
        }
    }
}
