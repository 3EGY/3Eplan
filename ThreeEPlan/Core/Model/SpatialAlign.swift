import Foundation

/// North on the plan, learnt from the phone's compass while scanning and whenever the camera is lined up with the
/// rooms. Kept as a weighted sum of unit vectors, so readings from many sessions add up and stray ones even out.
/// Angles are radians counter-clockwise from the plan's +X axis (seen from above).
struct NorthEstimate: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var weight: Double = 0
    var samples: Int = 0
    var updatedAt: Date?

    /// Older readings fade once this much weight has gathered, so the latest sessions count
    static let maxWeight = 600.0

    var isEmpty: Bool { samples == 0 || weight <= 0 }

    /// The direction of north on the plan
    var angle: Double? {
        guard !isEmpty, (x * x + y * y) > 1e-12 else { return nil }
        return atan2(y, x)
    }

    var unit: Vec2? { angle.map { Vec2(cos($0), sin($0)) } }

    /// How well the readings agree, 0…1
    var agreement: Double { weight > 0 ? min(1, (x * x + y * y).squareRoot() / weight) : 0 }

    /// Circular spread of the readings, degrees
    var spreadDegrees: Double {
        let r = agreement
        guard r > 0 else { return 180 }
        return min(180, (-2 * log(r)).squareRoot() * 180 / .pi)
    }

    /// Enough readings that agree well enough to guide the camera
    var isReliable: Bool { samples >= 8 && spreadDegrees <= 30 }

    mutating func add(angle: Double, weight w: Double = 1, at date: Date = Date()) {
        guard w > 0, angle.isFinite else { return }
        x += cos(angle) * w
        y += sin(angle) * w
        weight += w
        samples += 1
        updatedAt = date
        fade()
    }

    mutating func merge(_ other: NorthEstimate) {
        guard !other.isEmpty else { return }
        x += other.x
        y += other.y
        weight += other.weight
        samples += other.samples
        if let d = other.updatedAt, updatedAt.map({ $0 < d }) ?? true { updatedAt = d }
        fade()
    }

    /// The same readings turned counter-clockwise by this angle (from a session's axes to the plan: by −yaw)
    func turned(by yaw: Double) -> NorthEstimate {
        var e = self
        let c = cos(yaw), s = sin(yaw)
        e.x = x * c - y * s
        e.y = x * s + y * c
        return e
    }

    private mutating func fade() {
        guard weight > Self.maxWeight else { return }
        let k = Self.maxWeight / weight
        x *= k
        y *= k
        weight = Self.maxWeight
    }

    /// Compass direction of a plan direction, degrees clockwise from north (0 = north, 90 = east)
    func bearing(of direction: Vec2) -> Double? {
        guard let n = angle, direction.length > 0 else { return nil }
        let a = atan2(direction.y, direction.x)
        return SpatialAlign.degrees360((n - a) * 180 / .pi)
    }
}

/// How the plan lies on the floor of a camera session: plan point p lands at R(yaw)·p + origin, in the AR world's
/// horizontal axes seen from above (x = world x, y = −world z).
struct PlanPlacement: Codable, Equatable {
    var yaw: Double = 0
    var origin = Vec2(0, 0)

    static let identity = PlanPlacement()

    func apply(_ p: Vec2) -> Vec2 { applyDirection(p) + origin }

    func applyDirection(_ d: Vec2) -> Vec2 {
        let c = cos(yaw), s = sin(yaw)
        return Vec2(d.x * c - d.y * s, d.x * s + d.y * c)
    }

    func inverse(_ q: Vec2) -> Vec2 { inverseDirection(q - origin) }

    func inverseDirection(_ d: Vec2) -> Vec2 {
        let c = cos(yaw), s = sin(yaw)
        return Vec2(d.x * c + d.y * s, -d.x * s + d.y * c)
    }

    /// Undoes this placement
    var inverted: PlanPlacement {
        PlanPlacement(yaw: -yaw, origin: inverseDirection(origin) * -1)
    }

    /// First `inner`, then this one
    func after(_ inner: PlanPlacement) -> PlanPlacement {
        PlanPlacement(yaw: SpatialAlign.wrap(yaw + inner.yaw), origin: apply(inner.origin))
    }

    /// How far apart two placements put things near the plan (metres, radians)
    func difference(_ other: PlanPlacement) -> (shift: Double, turn: Double) {
        ((origin - other.origin).length, abs(SpatialAlign.wrap(yaw - other.yaw)))
    }

    /// The turn and shift that take plan points a, b to where they were found (qa, qb); the found distance may differ
    /// a little from the plan's, so the middle points are matched
    static func fit(plan a: Vec2, _ b: Vec2, found qa: Vec2, _ qb: Vec2) -> PlanPlacement {
        let dp = b - a
        let dq = qb - qa
        let yaw = SpatialAlign.wrap(atan2(dq.y, dq.x) - atan2(dp.y, dp.x))
        var p = PlanPlacement(yaw: yaw)
        let midPlan = (a + b) * 0.5
        let midFound = (qa + qb) * 0.5
        p.origin = midFound - p.applyDirection(midPlan)
        return p
    }
}

