import Foundation

/// Lays a design's runs by itself, the way an installer does: up from each point into the ceiling slab (or down into the
/// floor when the run is set under the floor), then straight at right angles to the building, runs going the same way
/// sharing one path as far as they can.
///
/// Electrical: the room box (بواط) to the switches and sockets, socket to socket, switch to its lights, light to light,
/// AC / heater switch to its unit and to the panel, room box to the panel, IT outlets to the IT box.
/// Plumbing: the room's valve (or the tank) to the water points, the heater to the hot points, fittings to the floor drain
/// and on to the inspection chamber.
///
/// Runs drawn by hand, and auto runs the user changed, are kept; the other auto runs are laid again.
enum RoutePlanner {
    struct Outcome: Equatable {
        var design: TradeDesign
        /// Runs laid this time
        var made: Int
        /// Hand-made or changed runs left as they were
        var kept: Int
        /// Room boxes added
        var boxes: Int
    }

    /// Elements the planner added (room boxes) carry this source
    static let autoSource = "auto"

    static let lightingSwitches: Set<String> = ["el.sw1", "el.sw2", "el.sw3", "el.sw2way", "el.swdim"]
    static let lights: Set<String> = ["el.lceil", "el.lspot", "el.lchand", "el.lpanel", "el.lstrip", "el.lwall", "el.lout"]
    /// Appliance switch → what it feeds
    static let applianceTargets: [String: Set<String>] = [
        "el.swac": ["el.acsplit", "el.acwindow", "el.accassette", "el.soac"],
        "el.swheater": ["el.soheater"],
    ]
    static let generalSockets: Set<String> = ["el.so1", "el.so2", "el.so16", "el.socooker", "el.sousb", "el.sowp"]
    static let dataOutlets: Set<String> = ["el.data", "el.datahigh", "el.tel"]
    static let coldPoints: Set<String> = ["pl.cold", "pl.mixer", "pl.bidet", "pl.washer", "pl.dishwasher", "pl.filter"]
    static let hotPoints: Set<String> = ["pl.hot", "pl.mixer"]
    /// Fittings that drain into the room's floor drain when there is one
    static let trapped: Set<String> = ["pl.basin", "pl.bathtub", "pl.showertray", "pl.drainwall"]
    /// Fittings that drain straight to the inspection chamber
    static let soil: Set<String> = ["pl.wc", "pl.sink", "pl.floordrain"]

    static func run(_ plan: FloorPlanData, design: TradeDesign, trade: Trade, settings: WiringSettings) -> Outcome {
        var d = design
        d.routes.removeAll { $0.isAuto && $0.layer.trade == trade }
        d.nextRoute = nextNumber(after: d.routes)
        var layout = Layout(plan: plan, design: d, settings: settings)
        var boxes = 0
        switch trade {
        case .electrical: boxes = layout.electrical()
        case .plumbing: layout.plumbing()
        default: break
        }
        d = layout.design
        // Room boxes the planner added and nothing uses any more go
        let used = Set(d.routes.flatMap { [$0.startId, $0.endId] })
        d.items.removeAll { $0.source == autoSource && $0.typeId == "el.jb" && !used.contains($0.id) }
        let made = d.routes.filter { $0.isAuto && $0.layer.trade == trade }.count
        let kept = d.routes.filter { !$0.isAuto && $0.layer.trade == trade }.count
        return Outcome(design: d, made: made, kept: kept, boxes: boxes)
    }

    /// After lamps were given to other switches: the lamp runs laid for those switches follow at once. Runs drawn by hand
    /// stay, and a design whose runs were never laid is left as it is.
    static func relink(_ plan: FloorPlanData, design: TradeDesign, switches: Set<UUID>, lamps: Set<UUID>, settings: WiringSettings) -> TradeDesign {
        guard design.routes.contains(where: { $0.isAuto && $0.layer == .lighting }) else { return design }
        var layout = Layout(plan: plan, design: design, settings: settings)
        layout.relink(switches, lamps)
        return layout.design
    }

