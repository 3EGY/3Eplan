import Foundation

/// A turn about the vertical axis followed by a move, in plan metres (Z up).
/// Places rooms scanned in a later session into an existing project.
struct PlanTransform: Equatable {
    /// Counter-clockwise, radians
    var angle: Double = 0
    var offset = Vec2(0, 0)

    static let identity = PlanTransform()

    var degrees: Double { angle * 180 / Double.pi }

    func rotate(_ v: Vec2) -> Vec2 {
        let c: Double = cos(angle)
        let s: Double = sin(angle)
        let x: Double = v.x * c - v.y * s
        let y: Double = v.x * s + v.y * c
        return Vec2(x, y)
    }

    func apply(_ p: Vec2) -> Vec2 {
        let turned: Vec2 = rotate(p)
        return turned + offset
    }

    func rotate(_ v: Vec3) -> Vec3 {
        let q: Vec2 = rotate(v.xy)
        return Vec3(q.x, q.y, v.z)
    }

    func apply(_ p: Vec3) -> Vec3 {
        let q: Vec2 = apply(p.xy)
        return Vec3(q.x, q.y, p.z)
    }

    var inverse: PlanTransform {
        let back = PlanTransform(angle: -angle)
        let moved: Vec2 = back.rotate(offset)
        return PlanTransform(angle: -angle, offset: moved * -1)
    }

    /// This transform followed by a turn of `delta` radians about `pivot`
    func rotated(by delta: Double, about pivot: Vec2) -> PlanTransform {
        let turn = PlanTransform(angle: delta)
        let relative: Vec2 = offset - pivot
        let moved: Vec2 = turn.rotate(relative) + pivot
        return PlanTransform(angle: angle + delta, offset: moved)
    }

    func moved(by d: Vec2) -> PlanTransform { PlanTransform(angle: angle, offset: offset + d) }
}

/// Adds rooms scanned later to an existing plan. A wall scanned from both sides becomes one wall shared by
/// both rooms, a door seen from both rooms is kept once, and every id and element code continues after
/// the existing ones, so nothing already in the project changes.
enum PlanMerge {
    struct Report: Equatable {
        var rooms = 0
        /// Walls (or pieces of walls) that are new
        var walls = 0
        /// New walls that turned out to be the other face of an existing wall
        var sharedWalls = 0
        var openings = 0
        /// Doors and windows of the new rooms that were already in the plan
        var sharedOpenings = 0
        var items = 0
    }

    /// Two parallel walls closer than this are the two faces of one wall (wall thickness plus scan error)
    static let maxWallGap = 0.45
    /// The uncovered rest of a shared wall is kept as its own wall only when at least this long
    static let minPiece = 0.3
    static let parallelCos: Double = cos(8.0 * Double.pi / 180)

    private struct WallPiece {
        var lo: Double
        var hi: Double
        var wallId: String
    }

    // MARK: - Moving the new rooms