/// A wall as seen standing in a room facing it: its two ends and the direction away from the person
struct WallFace: Equatable {
    var wallId: String
    var left: Vec2
    var right: Vec2
    /// Out of the room, the way the person facing the wall looks
    var outward: Vec2

    var length: Double { (right - left).length }
}

/// Lining the camera up with the plan quickly: tap the two ends of one wall, helped by north
enum SpatialAlign {
    /// The wall seen from this room. Start and end lie on the face of the wall's own room; from the room on the other
    /// side (a shared wall) the face is a wall thickness further out and left and right swap.
    static func face(of wall: FloorPlanData.Wall, in room: FloorPlanData.Room? = nil) -> WallFace {
        var outward = wall.outward
        var shift = Vec2(0, 0)
        if let room, room.floorPolygon.count >= 3 {
            let mid = wall.midpoint
            let inside = Geo.pointInPolygon(mid - outward * 0.2, room.floorPolygon)
            let beyond = Geo.pointInPolygon(mid + outward * (wall.thickness + 0.2), room.floorPolygon)
            if !inside && beyond {
                shift = outward * wall.thickness
                outward = outward * -1
            }
        }
        let a = wall.start + shift, b = wall.end + shift
        let leftward = outward.perpendicular
        let leftEnd: Bool = (b - a).dot(leftward) > 0
        return WallFace(wallId: wall.id, left: leftEnd ? b : a, right: leftEnd ? a : b, outward: outward)
    }

    struct Result: Equatable {
        var placement: PlanPlacement
        /// Found length minus the wall's length (metres)
        var lengthError: Double
        /// Difference from the turn north expected (radians), when north is known
        var northError: Double?

        /// Good enough to use without asking
        var isGood: Bool { abs(lengthError) <= 0.2 && (northError.map { abs($0) <= 0.6 } ?? true) }
    }

    /// The wall's left and right ends were found at these points (world horizontal axes, as in PlanPlacement)
    static func align(face: WallFace, left: Vec2, right: Vec2, expectedYaw: Double? = nil) -> Result {
        let placement = PlanPlacement.fit(plan: face.left, face.right, found: left, right)
        let found = (right - left).length
        let northError = expectedYaw.map { wrap(placement.yaw - $0) }
        return Result(placement: placement, lengthError: found - face.length, northError: northError)
    }

    /// The turn of the plan in this session, from where north is on the plan and where the compass says it is now
    static func expectedYaw(northOnPlan: Double, northInSession: Double) -> Double {
        wrap(northInSession - northOnPlan)
    }

    /// North in the session's horizontal axes, from the camera's horizontal direction there and the compass bearing
    /// of that direction (radians clockwise from north)
    static func northAngle(cameraDirection f: Vec2, bearing: Double) -> Double {
        wrap(atan2(f.y, f.x) + bearing)
    }

    /// Of these walls, the one the camera faces, and how far off it is (radians); a longer wall wins a near tie
    static func facingWall(_ faces: [WallFace], cameraDirection: Vec2, yaw: Double,
                           minLength: Double = 0.6) -> (face: WallFace, off: Double)? {
        let f = PlanPlacement(yaw: yaw).inverseDirection(cameraDirection).normalized
        guard f.length > 0 else { return nil }
        var best: (face: WallFace, off: Double)?
        for w in faces where w.length >= minLength {
            let off = abs(signedAngle(from: f, to: w.outward))
            if let b = best {
                if off < b.off - 0.05 || (abs(off - b.off) <= 0.05 && w.length > b.face.length) { best = (w, off) }
            } else {
                best = (w, off)
            }
        }
        return best
    }

    /// How far to turn to face this wall, radians: positive = to the left
    static func turn(toFace face: WallFace, cameraDirection: Vec2, yaw: Double) -> Double {
        let f = PlanPlacement(yaw: yaw).inverseDirection(cameraDirection)
        return signedAngle(from: f, to: face.outward)
    }

    static func signedAngle(from a: Vec2, to b: Vec2) -> Double {
        wrap(atan2(b.y, b.x) - atan2(a.y, a.x))
    }

    /// −π…π
    static func wrap(_ a: Double) -> Double {
        var r = a.truncatingRemainder(dividingBy: 2 * .pi)
        if r > .pi { r -= 2 * .pi }
        if r <= -.pi { r += 2 * .pi }
        return r
    }

    /// 0…360
    static func degrees360(_ d: Double) -> Double {
        var r = d.truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        return r
    }

    // MARK: - Locking on the real walls