    /// Removes the auto runs of a trade (and the room boxes added for them)
    static func clear(_ design: TradeDesign, trade: Trade) -> TradeDesign {
        var d = design
        d.routes.removeAll { $0.isAuto && $0.layer.trade == trade }
        let used = Set(d.routes.flatMap { [$0.startId, $0.endId] })
        d.items.removeAll { $0.source == autoSource && $0.typeId == "el.jb" && !used.contains($0.id) }
        d.nextRoute = nextNumber(after: d.routes)
        return d
    }

    /// The next run number after the highest one in use
    static func nextNumber(after routes: [TradeRoute]) -> Int {
        (routes.compactMap { r in Int(String(r.code.reversed().prefix { $0.isNumber }.reversed())) }.max() ?? 0) + 1
    }

    /// Direction of the building: the walls' mean direction, folded to a quarter turn (radians)
    static func buildingAngle(_ plan: FloorPlanData) -> Double {
        var sx = 0.0, sy = 0.0
        for w in plan.walls {
            let v = w.end - w.start
            let length = v.length
            guard length > 0.3 else { continue }
            let a = atan2(v.y, v.x) * 4
            sx += cos(a) * length
            sy += sin(a) * length
        }
        guard sx * sx + sy * sy > 1e-12 else { return 0 }
        return atan2(sy, sx) / 4
    }
}

// MARK: - Laying out

private struct Layout {
    let plan: FloorPlanData
    var design: TradeDesign
    let settings: WiringSettings
    let angle: Double
    /// Paths already laid toward each hub, in the building frame
    var trunks: [UUID: [[Vec2]]] = [:]

    init(plan: FloorPlanData, design: TradeDesign, settings: WiringSettings) {
        self.plan = plan
        self.design = design
        self.settings = settings
        self.angle = RoutePlanner.buildingAngle(plan)
    }

    // MARK: Electrical

    mutating func electrical() -> Int {
        var boxes = 0
        let items = design.items(for: .electrical)
        let panels = items.filter { $0.typeId == "el.db" }
        let routers = items.filter { $0.typeId == "el.router" }
        var feeds: [(PlanItem, CircuitKind)] = []
        for room in plan.rooms {
            let inRoom = items.filter { roomId(of: $0) == room.id }
            let switches = inRoom.filter { RoutePlanner.lightingSwitches.contains($0.typeId) }
            let sockets = inRoom.filter { RoutePlanner.generalSockets.contains($0.typeId) }
            // Appliance switch to its unit, nearest first
            var targetsLeft = inRoom.filter { t in RoutePlanner.applianceTargets.values.contains { $0.contains(t.typeId) } }
            for sw in inRoom.filter({ RoutePlanner.applianceTargets[$0.typeId] != nil }) {
                let wanted = RoutePlanner.applianceTargets[sw.typeId] ?? []
                if let target = targetsLeft.filter({ wanted.contains($0.typeId) }).min(by: { distance(sw, $0) < distance(sw, $1) }) {
                    targetsLeft.removeAll { $0.id == target.id }
                    lay(.appliance, layer: .power, from: sw, to: target)
                }
                feeds.append((sw, .applianceFeed))
            }
            // Lights go with the nearest switch, then on from light to light
            for run in lampRuns(room, items) { lay(run) }
            // The room box feeds the switches and the sockets
            guard !switches.isEmpty || !sockets.isEmpty else { continue }
            var box = inRoom.first { $0.typeId == "el.jb" }
            if box == nil, let made = roomBox(room, switches: switches, sockets: sockets) {
                design.put(made)
                box = made
                boxes += 1
            }
            guard let box else { continue }
            for sw in switches.sorted(by: { distance(box, $0) < distance(box, $1) }) {
                lay(.switchFeed, layer: .lighting, from: box, to: sw, hub: box)
            }
            var last = box
            for socket in nearestOrder(from: box, sockets) {
                lay(.sockets, layer: .power, from: last, to: socket, hub: last.id == box.id ? box : nil)
                last = socket
            }
            feeds.append((box, .homeRun))
        }
        // Home runs and appliance feeds to the nearest panel, sharing trunks
        if !panels.isEmpty {
            let ordered = feeds.map { f in (f, panels.min { distance(f.0, $0) < distance(f.0, $1) }!) }
                .sorted { distance($0.0.0, $0.1) < distance($1.0.0, $1.1) }
            for ((item, kind), panel) in ordered { lay(kind, layer: .power, from: item, to: panel, hub: panel) }
        }
        // IT outlets to the nearest IT box
        if !routers.isEmpty {
            let outlets = items.filter { RoutePlanner.dataOutlets.contains($0.typeId) }
                .map { o in (o, routers.min { distance(o, $0) < distance(o, $1) }!) }
                .sorted { distance($0.0, $0.1) < distance($1.0, $1.1) }
            for (outlet, router) in outlets { lay(.data, layer: .data, from: outlet, to: router, hub: router) }
        }
        return boxes
    }