    /// The plan and its elements moved by a transform: rooms, walls, columns, notes, photos and elements.
    static func transformed(_ plan: FloorPlanData, _ design: TradeDesign,
                            by t: PlanTransform) -> (plan: FloorPlanData, design: TradeDesign) {
        var p = plan
        for i in p.rooms.indices {
            p.rooms[i].floorPolygon = p.rooms[i].floorPolygon.map { (v: Vec2) -> Vec2 in t.apply(v) }
        }
        for i in p.walls.indices {
            p.walls[i].start = t.apply(p.walls[i].start)
            p.walls[i].end = t.apply(p.walls[i].end)
            p.walls[i].outward = t.rotate(p.walls[i].outward)
        }
        for i in p.columns.indices {
            p.columns[i].center = t.apply(p.columns[i].center)
            p.columns[i].yaw += t.angle
        }
        for i in p.stairs.indices {
            p.stairs[i].start = t.apply(p.stairs[i].start)
            p.stairs[i].yaw += t.angle
        }
        for i in p.fixtures.indices {
            p.fixtures[i].center = t.apply(p.fixtures[i].center)
            p.fixtures[i].yaw += t.angle
        }
        for i in p.annotations.indices {
            p.annotations[i].position = t.apply(p.annotations[i].position)
            p.annotations[i].endPosition = p.annotations[i].endPosition.map { (v: Vec3) -> Vec3 in t.apply(v) }
            p.annotations[i].cameraPosition = p.annotations[i].cameraPosition.map { (v: Vec3) -> Vec3 in t.apply(v) }
            p.annotations[i].cameraDirection = p.annotations[i].cameraDirection.map { (v: Vec3) -> Vec3 in t.rotate(v) }
        }
        for i in p.sitePhotos.indices {
            p.sitePhotos[i].cameraPosition = t.apply(p.sitePhotos[i].cameraPosition)
            p.sitePhotos[i].cameraDirection = t.rotate(p.sitePhotos[i].cameraDirection)
            p.sitePhotos[i].cameraUp = t.rotate(p.sitePhotos[i].cameraUp)
            p.sitePhotos[i].target = p.sitePhotos[i].target.map { (v: Vec3) -> Vec3 in t.apply(v) }
        }
        p.recomputeDerived()

        var d = design
        for i in d.items.indices {
            d.items[i].position = t.apply(d.items[i].position)
            if d.items[i].catalog.mount != .wall {
                d.items[i].rotation = normalizedDegrees(d.items[i].rotation + t.degrees)
            }
        }
        for i in d.routes.indices {
            d.routes[i].waypoints = d.routes[i].waypoints.map { (v: Vec2) -> Vec2 in t.apply(v) }
        }
        return (p, d)
    }

    static func normalizedDegrees(_ a: Double) -> Double {
        var r: Double = a.truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        return r
    }

    static func normalizedRadians(_ a: Double) -> Double { atan2(sin(a), cos(a)) }

    // MARK: - Placing by a shared door

    /// Doors and open passages: the openings that can join new rooms to the plan
    static func joinOpenings(_ plan: FloorPlanData) -> [FloorPlanData.Opening] {
        plan.openings.filter { $0.kind != .window && plan.wall($0.wallId) != nil }
    }

    static func center(of o: FloorPlanData.Opening, in plan: FloorPlanData) -> Vec2? {
        guard let w = plan.wall(o.wallId) else { return nil }
        return w.start + w.direction * o.centerOffset
    }

    /// Normal of the opening's wall pointing away from the plan's rooms
    static func awayNormal(of o: FloorPlanData.Opening, in plan: FloorPlanData) -> Vec2? {
        guard let w = plan.wall(o.wallId), let c = center(of: o, in: plan) else { return nil }
        let n: Vec2 = w.direction.perpendicular
        let probe: Vec2 = c + n * 0.3
        let inside: Bool = plan.rooms.contains { Geo.pointInPolygon(probe, $0.floorPolygon) }
        return inside ? n * -1 : n
    }

    /// The move that puts door `additionDoorId` of the new rooms into door `baseDoorId` of the plan, with the
    /// new rooms on the far side of that wall. `otherSide` puts them on the near side instead.
    static func alignByDoors(base: FloorPlanData, baseDoorId: String, addition: FloorPlanData, additionDoorId: String,
                             otherSide: Bool = false) -> PlanTransform? {
        guard let bo = base.opening(baseDoorId), let ao = addition.opening(additionDoorId),
              let wall = base.wall(bo.wallId),
              let bc = center(of: bo, in: base), let ac = center(of: ao, in: addition),
              let away = awayNormal(of: bo, in: base), let an = awayNormal(of: ao, in: addition) else { return nil }
        let bn: Vec2 = otherSide ? away * -1 : away
        // After the turn, the new door's "away from its rooms" normal must point back into the plan
        let target: Double = atan2(-bn.y, -bn.x)
        let current: Double = atan2(an.y, an.x)
        let angle: Double = normalizedRadians(target - current)
        let turn = PlanTransform(angle: angle)
        let thickness: Double = wall.thickness > 0 ? wall.thickness : 0.12
        let wanted: Vec2 = bc + bn * thickness
        let turnedDoor: Vec2 = turn.rotate(ac)
        return PlanTransform(angle: angle, offset: wanted - turnedDoor)
    }

