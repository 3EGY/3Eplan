import Foundation

/// Which end of a wall moves when its length is set
enum WallEnd: String, CaseIterable, Codable {
    case start, end
}

enum WallEditError: Error, Equatable {
    case wallMissing
    /// The wall, or a wall joined to it, would become shorter than 10 cm or turn around
    case tooShort

    var message: String {
        switch self {
        case .wallMissing: return tr("This wall no longer exists.", "هذا الحائط لم يعد موجودًا.")
        case .tooShort: return tr("That is too far: a wall would become too short.", "المسافة كبيرة: أحد الحوائط سيصبح قصيرًا جدًا.")
        }
    }
}

/// One step of the wall tools
enum WallOperation: Equatable {
    /// Longer (positive) or shorter at one end, by metres
    case extend(WallEnd, by: Double, followers: Bool)
    /// Turn about one end; the other end moves this many metres sideways (positive = counter-clockwise)
    case rotate(pivot: WallEnd, by: Double, followers: Bool, snap: Bool)
    case thickness(Double)
    case height(Double)
    case linkThickness(Bool, building: Double)
    case linkHeight(Bool, building: Double)
}

/// Editing walls on the plan. A wall's start and end lie on its room-side face, so moving a wall moves that face.
/// Walls that meet it (at a corner, or stopping against it) stretch or shrink along their own line to stay joined;
/// its doors, windows, pilasters and elements move with it, and the room outlines follow.
enum WallEdit {
    /// Ends closer than this to a wall are joined to it
    static let joinTolerance = 0.2
    static let minLength = 0.1
    /// Walls closer than this to parallel (about 11°) don't meet at a corner
    static let parallelLimit = 0.98

    struct Edited {
        var plan: FloorPlanData
        var design: TradeDesign
    }

    struct Removal {
        var plan: FloorPlanData
        var design: TradeDesign
        var openings: Int
        var items: Int
    }

    // MARK: - Moving a wall