    /// A run from a switch to a lamp, on to the next lamp, or between two switches of the same lamps
    struct LampRun {
        var from: PlanItem
        var to: PlanItem
        /// The switch it works for
        var switchId: UUID
        var kind = CircuitKind.lighting
        var isTraveller = false
        var ends: Set<UUID> { [from.id, to.id] }
    }

    /// The runs of the lamps worked by a room's switches: lamps go with the switch chosen for them, else the nearest one
    func lampRuns(_ room: FloorPlanData.Room, _ items: [PlanItem]) -> [LampRun] {
        let switches = items.filter { roomId(of: $0) == room.id && RoutePlanner.lightingSwitches.contains($0.typeId) }
        guard !switches.isEmpty else { return [] }
        // Lamps of the room, and those anywhere that one of its switches was chosen for
        let lamps = items.filter { i in
            guard RoutePlanner.lights.contains(i.typeId), i.light?.noSwitch != true else { return false }
            if let sw = chosenSwitch(for: i, in: items) { return roomId(of: sw) == room.id }
            return roomId(of: i) == room.id
        }
        var out: [LampRun] = []
        var groups: [UUID: [PlanItem]] = [:]
        let twoWay = switches.filter { $0.typeId == "el.sw2way" }
        for lamp in lamps {
            guard var sw = chosenSwitch(for: lamp, in: switches) ?? switches.min(by: { distance(lamp, $0) < distance(lamp, $1) }) else { continue }
            // Two-way switches work the same lamps: the wires go to the first of them
            if sw.typeId == "el.sw2way", let first = twoWay.first { sw = first }
            groups[sw.id, default: []].append(lamp)
        }
        if let first = twoWay.first, groups[first.id] != nil {
            for other in twoWay.dropFirst() { out.append(LampRun(from: other, to: first, switchId: first.id, isTraveller: true)) }
        }
        for sw in switches {
            // Each button has its own wire; lamps given to no button in particular follow one another
            var chains: [[PlanItem]] = Array(repeating: [], count: sw.gangCount + 1)
            for lamp in groups[sw.id] ?? [] {
                let button = sw.gangCount > 1 ? lamp.light?.gang : nil
                chains[button.map { min(max($0, 0), sw.gangCount - 1) } ?? sw.gangCount].append(lamp)
            }
            for chain in chains {
                var last = sw
                for lamp in nearestOrder(from: sw, chain) {
                    out.append(LampRun(from: last, to: lamp, switchId: sw.id, kind: last.id == sw.id ? .lighting : .lightingChain))
                    last = lamp
                }
            }
        }
        return out
    }

    mutating func lay(_ run: LampRun) {
        if run.isTraveller { layTravellers(from: run.from, to: run.to) } else { lay(run.kind, layer: .lighting, from: run.from, to: run.to) }
    }