    /// Where new rooms start when they could not be placed automatically: one metre to the right of the plan
    static func besidePlacement(base: FloorPlanData, addition: FloorPlanData) -> PlanTransform {
        guard !base.walls.isEmpty || !base.rooms.isEmpty, !addition.walls.isEmpty || !addition.rooms.isEmpty else { return .identity }
        let b = base.bounds
        let a = addition.bounds
        let dx: Double = b.max.x + 1.0 - a.min.x
        let dy: Double = b.min.y - a.min.y
        return PlanTransform(angle: 0, offset: Vec2(dx, dy))
    }

    /// True when a new room lies on top of an existing one (scanned twice, or placed wrongly)
    static func overlaps(base: FloorPlanData, addition: FloorPlanData) -> Bool {
        for r in addition.rooms where r.floorPolygon.count >= 3 {
            let c: Vec2 = Geo.centroid(r.floorPolygon)
            if base.rooms.contains(where: { Geo.pointInPolygon(c, $0.floorPolygon) }) { return true }
        }
        for r in base.rooms where r.floorPolygon.count >= 3 {
            let c: Vec2 = Geo.centroid(r.floorPolygon)
            if addition.rooms.contains(where: { Geo.pointInPolygon(c, $0.floorPolygon) }) { return true }
        }
        return false
    }

    // MARK: - Merging