    /// A wall surface the camera found, in the session's horizontal axes
    struct SeenWall: Equatable {
        var center: Vec2
        /// Along the surface (either way)
        var direction: Vec2
        var length: Double
    }

    struct Refinement: Equatable {
        var placement: PlanPlacement
        /// Plan walls a real surface was matched to
        var walls: Int
        /// The turn and shift it took (radians, metres)
        var turn: Double
        var shift: Double
    }

    /// Moves the plan so its walls lie on the wall surfaces the camera sees: each surface is matched to the plan wall
    /// face it is parallel and close to (on the side the camera is on), then one small turn and shift fits them all.
    /// The two tapped corners can be a few centimetres off; the surfaces are accurate to about one. A shift along
    /// walls that all run one way is not guessed. Nil when nothing matches, or when the fit would move the plan more
    /// than a slip of the corners could (then the surface is probably furniture or another wall).
    static func refine(_ placement: PlanPlacement, faces: [WallFace], seen: [SeenWall], camera: Vec2?,
                       maxDistance: Double = 0.2, maxAngle: Double = 10 * .pi / 180,
                       maxTurn: Double = 5 * .pi / 180, maxShift: Double = 0.3) -> Refinement? {
        let eye: Vec2? = camera.map { placement.inverse($0) }
        var pairs: [(wall: String, point: Vec2, normal: Vec2, foot: Vec2, angle: Double, weight: Double)] = []
        for wall in seen where wall.length >= 0.4 {
            let c = placement.inverse(wall.center)
            let d = placement.inverseDirection(wall.direction).normalized
            var best: (face: WallFace, distance: Double, s: Double)?
            for face in faces where face.length >= 0.3 {
                let u = (face.right - face.left).normalized
                let n = face.outward
                let cross = u.x * d.y - u.y * d.x
                guard abs(cross) <= sin(maxAngle) else { continue }
                let distance = abs(n.dot(c - face.left))
                let s = u.dot(c - face.left)
                guard distance <= maxDistance, s >= -0.3, s <= face.length + 0.3 else { continue }
                // The surface seen is the face on the camera's side
                if let eye, n.dot(eye - face.left) >= 0 { continue }
                if best == nil || distance < best!.distance { best = (face, distance, s) }
            }
            guard let match = best else { continue }
            let u = (match.face.right - match.face.left).normalized
            var a = atan2(u.x * d.y - u.y * d.x, u.dot(d))
            if a > .pi / 2 { a -= .pi }
            if a < -.pi / 2 { a += .pi }
            let foot = match.face.left + u * min(max(match.s, 0), match.face.length)
            pairs.append((match.face.wallId, c, match.face.outward, foot, a, min(wall.length, match.face.length)))
        }
        guard !pairs.isEmpty else { return nil }
        let total = pairs.reduce(0) { $0 + $1.weight }
        let turn = pairs.reduce(0) { $0 + $1.angle * $1.weight } / total
        let g = pairs.reduce(Vec2(0, 0)) { $0 + $1.foot * ($1.weight / total) }
        let spin = PlanPlacement(yaw: turn)
        // After turning about g, each face should move along its normal by the gap to its surface
        var a11 = 0.0, a12 = 0.0, a22 = 0.0, b1 = 0.0, b2 = 0.0
        for p in pairs {
            let n = spin.applyDirection(p.normal)
            let f = spin.applyDirection(p.foot - g) + g
            let gap = n.dot(p.point - f)
            a11 += p.weight * n.x * n.x
            a12 += p.weight * n.x * n.y
            a22 += p.weight * n.y * n.y
            b1 += p.weight * gap * n.x
            b2 += p.weight * gap * n.y
        }
        let lambda = 1e-3 * total
        a11 += lambda
        a22 += lambda
        let det = a11 * a22 - a12 * a12
        guard abs(det) > 1e-12 else { return nil }
        let t = Vec2((b1 * a22 - b2 * a12) / det, (a11 * b2 - a12 * b1) / det)
        guard abs(turn) <= maxTurn, t.length <= maxShift else { return nil }
        // Plan point x moves to spin(x − g) + g + t; the session sees it through the old placement
        let moved = g + t - spin.applyDirection(g)
        let refined = PlanPlacement(yaw: wrap(placement.yaw + turn), origin: placement.apply(moved))
        return Refinement(placement: refined, walls: Set(pairs.map { $0.wall }).count, turn: turn, shift: t.length)
    }

    /// The name of a compass direction (eight points)
    static func compassName(_ bearing: Double) -> String {
        let names = [tr("north", "الشمال"), tr("north-east", "الشمال الشرقي"), tr("east", "الشرق"), tr("south-east", "الجنوب الشرقي"),
                     tr("south", "الجنوب"), tr("south-west", "الجنوب الغربي"), tr("west", "الغرب"), tr("north-west", "الشمال الغربي")]
        let i = Int((degrees360(bearing) + 22.5) / 45) % 8
        return names[i]
    }
}