    /// Lays the lamp runs of some switches again, after lamps moved from one to another
    mutating func relink(_ switches: Set<UUID>, _ lamps: Set<UUID>) {
        let items = design.items(for: .electrical)
        var runs: [LampRun] = []
        for room in plan.rooms { runs += lampRuns(room, items) }
        let involved = switches.union(runs.filter { lamps.contains($0.to.id) }.map(\.switchId))
        runs.removeAll { !involved.contains($0.switchId) }
        var ends = involved.union(lamps)
        for run in runs { ends.formUnion(run.ends) }
        let wanted = Set(runs.map(\.ends))
        design.routes.removeAll { r in
            r.isAuto && r.layer == .lighting && (r.kind == .lighting || r.kind == .lightingChain)
                && ends.contains(r.startId) && ends.contains(r.endId) && !wanted.contains([r.startId, r.endId])
        }
        design.nextRoute = RoutePlanner.nextNumber(after: design.routes)
        for run in runs { lay(run) }
        // A switch that nothing feeds yet is fed from its room's box
        let circuits = LightingCircuits.build(design)
        for id in involved.sorted(by: { $0.uuidString < $1.uuidString }) where circuits.lightSwitch(id)?.problem == .switchNotFed {
            guard let sw = design.item(id), let room = roomId(of: sw),
                  let box = items.first(where: { $0.typeId == "el.jb" && roomId(of: $0) == room }) else { continue }
            lay(.switchFeed, layer: .lighting, from: box, to: sw, hub: box)
        }
    }

    /// The light switch chosen for a lamp in its settings
    func chosenSwitch(for lamp: PlanItem, in list: [PlanItem]) -> PlanItem? {
        guard let id = lamp.light?.switchId else { return nil }
        return list.first { $0.id == id && RoutePlanner.lightingSwitches.contains($0.typeId) }
    }

    /// The wires between two switches that work the same lamps
    mutating func layTravellers(from a: PlanItem, to b: PlanItem) {
        let before = design.routes.count
        lay(.lighting, layer: .lighting, from: a, to: b)
        guard design.routes.count > before else { return }
        design.routes[design.routes.count - 1].conductors = [.wire(.traveller, .red, 1.5), .wire(.traveller, .black, 1.5)]
    }

    /// A room box in the ceiling, a little into the room from the switch by the door (else the first socket)
    func roomBox(_ room: FloorPlanData.Room, switches: [PlanItem], sockets: [PlanItem]) -> PlanItem? {
        let doors = plan.openings.filter { $0.kind != .window }.compactMap { o -> Vec2? in
            guard let wall = plan.wall(o.wallId), wall.roomIds.contains(room.id) else { return nil }
            return PlacementEngine.point(on: wall, offset: o.centerOffset)
        }
        let byDoor: (PlanItem) -> Double = { item in doors.map { ($0 - item.position.xy).length }.min() ?? 0 }
        guard let anchor = switches.min(by: { byDoor($0) < byDoor($1) }) ?? sockets.first else { return nil }
        let p = anchor.position.xy + inward(of: anchor, in: room) * 0.3
        return PlanItem(code: design.newCode(for: .electrical), typeId: "el.jb", position: Vec3(p.x, p.y, room.height),
                        roomId: room.id, notes: tr("Room box (auto)", "بواط الغرفة (تلقائي)"), source: RoutePlanner.autoSource)
    }

    // MARK: Plumbing