    /// Adds the rooms of `addition` (already moved into the plan's coordinates) to `base`.
    static func merge(base: FloorPlanData, baseDesign: TradeDesign, addition: FloorPlanData,
                      additionDesign: TradeDesign) -> (plan: FloorPlanData, design: TradeDesign, report: Report) {
        var plan = base
        var report = Report()

        // Rooms
        var roomIds = Set(plan.rooms.map(\.id))
        var roomMap: [String: String] = [:]
        for room in addition.rooms {
            var r = room
            r.id = uniqueId("R", taken: &roomIds)
            roomMap[room.id] = r.id
            plan.rooms.append(r)
            report.rooms += 1
        }
        let mappedRooms: ([String]) -> [String] = { ids in ids.compactMap { roomMap[$0] } }

        // Walls: the parts of a new wall that face an existing wall join it; the rest stays a wall of its own
        var wallIds = Set(plan.walls.map(\.id))
        var pieces: [String: [WallPiece]] = [:]
        for wall in addition.walls {
            let newRooms: [String] = mappedRooms(wall.roomIds)
            let covered: [WallPiece] = coverage(of: wall, by: base.walls)
            if covered.isEmpty {
                var w = wall
                w.id = uniqueId("W", taken: &wallIds, width: 2)
                w.roomIds = newRooms
                plan.walls.append(w)
                pieces[wall.id] = [WallPiece(lo: 0, hi: .infinity, wallId: w.id)]
                report.walls += 1
                continue
            }
            report.sharedWalls += 1
            for piece in covered {
                guard let i = plan.walls.firstIndex(where: { $0.id == piece.wallId }) else { continue }
                for id in newRooms where !plan.walls[i].roomIds.contains(id) { plan.walls[i].roomIds.append(id) }
            }
            var list: [WallPiece] = covered
            let length: Double = (wall.end - wall.start).length
            let dir: Vec2 = wall.direction
            for gap in gaps(length: length, covered: covered) where gap.hi - gap.lo >= minPiece {
                var w = wall
                w.id = uniqueId("W", taken: &wallIds, width: 2)
                w.start = wall.start + dir * gap.lo
                w.end = wall.start + dir * gap.hi
                w.measuredLength = nil
                w.roomIds = newRooms
                plan.walls.append(w)
                list.append(WallPiece(lo: gap.lo, hi: gap.hi, wallId: w.id))
                report.walls += 1
            }
            pieces[wall.id] = list
        }
        plan.recomputeDerived()

        /// The wall that now carries a point of a new wall
        func carrierAlong(_ wallId: String, _ along: Double) -> String? {
            guard let list = pieces[wallId] else { return nil }
            return resolve(along, in: list)?.wallId
        }
        func carrierNear(_ wallId: String, _ point: Vec2) -> String? {
            guard let wall = addition.wall(wallId) else { return nil }
            let along: Double = (point - wall.start).dot(wall.direction)
            return carrierAlong(wallId, along)
        }

        // Doors, windows and openings; one already in the plan at the same place is not added twice
        var openingIds = Set(plan.openings.map(\.id))
        for o in addition.openings {
            guard let wall = addition.wall(o.wallId), let targetId = carrierAlong(o.wallId, o.centerOffset),
                  let target = plan.wall(targetId) else { continue }
            let center: Vec2 = wall.start + wall.direction * o.centerOffset
            let along: Double = (center - target.start).dot(target.direction)
            let targetLength: Double = (target.end - target.start).length
            let width: Double = min(o.width, targetLength)
            let at: Double = min(max(along, width / 2), targetLength - width / 2)
            let onExistingWall: Bool = base.wall(targetId) != nil
            let seen: Bool = plan.openings.contains { other in
                other.wallId == targetId && (other.kind == .window) == (o.kind == .window)
                    && abs(other.centerOffset - at) < 0.4
            }
            if onExistingWall && seen {
                report.sharedOpenings += 1
                continue
            }
            var copy = o
            copy.id = uniqueId(prefix(for: o.kind), taken: &openingIds)
            copy.wallId = targetId
            copy.centerOffset = at
            copy.width = width
            plan.openings.append(copy)
            report.openings += 1
        }

        // Columns, fixtures, notes and photos
        var columnIds = Set(plan.columns.map(\.id))
        for c in addition.columns {
            var copy = c
            copy.id = uniqueId("C", taken: &columnIds)
            copy.wallIds = c.wallIds.compactMap { id in carrierNear(id, c.center) }
            plan.columns.append(copy)
        }
        for s in addition.stairs {
            var copy = s
            copy.id = Stair.newId(in: plan.stairs.map(\.id))
            plan.stairs.append(copy)
        }
        var fixtureIds = Set(plan.fixtures.map(\.id))
        for f in addition.fixtures {
            var copy = f
            copy.id = uniqueId("F", taken: &fixtureIds)
            copy.roomId = f.roomId.flatMap { roomMap[$0] }
            plan.fixtures.append(copy)
        }
        var annotationIds = Set(plan.annotations.map(\.id))
        var number: Int = plan.nextAnnotationNumber
        for a in addition.annotations.sorted(by: { $0.number < $1.number }) {
            var copy = a
            copy.number = number
            number += 1
            let wanted = "P\(copy.number)"
            if annotationIds.contains(wanted) {
                copy.id = uniqueId("P", taken: &annotationIds)
            } else {
                copy.id = wanted
                annotationIds.insert(wanted)
            }
            plan.annotations.append(copy)
        }
        var photoIds = Set(plan.sitePhotos.map(\.id))
        for s in addition.sitePhotos {
            var copy = s
            copy.id = uniqueId("S", taken: &photoIds)
            copy.roomId = s.roomId.flatMap { roomMap[$0] }
            let looked: Vec2 = (s.target ?? s.cameraPosition).xy
            copy.wallId = s.wallId.flatMap { id in carrierNear(id, looked) }
            plan.sitePhotos.append(copy)
        }
        plan.recomputeDerived()

        // Elements keep their data and get codes after the existing ones
        var design = baseDesign
        for item in additionDesign.items {
            var copy = item
            copy.code = design.newCode(for: item.trade)
            copy.roomId = item.roomId.flatMap { roomMap[$0] }
            copy.wallId = item.wallId.flatMap { id in carrierNear(id, item.position.xy) }
            design.put(copy)
            report.items += 1
        }
        for route in additionDesign.routes {
            var copy = route
            copy.code = design.newRouteCode(for: route.layer)
            design.put(copy)
        }
        for finish in additionDesign.finishes {
            guard let id = roomMap[finish.roomId] else { continue }
            var copy = finish
            copy.roomId = id
            design.put(copy)
        }
        PlacementEngine.reattach(&design, plan: plan)
        return (plan, design, report)
    }