    /// Moves a wall across its own line: positive is outward (away from its first room, the room gets bigger).
    static func move(_ wallId: String, by distance: Double, plan: FloorPlanData, design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let wall = plan.wall(wallId) else { return .failure(.wallMissing) }
        guard abs(distance) > 1e-6 else { return .success(Edited(plan: plan, design: design)) }
        let n: Vec2 = wall.outward
        let shift: Vec2 = n * distance
        let dir: Vec2 = wall.direction
        let anchor: Vec2 = wall.start + shift

        // The wall itself: each end slides along the wall it is joined to
        var start: Vec2 = wall.start + shift
        var end: Vec2 = wall.end + shift
        if let y = neighbour(of: wall, at: .start, in: plan), let q = intersection(anchor, dir, y.start, y.direction) { start = q }
        if let y = neighbour(of: wall, at: .end, in: plan), let q = intersection(anchor, dir, y.start, y.direction) { end = q }
        guard isValid(start, end, along: dir) else { return .failure(.tooShort) }
        var changes: [String: (Vec2, Vec2)] = [wallId: (start, end)]

        // Walls that meet it: their end on it follows the new line
        for other in plan.walls where other.id != wallId && !isParallel(other, wall) {
            let od: Vec2 = other.direction
            var s: Vec2 = other.start
            var e: Vec2 = other.end
            var touched = false
            if Geo.distance(other.start, segment: wall.start, wall.end) < joinTolerance,
               let q = intersection(anchor, dir, other.start, od) {
                s = q
                touched = true
            }
            if Geo.distance(other.end, segment: wall.start, wall.end) < joinTolerance,
               let q = intersection(anchor, dir, other.start, od) {
                e = q
                touched = true
            }
            guard touched else { continue }
            guard isValid(s, e, along: od) else { return .failure(.tooShort) }
            changes[other.id] = (s, e)
        }

        var p = plan
        apply(changes, to: &p)
        // Pilasters built from this wall move with it
        for k in p.columns.indices where p.columns[k].wallIds.contains(wallId) {
            p.columns[k].center = p.columns[k].center + shift
        }
        // Room outlines: corners on this wall follow it
        for r in p.rooms.indices {
            p.rooms[r].floorPolygon = p.rooms[r].floorPolygon.map { (v: Vec2) -> Vec2 in
                movedVertex(v, wall: wall, distance: distance, plan: plan)
            }
        }
        p.recomputeDerived()
        clampOpenings(&p, walls: Set(changes.keys))

        var d = design
        for i in d.items.indices where d.items[i].wallId == wallId {
            d.items[i].position.x += shift.x
            d.items[i].position.y += shift.y
        }
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// A room corner on the moved wall slides along the other wall of that corner; other points on it move straight
    private static func movedVertex(_ v: Vec2, wall: FloorPlanData.Wall, distance: Double, plan: FloorPlanData) -> Vec2 {
        guard Geo.distance(v, segment: wall.start, wall.end) < joinTolerance else { return v }
        let n: Vec2 = wall.outward
        for other in plan.walls where other.id != wall.id && !isParallel(other, wall) {
            guard Geo.distance(v, segment: other.start, other.end) < joinTolerance else { continue }
            let od: Vec2 = other.direction
            let k: Double = od.dot(n)
            if abs(k) > 0.2 { return v + od * (distance / k) }
        }
        return v + n * distance
    }

    // MARK: - Length

    /// Sets the length by moving one end. When that end is joined to another wall, that wall moves so the room stays closed.
    static func setLength(_ wallId: String, to length: Double, moving end: WallEnd, plan: FloorPlanData,
                          design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let wall = plan.wall(wallId) else { return .failure(.wallMissing) }
        guard length >= minLength else { return .failure(.tooShort) }
        let dir: Vec2 = wall.direction
        let target: Vec2 = end == .end ? wall.start + dir * length : wall.end - dir * length
        if let nb = neighbour(of: wall, at: end, in: plan) {
            let d: Double = (target - nb.start).dot(nb.outward)
            return move(nb.id, by: d, plan: plan, design: design)
        }
        // A free end: only this wall changes
        let changes: [String: (Vec2, Vec2)] = [wallId: end == .end ? (wall.start, target) : (target, wall.end)]
        var p = plan
        apply(changes, to: &p)
        p.recomputeDerived()
        clampOpenings(&p, walls: [wallId])
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// Makes the wall longer (positive) or shorter at one end. With `followers` the wall joined at that end moves
    /// along so the room stays closed; without, only this wall changes and that end leaves the corner.
    static func extend(_ wallId: String, end: WallEnd, by delta: Double, followers: Bool, plan: FloorPlanData,
                       design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let wall = plan.wall(wallId) else { return .failure(.wallMissing) }
        let length: Double = (wall.end - wall.start).length + delta
        guard length >= minLength else { return .failure(.tooShort) }
        if followers { return setLength(wallId, to: length, moving: end, plan: plan, design: design) }
        let dir: Vec2 = wall.direction
        let seg: (Vec2, Vec2) = end == .end ? (wall.start, wall.start + dir * length) : (wall.end - dir * length, wall.end)
        var p = plan
        apply([wallId: seg], to: &p)
        p.recomputeDerived()
        clampOpenings(&p, walls: [wallId])
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// The end on the left of someone standing in the room facing the wall
    static func leftEnd(of wall: FloorPlanData.Wall) -> WallEnd {
        wall.direction.dot(wall.leftDirection) > 0 ? .end : .start
    }

    static func end(left: Bool, of wall: FloorPlanData.Wall) -> WallEnd {
        let l: WallEnd = leftEnd(of: wall)
        if left { return l }
        return l == .start ? .end : .start
    }

    /// The wall joined to `wall` at one end (at a corner, or the wall it stops against), if any
    static func neighbour(of wall: FloorPlanData.Wall, at end: WallEnd, in plan: FloorPlanData) -> FloorPlanData.Wall? {
        let p: Vec2 = end == .start ? wall.start : wall.end
        var best: (Double, FloorPlanData.Wall)?
        for other in plan.walls where other.id != wall.id && !isParallel(other, wall) {
            let d: Double = Geo.distance(p, segment: other.start, other.end)
            if d < joinTolerance, d < (best?.0 ?? .infinity) { best = (d, other) }
        }
        return best?.1
    }

    // MARK: - Thickness and height

    /// Sets the thickness and height. A value set here is the wall's own: it no longer follows the building settings.
    static func setSize(_ wallId: String, thickness: Double?, height: Double?, plan: FloorPlanData,
                        design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let i = plan.walls.firstIndex(where: { $0.id == wallId }) else { return .failure(.wallMissing) }
        var p = plan
        if let thickness {
            p.walls[i].thickness = clampThickness(thickness)
            p.walls[i].thicknessLinked = false
        }
        if let height {
            setHeight(clampHeight(height), wall: i, in: &p)
            p.walls[i].heightLinked = false
        }
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    static func clampThickness(_ t: Double) -> Double { min(max(t, 0.03), 1.0) }
    static func clampHeight(_ h: Double) -> Double { min(max(h, 0.3), 10) }

    /// Doors and windows stay inside the wall
    private static func setHeight(_ h: Double, wall i: Int, in p: inout FloorPlanData) {
        p.walls[i].height = h
        let wallId: String = p.walls[i].id
        for k in p.openings.indices where p.openings[k].wallId == wallId {
            let sill: Double = min(p.openings[k].sillHeight, max(h - 0.2, 0))
            p.openings[k].sillHeight = sill
            p.openings[k].height = min(p.openings[k].height, h - sill)
        }
    }

    // MARK: - Building settings

    /// Links the thickness to the building settings (taking its value now), or gives the wall its own
    static func linkThickness(_ wallId: String, _ linked: Bool, building: Double, plan: FloorPlanData,
                              design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let i = plan.walls.firstIndex(where: { $0.id == wallId }) else { return .failure(.wallMissing) }
        var p = plan
        p.walls[i].thicknessLinked = linked
        if linked { p.walls[i].thickness = clampThickness(building) }
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// Links the height to the building settings (taking its value now), or gives the wall its own
    static func linkHeight(_ wallId: String, _ linked: Bool, building: Double, plan: FloorPlanData,
                           design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let i = plan.walls.firstIndex(where: { $0.id == wallId }) else { return .failure(.wallMissing) }
        var p = plan
        p.walls[i].heightLinked = linked
        if linked { setHeight(clampHeight(building), wall: i, in: &p) }
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// Walls linked to the building settings take its thickness and height; nil when no wall changes
    static func followBuilding(thickness: Double, height: Double, plan: FloorPlanData, design: TradeDesign) -> Edited? {
        var p = plan
        var changed = false
        let t: Double = clampThickness(thickness)
        let h: Double = clampHeight(height)
        for i in p.walls.indices {
            if p.walls[i].followsBuildingThickness, abs(p.walls[i].thickness - t) > 1e-6 {
                p.walls[i].thickness = t
                // Stays linked once it is no longer at the old default
                p.walls[i].thicknessLinked = true
                changed = true
            }
            if p.walls[i].followsBuildingHeight, abs(p.walls[i].height - h) > 1e-6 {
                setHeight(h, wall: i, in: &p)
                changed = true
            }
        }
        guard changed else { return nil }
        var d = design
        PlacementEngine.reattach(&d, plan: p)
        return Edited(plan: p, design: d)
    }

    // MARK: - Turning

    /// Angles closer than this to a snap angle stop on it
    static let snapTolerance: Double = 1.0 * Double.pi / 180

    /// Turns the wall about one end: the other end moves `offset` metres sideways (positive turns counter-clockwise,
    /// seen from above). With `snap` it stops on the plan's directions (every 45°) and square with the walls at its ends.
    /// With `followers` the walls joined to it stretch or shrink so the corners stay closed.
    static func rotate(_ wallId: String, pivot: WallEnd, by offset: Double, followers: Bool, snap: Bool,
                       plan: FloorPlanData, design: TradeDesign) -> Result<Edited, WallEditError> {
        guard let wall = plan.wall(wallId) else { return .failure(.wallMissing) }
        let length: Double = (wall.end - wall.start).length
        guard length >= minLength else { return .failure(.tooShort) }
        guard abs(offset) > 1e-9 else { return .success(Edited(plan: plan, design: design)) }
        let d0: Vec2 = wall.direction
        let from: Double = atan2(d0.y, d0.x)
        var to: Double = from + atan2(offset, length)
        if snap, let s = snapAngle(from: from, to: to, wall: wall, plan: plan) { to = s }
        let turn: Double = wrapped(to - from)
        let u = Vec2(cos(to), sin(to))
        let pivotPoint: Vec2 = pivot == .start ? wall.start : wall.end
        let oldFree: Vec2 = pivot == .start ? wall.end : wall.start
        let freeEnd: WallEnd = pivot == .start ? .end : .start
        var free: Vec2 = pivot == .start ? pivotPoint + u * length : pivotPoint - u * length
        var changes: [String: (Vec2, Vec2)] = [:]
        if followers {
            if let nb = neighbour(of: wall, at: freeEnd, in: plan), abs(nb.direction.dot(u)) < parallelLimit,
               let q = intersection(pivotPoint, u, nb.start, nb.direction) {
                free = q
            }
            for other in plan.walls where other.id != wallId && !isParallel(other, wall) {
                let od: Vec2 = other.direction
                guard abs(od.dot(u)) < parallelLimit else { continue }
                var s: Vec2 = other.start
                var e: Vec2 = other.end
                var touched = false
                if Geo.distance(other.start, segment: wall.start, wall.end) < joinTolerance,
                   let q = intersection(pivotPoint, u, other.start, od) {
                    s = q
                    touched = true
                }
                if Geo.distance(other.end, segment: wall.start, wall.end) < joinTolerance,
                   let q = intersection(pivotPoint, u, other.start, od) {
                    e = q
                    touched = true
                }
                guard touched else { continue }
                guard isValid(s, e, along: od) else { return .failure(.tooShort) }
                changes[other.id] = (s, e)
            }
        }
        let start: Vec2 = pivot == .start ? pivotPoint : free
        let end: Vec2 = pivot == .start ? free : pivotPoint
        guard isValid(start, end, along: u) else { return .failure(.tooShort) }

        var p = plan
        apply(changes, to: &p)
        if let i = p.walls.firstIndex(where: { $0.id == wallId }) {
            p.walls[i].start = start
            p.walls[i].end = end
            // Doors and windows keep their distance from the end that stays
            if pivot == .end {
                let grown: Double = (end - start).length - length
                for k in p.openings.indices where p.openings[k].wallId == wallId { p.openings[k].centerOffset += grown }
            }
        }
        for k in p.columns.indices where p.columns[k].wallIds.contains(wallId) {
            p.columns[k].center = rotated(p.columns[k].center, about: pivotPoint, by: turn)
            p.columns[k].yaw += turn
        }
        if followers {
            for r in p.rooms.indices {
                p.rooms[r].floorPolygon = p.rooms[r].floorPolygon.map { (v: Vec2) -> Vec2 in
                    guard Geo.distance(v, segment: wall.start, wall.end) < joinTolerance else { return v }
                    if (v - oldFree).length < joinTolerance { return free }
                    if (v - pivotPoint).length < joinTolerance { return v }
                    return rotated(v, about: pivotPoint, by: turn)
                }
            }
        }
        p.recomputeDerived()
        clampOpenings(&p, walls: Set(changes.keys).union([wallId]))

        var d = design
        for i in d.items.indices where d.items[i].wallId == wallId {
            let q: Vec2 = rotated(d.items[i].position.xy, about: pivotPoint, by: turn)
            d.items[i].position.x = q.x
            d.items[i].position.y = q.y
        }
        PlacementEngine.reattach(&d, plan: p)
        return .success(Edited(plan: p, design: d))
    }

    /// The first snap angle met when turning from `from` to `to` (or within the tolerance past it); an angle the wall
    /// already sits on is skipped, so the next step leaves it
    static func snapAngle(from: Double, to: Double, wall: FloorPlanData.Wall, plan: FloorPlanData) -> Double? {
        let step: Double = wrapped(to - from)
        guard abs(step) > 1e-12 else { return nil }
        var targets: [Double] = []
        let base: Double = mainDirection(without: wall, in: plan)
        for k in 0..<8 { targets.append(base + Double(k) * Double.pi / 4) }
        for end in WallEnd.allCases {
            guard let nb = neighbour(of: wall, at: end, in: plan) else { continue }
            let a: Double = atan2(nb.direction.y, nb.direction.x)
            for k in 0..<4 { targets.append(a + Double(k) * Double.pi / 2) }
        }
        var best: Double?
        for t in targets {
            let ahead: Double = wrapped(t - from)
            guard abs(ahead) > 1e-6, ahead * step > 0 else { continue }
            let crossed: Bool = abs(ahead) <= abs(step)
            let near: Bool = abs(wrapped(t - to)) < snapTolerance
            guard crossed || near else { continue }
            if best == nil || abs(ahead) < abs(best!) { best = ahead }
        }
        guard let best else { return nil }
        return from + best
    }

    /// The angle in the corner between the wall and the wall joined at one end (degrees, 0–180), with that wall's id
    static func cornerAngle(_ wall: FloorPlanData.Wall, at end: WallEnd, in plan: FloorPlanData) -> (wallId: String, degrees: Double)? {
        guard let nb = neighbour(of: wall, at: end, in: plan) else { return nil }
        let joint: Vec2 = end == .start ? wall.start : wall.end
        let along: Vec2 = (end == .start ? wall.end : wall.start) - joint
        let far: Vec2 = (nb.start - joint).length > (nb.end - joint).length ? nb.start : nb.end
        let other: Vec2 = far - joint
        guard along.length > 1e-9, other.length > 1e-9 else { return nil }
        let c: Double = along.normalized.dot(other.normalized)
        return (nb.id, acos(min(max(c, -1), 1)) * 180 / Double.pi)
    }

    /// How far the wall is turned off the plan's nearest main direction (degrees, -45…45)
    static func skew(_ wall: FloorPlanData.Wall, in plan: FloorPlanData) -> Double {
        let quarter: Double = Double.pi / 2
        let rel: Double = atan2(wall.direction.y, wall.direction.x) - mainDirection(without: wall, in: plan)
        let off: Double = rel - (rel / quarter).rounded() * quarter
        return off * 180 / Double.pi
    }

    /// The plan's main direction from the other walls, so the wall being turned does not pull it along
    static func mainDirection(without wall: FloorPlanData.Wall, in plan: FloorPlanData) -> Double {
        let others: [FloorPlanData.Wall] = plan.walls.filter { $0.id != wall.id }
        return WallCleanup.dominantAngle(others.isEmpty ? plan.walls : others)
    }

    static func rotated(_ v: Vec2, about c: Vec2, by angle: Double) -> Vec2 {
        let d: Vec2 = v - c
        let cs: Double = cos(angle)
        let sn: Double = sin(angle)
        return c + Vec2(d.x * cs - d.y * sn, d.x * sn + d.y * cs)
    }

    /// The same angle in (-π, π]
    static func wrapped(_ a: Double) -> Double {
        var x: Double = a.truncatingRemainder(dividingBy: 2 * Double.pi)
        if x > Double.pi { x -= 2 * Double.pi }
        if x <= -Double.pi { x += 2 * Double.pi }
        return x
    }

    // MARK: - One step of the wall tools

    static func perform(_ op: WallOperation, on wallId: String, plan: FloorPlanData,
                        design: TradeDesign) -> Result<Edited, WallEditError> {
        switch op {
        case .extend(let end, let delta, let followers):
            return extend(wallId, end: end, by: delta, followers: followers, plan: plan, design: design)
        case .rotate(let pivot, let offset, let followers, let snap):
            return rotate(wallId, pivot: pivot, by: offset, followers: followers, snap: snap, plan: plan, design: design)
        case .thickness(let t):
            return setSize(wallId, thickness: t, height: nil, plan: plan, design: design)
        case .height(let h):
            return setSize(wallId, thickness: nil, height: h, plan: plan, design: design)
        case .linkThickness(let linked, let building):
            return linkThickness(wallId, linked, building: building, plan: plan, design: design)
        case .linkHeight(let linked, let building):
            return linkHeight(wallId, linked, building: building, plan: plan, design: design)
        }
    }

    // MARK: - Deleting and adding

    /// Deletes a wall with the doors and windows on it and the elements fixed to it (and their routes)
    static func delete(_ wallId: String, plan: FloorPlanData, design: TradeDesign) -> Result<Removal, WallEditError> {
        guard plan.wall(wallId) != nil else { return .failure(.wallMissing) }
        var p = plan
        let openings: Int = p.openings.filter { $0.wallId == wallId }.count
        p.walls.removeAll { $0.id == wallId }
        p.openings.removeAll { $0.wallId == wallId }
        for k in p.columns.indices where p.columns[k].wallIds.contains(wallId) {
            p.columns[k].wallIds.removeAll { $0 == wallId }
            // A pilaster is drawn by its walls; without them it stands on its own
            if p.columns[k].wallIds.isEmpty { p.columns[k].kind = .freestanding }
        }
        for k in p.sitePhotos.indices where p.sitePhotos[k].wallId == wallId { p.sitePhotos[k].wallId = nil }
        var d = design
        let fixed: [UUID] = d.items.filter { $0.wallId == wallId }.map(\.id)
        for id in fixed { d.removeItem(id) }
        p.recomputeDerived()
        return .success(Removal(plan: p, design: d, openings: openings, items: fixed.count))
    }

    /// Adds a wall between two points; it belongs to the room it stands in (or the rooms it borders)
    static func add(from a: Vec2, to b: Vec2, thickness: Double = 0.12, plan: FloorPlanData,
                    design: TradeDesign) -> Result<(Edited, String), WallEditError> {
        guard (b - a).length >= 0.2 else { return .failure(.tooShort) }
        let mid: Vec2 = (a + b) * 0.5
        var roomIds: [String] = plan.rooms.filter { Geo.pointInPolygon(mid, $0.floorPolygon) }.map(\.id)
        if roomIds.isEmpty {
            roomIds = plan.rooms.filter { Geo.distanceToEdges(mid, polygon: $0.floorPolygon) < 0.35 }.map(\.id)
        }
        let height: Double = roomIds.compactMap { plan.room($0)?.height }.max() ?? (plan.maxHeight > 0 ? plan.maxHeight : 2.7)
        let id = nextWallId(plan)
        let wall = FloorPlanData.Wall(id: id, roomIds: roomIds, start: a, end: b, length: 0, height: height,
                                      thickness: clampThickness(thickness), outward: Vec2(0, 0), measuredLength: nil, isCurved: false,
                                      thicknessLinked: true)
        var p = plan
        p.walls.append(wall)
        p.recomputeDerived()
        return .success((Edited(plan: p, design: design), id))
    }

    static func nextWallId(_ plan: FloorPlanData) -> String {
        let numbers: [Int] = plan.walls.compactMap { (w: FloorPlanData.Wall) -> Int? in
            w.id.hasPrefix("W") ? Int(w.id.dropFirst()) : nil
        }
        return String(format: "W%02d", (numbers.max() ?? 0) + 1)
    }

    // MARK: - Drawing a new wall

    /// Start of a new wall: a wall end within 25 cm, else a point on a wall within 20 cm, else the point itself
    static func snapStart(_ p: Vec2, in plan: FloorPlanData) -> Vec2 {
        if let q = nearestEnd(p, in: plan) { return q }
        if let w = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: joinTolerance) { return PlanGeometry.project(p, onto: w) }
        return p
    }

    /// End of a new wall: a wall end within 25 cm; otherwise square with the plan (within 8°), stopping on a wall it reaches
    static func snapEnd(from a: Vec2, tapped b: Vec2, in plan: FloorPlanData) -> Vec2 {
        if let q = nearestEnd(b, in: plan) { return q }
        let sq: Vec2 = squared(a, b, plan: plan)
        let u: Vec2 = (sq - a).normalized
        if let w = PlanGeometry.nearestWall(sq, in: plan.walls, tolerance: joinTolerance),
           abs(w.direction.dot(u)) < parallelLimit,
           let q = intersection(a, u, w.start, w.direction), (q - sq).length < 0.3 {
            return q
        }
        return sq
    }

    /// Turns a-b onto the plan's main directions when it is within 8° of one (the length stays)
    static func squared(_ a: Vec2, _ b: Vec2, plan: FloorPlanData) -> Vec2 {
        let v: Vec2 = b - a
        let len: Double = v.length
        guard len > 1e-6 else { return b }
        let base: Double = WallCleanup.dominantAngle(plan.walls)
        let quarter: Double = Double.pi / 2
        let rel: Double = atan2(v.y, v.x) - base
        let snapped: Double = (rel / quarter).rounded() * quarter
        guard abs(rel - snapped) < 8 * Double.pi / 180 else { return b }
        let t: Double = base + snapped
        return a + Vec2(cos(t), sin(t)) * len
    }

    private static func nearestEnd(_ p: Vec2, in plan: FloorPlanData) -> Vec2? {
        var best: (Double, Vec2)?
        for w in plan.walls {
            for q in [w.start, w.end] {
                let d: Double = (q - p).length
                if d < 0.25, d < (best?.0 ?? .infinity) { best = (d, q) }
            }
        }
        return best?.1
    }

    // MARK: - Helpers

    /// Where the line through a (direction u) meets the line through b (direction v)
    static func intersection(_ a: Vec2, _ u: Vec2, _ b: Vec2, _ v: Vec2) -> Vec2? {
        let cross: Double = u.x * v.y - u.y * v.x
        guard abs(cross) > 1e-9 else { return nil }
        let d: Vec2 = b - a
        let t: Double = (d.x * v.y - d.y * v.x) / cross
        return a + u * t
    }

    static func isParallel(_ a: FloorPlanData.Wall, _ b: FloorPlanData.Wall) -> Bool {
        abs(a.direction.dot(b.direction)) > parallelLimit
    }

    private static func isValid(_ s: Vec2, _ e: Vec2, along dir: Vec2) -> Bool {
        let v: Vec2 = e - s
        return v.length >= minLength && v.dot(dir) > 0
    }

    /// New ends for walls; their doors and windows keep their place in the room
    private static func apply(_ changes: [String: (Vec2, Vec2)], to p: inout FloorPlanData) {
        for (id, seg) in changes {
            guard let i = p.walls.firstIndex(where: { $0.id == id }) else { continue }
            let old = p.walls[i]
            let along: Double = (old.start - seg.0).dot(old.direction)
            p.walls[i].start = seg.0
            p.walls[i].end = seg.1
            for k in p.openings.indices where p.openings[k].wallId == id {
                p.openings[k].centerOffset += along
            }
        }
    }

    /// Doors and windows stay inside walls that got shorter
    private static func clampOpenings(_ p: inout FloorPlanData, walls: Set<String>) {
        for k in p.openings.indices where walls.contains(p.openings[k].wallId) {
            guard let w = p.wall(p.openings[k].wallId) else { continue }
            let width: Double = min(p.openings[k].width, w.length)
            p.openings[k].width = width
            p.openings[k].centerOffset = min(max(p.openings[k].centerOffset, width / 2), max(w.length - width / 2, width / 2))
        }
    }
}