    mutating func plumbing() {
        let items = design.items(for: .plumbing)
        let valves = items.filter { $0.typeId == "pl.valve" }
        let tanks = items.filter { $0.typeId == "pl.tank" }
        let heaters = items.filter { $0.typeId == "pl.heater" }
        let chambers = items.filter { $0.typeId == "pl.manhole" }
        var soilRuns: [PlanItem] = []
        for room in plan.rooms {
            let inRoom = items.filter { roomId(of: $0) == room.id }
            // Cold water from the room's valve, else the nearest valve or tank; the heater needs cold water too
            let cold = inRoom.filter { RoutePlanner.coldPoints.contains($0.typeId) } + inRoom.filter { $0.typeId == "pl.heater" }
            if let first = cold.first,
               let source = inRoom.first(where: { $0.typeId == "pl.valve" }) ?? nearest(to: first, in: valves + tanks) {
                for point in cold.sorted(by: { distance(source, $0) < distance(source, $1) }) where point.id != source.id {
                    lay(.water, layer: .coldWater, from: source, to: point, hub: source)
                }
            }
            let hot = inRoom.filter { RoutePlanner.hotPoints.contains($0.typeId) }
            if let first = hot.first, let heater = inRoom.first(where: { $0.typeId == "pl.heater" }) ?? nearest(to: first, in: heaters) {
                for point in hot.sorted(by: { distance(heater, $0) < distance(heater, $1) }) {
                    lay(.water, layer: .hotWater, from: heater, to: point, hub: heater)
                }
            }
            // Basins, tubs and trays drain into the floor drain; WC, sinks and floor drains go on to the chamber
            let floorDrain = inRoom.first { $0.typeId == "pl.floordrain" }
            for fitting in inRoom where RoutePlanner.trapped.contains(fitting.typeId) {
                if let floorDrain { lay(.drain, layer: .drain, from: fitting, to: floorDrain, hub: floorDrain) } else { soilRuns.append(fitting) }
            }
            soilRuns += inRoom.filter { RoutePlanner.soil.contains($0.typeId) }
        }
        if !chambers.isEmpty {
            let ordered = soilRuns.map { f in (f, chambers.min { distance(f, $0) < distance(f, $1) }!) }
                .sorted { distance($0.0, $0.1) < distance($1.0, $1.1) }
            for (fitting, chamber) in ordered { lay(.drain, layer: .drain, from: fitting, to: chamber, hub: chamber) }
        }
    }

    // MARK: Runs

    /// Lays one run unless a kept run already joins the two. With a hub the path joins the runs already laid toward it.
    mutating func lay(_ kind: CircuitKind, layer: SystemLayer, from a: PlanItem, to b: PlanItem, hub: PlanItem? = nil) {
        guard settings.makes(kind), a.id != b.id,
              !design.routes.contains(where: { r in Set([r.startId, r.endId]) == Set([a.id, b.id]) }) else { return }
        let la = local(a.position.xy), lb = local(b.position.xy)
        var path: [Vec2]
        if let hub {
            // Toward the hub: start at the far end
            let farEnd = hub.id == a.id ? lb : la
            path = trunkPath(from: farEnd, hub: hub)
            if hub.id == a.id { path.reverse() }
        } else {
            path = elbow(la, lb)
        }
        path = RoutePath.simplified(path)
        let under = settings.isUnderFloor(kind)
        var diameter = settings.conduit(kind)
        if kind == .drain, a.typeId == "pl.wc" || b.typeId == "pl.wc" { diameter = max(diameter, 110) }
        let route = TradeRoute(code: design.newRouteCode(for: layer), layer: layer, startId: a.id, endId: b.id,
                               waypoints: path.dropFirst().dropLast().map(world), elevation: under ? 0 : ceiling(a, b),
                               diameterMM: diameter, kind: kind, isAuto: true, underFloor: under,
                               conductors: settings.conductors(kind))
        design.put(route)
    }

    /// Path from a point to the hub (building frame), joining an earlier path to the same hub when that saves conduit
    mutating func trunkPath(from e: Vec2, hub: PlanItem) -> [Vec2] {
        let h = local(hub.position.xy)
        let direct = manhattan(e, h)
        var best: (added: Double, path: [Vec2])?
        for laid in trunks[hub.id] ?? [] {
            for i in 0..<max(laid.count - 1, 0) {
                let q = RoutePath.closest(e, laid[i], laid[i + 1])
                let added = manhattan(e, q)
                let rest = Array(laid[(i + 1)...])
                let total = added + (laid[i + 1] - q).length + RoutePath.length(rest)
                guard added < direct - 0.3, total <= direct * 1.3 + 0.5 else { continue }
                if best == nil || added < best!.added { best = (added, elbow(e, q) + rest) }
            }
        }
        let path = RoutePath.simplified(best?.path ?? elbow(e, h))
        trunks[hub.id, default: []].append(path)
        return path
    }