    // MARK: - Helpers

    /// The parts of `wall` that lie along one of `others`, as [lo, hi] distances from the wall's start
    private static func coverage(of wall: FloorPlanData.Wall, by others: [FloorPlanData.Wall]) -> [WallPiece] {
        let length: Double = (wall.end - wall.start).length
        guard length > 0.01 else { return [] }
        let dir: Vec2 = wall.direction
        let normal: Vec2 = dir.perpendicular
        var result: [WallPiece] = []
        for other in others {
            let otherLength: Double = (other.end - other.start).length
            guard otherLength > 0.01, abs(other.direction.dot(dir)) >= parallelCos else { continue }
            let d1: Double = abs((other.start - wall.start).dot(normal))
            let d2: Double = abs((other.end - wall.start).dot(normal))
            guard max(d1, d2) <= maxWallGap else { continue }
            let s: Double = (other.start - wall.start).dot(dir)
            let e: Double = (other.end - wall.start).dot(dir)
            let lo: Double = max(min(s, e), 0)
            let hi: Double = min(max(s, e), length)
            guard hi - lo >= 0.2 else { continue }
            result.append(WallPiece(lo: lo, hi: hi, wallId: other.id))
        }
        return result.sorted { $0.lo < $1.lo }
    }

    private static func gaps(length: Double, covered: [WallPiece]) -> [(lo: Double, hi: Double)] {
        var result: [(lo: Double, hi: Double)] = []
        var at: Double = 0
        for piece in covered.sorted(by: { $0.lo < $1.lo }) {
            if piece.lo > at { result.append((lo: at, hi: piece.lo)) }
            at = max(at, piece.hi)
        }
        if at < length { result.append((lo: at, hi: length)) }
        return result
    }

    private static func resolve(_ along: Double, in pieces: [WallPiece]) -> WallPiece? {
        if let hit = pieces.first(where: { along >= $0.lo - 0.01 && along <= $0.hi + 0.01 }) { return hit }
        func gap(_ p: WallPiece) -> Double {
            if along < p.lo { return p.lo - along }
            if along > p.hi { return along - p.hi }
            return 0
        }
        return pieces.min { gap($0) < gap($1) }
    }

    private static func prefix(for kind: FloorPlanData.OpeningKind) -> String {
        switch kind {
        case .door: return "D"
        case .window: return "WIN"
        case .opening: return "O"
        }
    }

    /// The next free id with this prefix: after the highest number already used, zero-padded to `width` digits
    private static func uniqueId(_ prefix: String, taken: inout Set<String>, width: Int = 0) -> String {
        var n: Int = 1
        for id in taken where id.hasPrefix(prefix) {
            if let k = Int(id.dropFirst(prefix.count)) { n = max(n, k + 1) }
        }
        func make(_ k: Int) -> String {
            let digits = String(k)
            let pad = String(repeating: "0", count: max(0, width - digits.count))
            return prefix + pad + digits
        }
        var id = make(n)
        while taken.contains(id) {
            n += 1
            id = make(n)
        }
        taken.insert(id)
        return id
    }
}