    /// Two straight legs at a right angle (building frame); the corner is kept inside the rooms when one of the two is
    func elbow(_ a: Vec2, _ b: Vec2) -> [Vec2] {
        let first = Vec2(b.x, a.y), second = Vec2(a.x, b.y)
        let firstIn = insideRooms(world(first)), secondIn = insideRooms(world(second))
        if firstIn != secondIn { return [a, firstIn ? first : second, b] }
        return [a, abs(b.x - a.x) >= abs(b.y - a.y) ? first : second, b]
    }

    // MARK: Helpers

    /// Level of the ceiling runs: the lower ceiling of the two ends' rooms, less the drop set in Settings
    func ceiling(_ a: PlanItem, _ b: PlanItem) -> Double {
        let heights = [a, b].compactMap { roomId(of: $0).flatMap { plan.room($0)?.height } }
        let h = heights.min() ?? plan.rooms.map(\.height).max() ?? 2.8
        return max(h - settings.ceilingDrop, 0.1)
    }

    func roomId(of item: PlanItem) -> String? {
        if let id = item.roomId, plan.room(id) != nil { return id }
        return plan.rooms.first { Geo.pointInPolygon(item.position.xy, $0.floorPolygon) }?.id
    }

    func insideRooms(_ p: Vec2) -> Bool { plan.rooms.contains { Geo.pointInPolygon(p, $0.floorPolygon) } }

    func inward(of item: PlanItem, in room: FloorPlanData.Room) -> Vec2 {
        if let wall = item.wallId.flatMap({ plan.wall($0) }) {
            let n = Vec2(-wall.direction.y, wall.direction.x)
            return Geo.pointInPolygon(item.position.xy + n * 0.2, room.floorPolygon) ? n : n * -1
        }
        let toCentre = Geo.centroid(room.floorPolygon) - item.position.xy
        return toCentre.length > 1e-6 ? toCentre * (1 / toCentre.length) : Vec2(0, 0)
    }

    func distance(_ a: PlanItem, _ b: PlanItem) -> Double { manhattan(local(a.position.xy), local(b.position.xy)) }
    func manhattan(_ a: Vec2, _ b: Vec2) -> Double { abs(a.x - b.x) + abs(a.y - b.y) }
    func nearest(to item: PlanItem, in list: [PlanItem]) -> PlanItem? { list.min { distance(item, $0) < distance(item, $1) } }

    /// Visits the items nearest first, each time from the last one reached
    func nearestOrder(from start: PlanItem, _ list: [PlanItem]) -> [PlanItem] {
        var left = list, order: [PlanItem] = [], at = start
        while let next = left.min(by: { distance(at, $0) < distance(at, $1) }) {
            order.append(next)
            left.removeAll { $0.id == next.id }
            at = next
        }
        return order
    }

    func local(_ p: Vec2) -> Vec2 {
        let c = cos(angle), s = sin(angle)
        return Vec2(p.x * c + p.y * s, -p.x * s + p.y * c)
    }

    func world(_ p: Vec2) -> Vec2 {
        let c = cos(angle), s = sin(angle)
        return Vec2(p.x * c - p.y * s, p.x * s + p.y * c)
    }
}

/// Polyline helpers for runs
enum RoutePath {
    static func length(_ p: [Vec2]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } }

    static func closest(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Vec2 {
        let ab = b - a
        let len2 = ab.dot(ab)
        guard len2 > 1e-12 else { return a }
        return a + ab * min(max((p - a).dot(ab) / len2, 0), 1)
    }

    /// Without repeated points and without points in the middle of a straight stretch
    static func simplified(_ path: [Vec2]) -> [Vec2] {
        var out: [Vec2] = []
        for p in path where out.last.map({ ($0 - p).length > 0.001 }) ?? true { out.append(p) }
        var i = 1
        while i + 1 < out.count {
            let u = out[i] - out[i - 1], v = out[i + 1] - out[i]
            if abs(u.x * v.y - u.y * v.x) < 1e-6 * max(u.length * v.length, 1e-9) { out.remove(at: i) } else { i += 1 }
        }
        return out
    }
}
