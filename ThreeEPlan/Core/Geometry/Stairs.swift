import Foundation

/// A staircase: where it starts (the middle of the lowest edge), which way it climbs, and its steps.
/// In a project the lengths are metres; in a drawing the plan lengths are drawing units (`rise` and `base` stay metres).
struct Stair: Codable, Identifiable, Hashable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case straight, lShape, uShape
        var id: String { rawValue }
        var title: String {
            switch self {
            case .straight: return tr("Straight", "مستقيم")
            case .lShape: return tr("L-shaped", "حرف L")
            case .uShape: return tr("Two flights (U)", "قلبتان (U)")
            }
        }
    }

    var id: String
    /// Middle of the bottom edge of the first step
    var start: Vec2
    /// The way up from the start, radians counter-clockwise from X
    var yaw: Double
    var width: Double
    /// Depth of one step
    var tread: Double
    /// Number of steps, the landing counted as one
    var steps: Int
    /// Height climbed, metres
    var rise: Double
    /// Level of the bottom above the floor, metres: 0 for a stair going up, −rise for one going down to the floor below
    var base: Double = 0
    var shape: Shape = .straight
    /// L and U stairs: which way they turn while climbing
    var turnsRight: Bool = true
    /// L and U stairs: steps before the landing (nil = half)
    var firstSteps: Int?
    /// U stairs: space between the two flights
    var gap: Double?
    /// L and U stairs: depth of the landing (nil = the width)
    var landing: Double?
    /// detected = found automatically, manual = added by the user
    var source: String = "manual"

    init(id: String, start: Vec2, yaw: Double, width: Double, tread: Double, steps: Int, rise: Double, base: Double = 0,
         shape: Shape = .straight, turnsRight: Bool = true, firstSteps: Int? = nil, gap: Double? = nil, landing: Double? = nil,
         source: String = "manual") {
        self.id = id
        self.start = start
        self.yaw = yaw
        self.width = width
        self.tread = tread
        self.steps = steps
        self.rise = rise
        self.base = base
        self.shape = shape
        self.turnsRight = turnsRight
        self.firstSteps = firstSteps
        self.gap = gap
        self.landing = landing
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, start, yaw, width, tread, steps, rise, base, shape, turnsRight, firstSteps, gap, landing, source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start = try c.decode(Vec2.self, forKey: .start)
        yaw = try c.decode(Double.self, forKey: .yaw)
        width = (try? c.decode(Double.self, forKey: .width)) ?? 1
        tread = (try? c.decode(Double.self, forKey: .tread)) ?? Stair.usualTread
        steps = (try? c.decode(Int.self, forKey: .steps)) ?? 16
        rise = (try? c.decode(Double.self, forKey: .rise)) ?? 2.8
        base = (try? c.decode(Double.self, forKey: .base)) ?? 0
        shape = (try? c.decode(Shape.self, forKey: .shape)) ?? .straight
        turnsRight = (try? c.decode(Bool.self, forKey: .turnsRight)) ?? true
        firstSteps = try? c.decode(Int.self, forKey: .firstSteps)
        gap = try? c.decode(Double.self, forKey: .gap)
        landing = try? c.decode(Double.self, forKey: .landing)
        source = (try? c.decode(String.self, forKey: .source)) ?? "manual"
    }

    static let usualTread = 0.28
    static let usualRiser = 0.165

    var count: Int { max(2, min(steps, 200)) }
    var riser: Double { rise / Double(count) }
    /// The way up
    var direction: Vec2 { Vec2(cos(yaw), sin(yaw)) }
    /// To the right hand of someone climbing
    var right: Vec2 { Vec2(sin(yaw), -cos(yaw)) }
    var landingDepth: Double { max(landing ?? width, 0.01) }
    var flightGap: Double { max(gap ?? 0, 0) }
    /// It leads down from this floor rather than up
    var leadsDown: Bool { base < -0.01 }

    /// Steps in the first and second flights (a straight stair has one flight)
    var flights: (first: Int, second: Int) {
        guard shape != .straight else { return (count, 0) }
        let most = max(1, count - 2)
        let first = min(max(firstSteps ?? (count - 1) / 2, 1), most)
        return (first, max(1, count - 1 - first))
    }

    private var side: Double { turnsRight ? 1 : -1 }

    /// A point `u` to the right and `v` forward of the start
    private func at(_ u: Double, _ v: Double) -> Vec2 {
        let across: Vec2 = right * u
        let ahead: Vec2 = direction * v
        return start + across + ahead
    }

    private func quad(_ u0: Double, _ u1: Double, _ v0: Double, _ v1: Double) -> [Vec2] {
        Geo.ensureCCW([at(u0, v0), at(u1, v0), at(u1, v1), at(u0, v1)])
    }

    /// One step: its outline on the plan and the level of its top above the floor
    struct Step: Equatable {
        var polygon: [Vec2]
        var top: Double
        var isLanding: Bool
    }

    /// Every step from the bottom up
    var stepList: [Step] {
        let half = width / 2
        let (first, second) = flights
        var out: [Step] = []
        func top(_ n: Int) -> Double { base + riser * Double(n) }
        for i in 0..<first {
            let v = Double(i) * tread
            out.append(Step(polygon: quad(-half, half, v, v + tread), top: top(i + 1), isLanding: false))
        }
        guard shape != .straight else { return out }
        let v0 = Double(first) * tread
        let v1 = v0 + landingDepth
        if shape == .lShape {
            out.append(Step(polygon: quad(-half, half, v0, v1), top: top(first + 1), isLanding: true))
            for j in 0..<second {
                let u0 = side * (half + Double(j) * tread)
                let u1 = side * (half + Double(j + 1) * tread)
                out.append(Step(polygon: quad(u0, u1, v0, v1), top: top(first + 2 + j), isLanding: false))
            }
        } else {
            let inner = side * (half + flightGap)
            let outer = side * (half + flightGap + width)
            out.append(Step(polygon: quad(-side * half, outer, v0, v1), top: top(first + 1), isLanding: true))
            for j in 0..<second {
                let hi = v0 - Double(j) * tread
                out.append(Step(polygon: quad(inner, outer, hi - tread, hi), top: top(first + 2 + j), isLanding: false))
            }
        }
        return out
    }

    /// The line walked from the bottom to the top
    var path: [Vec2] {
        let (first, second) = flights
        let v0 = Double(first) * tread
        switch shape {
        case .straight:
            return [at(0, 0), at(0, v0)]
        case .lShape:
            let mid = v0 + landingDepth / 2
            let end = side * (width / 2 + Double(second) * tread)
            return [at(0, 0), at(0, mid), at(end, mid)]
        case .uShape:
            let mid = v0 + landingDepth / 2
            let across = side * (width + flightGap)
            return [at(0, 0), at(0, mid), at(across, mid), at(across, v0 - Double(second) * tread)]
        }
    }

    var corners: [Vec2] { stepList.flatMap(\.polygon) }

    /// Middle of its rectangle on the plan
    var center: Vec2 {
        let pts = corners
        guard let f = pts.first else { return start }
        var lo = f, hi = f
        for p in pts {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        return (lo + hi) * 0.5
    }

    func contains(_ p: Vec2, tolerance: Double = 0) -> Bool {
        stepList.contains { s in
            Geo.pointInPolygon(p, s.polygon) || (tolerance > 0 && Geo.distanceToEdges(p, polygon: s.polygon) <= tolerance)
        }
    }

    /// Whether the other stair is in the same place
    func covers(_ other: Stair) -> Bool {
        (center - other.center).length < 0.5 * max(width, other.width) || contains(other.center) || other.contains(center)
    }

    /// Length on the plan along the walking line
    var run: Double { CADDrawing.length(path) }

    // MARK: - Changes

    /// Same place, but the bottom becomes the top: what was going up now goes down
    func flipped() -> Stair {
        var s = self
        let line = path
        guard line.count >= 2 else { return s }
        let end = line[line.count - 1]
        let back = line[line.count - 2] - end
        s.start = end
        s.yaw = atan2(back.y, back.x)
        if shape != .straight {
            let f = flights
            s.firstSteps = f.second
            s.turnsRight.toggle()
        }
        return s
    }

    func moved(by d: Vec2) -> Stair {
        var s = self
        s.start = start + d
        return s
    }

    /// Turned about its own middle (radians, counter-clockwise)
    func rotated(by angle: Double) -> Stair {
        let pivot = center
        let d = start - pivot
        let c = cos(angle), n = sin(angle)
        var s = self
        s.start = pivot + Vec2(d.x * c - d.y * n, d.x * n + d.y * c)
        s.yaw = yaw + angle
        return s
    }

    /// Plan lengths multiplied, with `origin` becoming (0, 0): drawing units → metres of its 3D model
    func scaled(_ k: Double, origin: Vec2 = Vec2(0, 0)) -> Stair {
        var s = self
        s.start = (start - origin) * k
        s.width = width * k
        s.tread = tread * k
        s.gap = gap.map { $0 * k }
        s.landing = landing.map { $0 * k }
        return s
    }

    /// The way back: metres of the 3D model → drawing units
    func unscaled(_ k: Double, origin: Vec2 = Vec2(0, 0)) -> Stair {
        var s = scaled(1 / k)
        s.start = start * (1 / k) + origin
        return s
    }

    /// Sizes kept within what can be built
    func sane() -> Stair {
        var s = self
        s.width = min(max(width, 0.3), 10)
        s.tread = min(max(tread, 0.1), 2)
        s.steps = min(max(steps, 2), 200)
        s.rise = min(max(rise, 0.05), 50)
        if shape != .straight { s.steps = max(s.steps, 3) }
        return s
    }

    // MARK: - New stairs

    /// A stair placed by hand at a point: 1 m wide, from the floor to the ceiling
    static func placed(at p: Vec2, yaw: Double, height: Double, id: String) -> Stair {
        let rise = max(height, 0.3)
        let n = max(2, Int((rise / usualRiser).rounded()))
        var s = Stair(id: id, start: p, yaw: yaw, width: 1, tread: usualTread, steps: n, rise: rise)
        s = s.moved(by: p - s.center)
        return s
    }

    /// A stair from a box found by the scanner: it runs along the box's long side
    static func scanned(center: Vec2, size: Vec3, yaw: Double, id: String) -> Stair {
        let alongX = size.x >= size.y
        let length = max(alongX ? size.x : size.y, 0.3)
        let width = max(alongX ? size.y : size.x, 0.3)
        let way = alongX ? yaw : yaw + Double.pi / 2
        let n = max(2, Int((length / usualTread).rounded()))
        let d = Vec2(cos(way), sin(way))
        let rise = size.z > 0.3 ? size.z : Double(n) * usualRiser
        return Stair(id: id, start: center - d * (length / 2), yaw: way, width: width, tread: length / Double(n), steps: n,
                     rise: rise, source: "detected")
    }

    /// Stairs the scanner found among the objects (and old projects' "stairs" elements) become stairs of the plan.
    /// Returns how many.
    @discardableResult
    static func adopt(plan: inout FloorPlanData, design: inout TradeDesign) -> Int {
        var made = 0
        for item in design.items where item.typeId == "fu.stairs" && item.source == "scan" {
            let id = newId(in: plan.stairs.map(\.id))
            plan.stairs.append(scanned(center: item.position.xy, size: item.resolvedSize, yaw: item.rotation * Double.pi / 180, id: id))
            design.removeItem(item.id)
            made += 1
        }
        for f in plan.fixtures where f.category == "stairs" {
            let id = newId(in: plan.stairs.map(\.id))
            plan.stairs.append(scanned(center: f.center.xy, size: f.size, yaw: f.yaw, id: id))
            plan.fixtures.removeAll { $0.id == f.id }
            made += 1
        }
        return made
    }

    static func newId(in taken: [String]) -> String {
        var n = 1
        while taken.contains("ST\(n)") { n += 1 }
        return "ST\(n)"
    }

    // MARK: - Drawing

    /// Plan symbol: the steps, the walking line and an arrow pointing up, with the word beside its start
    func planShapes(textHeight: Double = 0.14) -> [DrawingShape] {
        var out: [DrawingShape] = stepList.map { DrawingShape.polyline($0.polygon, closed: true, filled: false) }
        let line = path
        out.append(.polyline(line, closed: false, filled: false))
        guard line.count >= 2 else { return out }
        out.append(.circle(line[0], radius: textHeight * 0.35, filled: true))
        let tip = line[line.count - 1]
        let u = (tip - line[line.count - 2]).normalized
        let side: Vec2 = u.perpendicular * (textHeight * 0.7)
        let tail: Vec2 = tip - u * (textHeight * 1.6)
        out.append(.polyline([tip, tail + side, tail - side], closed: true, filled: true))
        let word = leadsDown ? tr("DN", "نزول") : tr("UP", "صعود")
        let from: Vec2 = leadsDown ? tip : line[0]
        let inward: Vec2 = leadsDown ? u * -1 : (line[1] - line[0]).normalized
        out.append(.text(word, at: from + inward * (textHeight * 1.6) + inward.perpendicular * (textHeight * 1.1), height: textHeight,
                         angle: 0, align: .center))
        return out
    }

    /// Thickness under each step in 3D
    static let slab = 0.15

    /// Boxes of the 3D model: outline and heights of every step
    var blocks: [(polygon: [Vec2], z0: Double, z1: Double)] {
        stepList.map { s in
            let drop = s.isLanding ? Stair.slab : riser + Stair.slab
            return (s.polygon, max(base, s.top - drop), s.top)
        }
    }

    /// An arrow lying on the steps, pointing up the stair
    func addArrow(to part: inout Model3D.Part) {
        let width = min(0.06, max(self.width * 0.06, 0.02))
        let list = stepList
        let line = path
        guard line.count >= 2 else { return }
        // The walking line cut at every step, each piece lying on its step
        for s in list {
            for (a, b) in zip(line, line.dropFirst()) {
                if let piece = Stair.clip(a, b, to: s.polygon) {
                    part.addBeam(piece.0, piece.1, thickness: width, z0: s.top, z1: s.top + 0.012)
                }
            }
        }
        let tip = line[line.count - 1]
        let u = (tip - line[line.count - 2]).normalized
        let side: Vec2 = u.perpendicular * (width * 2.2)
        let tail: Vec2 = tip - u * min(tread * 0.9, width * 4)
        let top = base + rise
        part.addPrism(Geo.ensureCCW([tip, tail + side, tail - side]), z0: top, z1: top + 0.014)
    }

    /// The part of a segment inside a convex outline
    static func clip(_ a: Vec2, _ b: Vec2, to polygon: [Vec2]) -> (Vec2, Vec2)? {
        let ring = Geo.ensureCCW(polygon)
        let d = b - a
        var t0 = 0.0
        var t1 = 1.0
        for i in ring.indices {
            let p = ring[i]
            let e = ring[(i + 1) % ring.count] - p
            let inward = e.perpendicular
            let start = (a - p).dot(inward)
            let slope = d.dot(inward)
            if abs(slope) < 1e-12 {
                if start < -1e-9 { return nil }
                continue
            }
            let t = -start / slope
            if slope > 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
        }
        guard t1 - t0 > 1e-6 else { return nil }
        return (a + d * t0, a + d * t1)
    }
}

// MARK: - Finding stairs

/// Finds staircases in the lines of a drawing: rows of equal, evenly spaced parallel lines (the edges of the steps)
enum StairFinder {
    typealias Segment = (Vec2, Vec2)

    /// One row of step edges: they run along `u` from `t0` to `t1`, the first at `s0` and then every `pitch` along `n`
    struct Flight {
        var u: Vec2
        var n: Vec2
        var t0: Double
        var t1: Double
        var s0: Double
        var s1: Double
        var pitch: Double
        /// Step edges, so there are `edges - 1` steps between them
        var edges: Int

        var width: Double { t1 - t0 }
        var steps: Int { max(1, edges - 1) }
        func point(_ t: Double, _ s: Double) -> Vec2 {
            let across: Vec2 = u * t
            let ahead: Vec2 = n * s
            return across + ahead
        }
        /// Middle of the edge at either end
        func end(_ s: Double) -> Vec2 { point((t0 + t1) / 2, s) }
        func contains(_ p: Vec2, margin: Double) -> Bool {
            let t = p.dot(u), s = p.dot(n)
            return t >= t0 - margin && t <= t1 + margin && s >= s0 - margin && s <= s1 + margin
        }
    }

    /// Stairs among lines in metres. `sure`: the lines are known to be a stair (its own layer, or chosen by the user),
    /// so fewer steps are enough.
    static func find(_ segments: [Segment], sure: Bool = false, words: [(text: String, at: Vec2)] = []) -> [Stair] {
        var rows = flights(segments, sure: sure)
        var out: [Stair] = []
        var used = Set<Int>()

        // Two rows side by side with the same steps: a stair of two flights with a landing
        for i in rows.indices where !used.contains(i) {
            for j in rows.indices where j > i && !used.contains(j) && !used.contains(i) {
                guard let s = uShape(rows[i], rows[j], segments) else { continue }
                out.append(s)
                used.insert(i)
                used.insert(j)
            }
        }
        // Two rows at right angles meeting at a square landing
        for i in rows.indices where !used.contains(i) {
            for j in rows.indices where j > i && !used.contains(j) && !used.contains(i) {
                guard let s = lShape(rows[i], rows[j]) else { continue }
                out.append(s)
                used.insert(i)
                used.insert(j)
            }
        }
        rows = rows.indices.filter { !used.contains($0) }.map { rows[$0] }
        for f in rows {
            out.append(Stair(id: "", start: f.end(f.s0), yaw: atan2(f.n.y, f.n.x), width: f.width, tread: f.pitch, steps: f.steps,
                             rise: Double(f.steps) * Stair.usualRiser, source: "detected"))
        }
        // "UP" is written where the stair starts; "DN" where it is entered from above
        for i in out.indices {
            let line = out[i].path
            guard let a = line.first, let b = line.last else { continue }
            for w in words {
                guard let goesUp = meaning(w.text) else { continue }
                let toBottom = (w.at - a).length, toTop = (w.at - b).length
                guard min(toBottom, toTop) < max(1.5, out[i].width * 1.2) else { continue }
                let nearBottom = toBottom <= toTop
                if goesUp != nearBottom { out[i] = out[i].flipped() }
                break
            }
        }
        for i in out.indices { out[i].id = "ST\(i + 1)" }
        return out
    }

    /// true for "up", false for "down", nil for any other text
    static func meaning(_ text: String) -> Bool? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard word.count <= 12 else { return nil }
        if ["UP", "UP.", "صعود", "طالع", "أعلى", "اعلى"].contains(word) { return true }
        if ["DN", "DN.", "DOWN", "نزول", "نازل", "أسفل", "اسفل"].contains(word) { return false }
        return nil
    }

    /// A stair over lines chosen by the user: what can be recognised in them, or their rectangle filled with usual steps
    static func make(from segments: [Segment]) -> [Stair] {
        let found = find(segments, sure: true)
        if !found.isEmpty { return found }
        let lines = segments.filter { ($0.1 - $0.0).length > 0.05 }
        guard let longest = lines.max(by: { ($0.1 - $0.0).length < ($1.1 - $1.0).length }) else { return [] }
        // Several lines the same way are step edges; a few lines are the outline, climbed along its longest side
        let way = (longest.1 - longest.0).normalized
        let parallel = lines.filter { abs(($0.1 - $0.0).normalized.dot(way)) > 0.995 }.count
        let u: Vec2 = parallel >= 3 ? way : way.perpendicular
        let n = u.perpendicular
        let pts = lines.flatMap { [$0.0, $0.1] }
        let ts = pts.map { $0.dot(u) }, ss = pts.map { $0.dot(n) }
        guard let t0 = ts.min(), let t1 = ts.max(), let s0 = ss.min(), let s1 = ss.max(), t1 - t0 > 0.2, s1 - s0 > 0.2 else { return [] }
        let count = max(2, Int(((s1 - s0) / Stair.usualTread).rounded()))
        let across: Vec2 = u * ((t0 + t1) / 2)
        let first: Vec2 = n * s0
        return [Stair(id: "ST1", start: across + first, yaw: atan2(n.y, n.x), width: t1 - t0, tread: (s1 - s0) / Double(count),
                      steps: count, rise: Double(count) * Stair.usualRiser)]
    }

    // MARK: Rows of step edges

    private struct Edge { var t0: Double; var t1: Double; var s: Double }

    static func flights(_ segments: [Segment], sure: Bool) -> [Flight] {
        let shortest = sure ? 0.4 : 0.6, longest = sure ? 8.0 : 4.0
        let fewest = sure ? 3 : 4
        var byAngle: [Int: [Int]] = [:]
        for (i, s) in segments.enumerated() {
            let d = s.1 - s.0
            let length = d.length
            guard length >= shortest, length <= longest else { continue }
            var degrees = atan2(d.y, d.x) * 180 / Double.pi
            if degrees < -0.5 { degrees += 180 }
            if degrees >= 179.5 { degrees -= 180 }
            byAngle[Int(degrees.rounded()), default: []].append(i)
        }
        var out: [Flight] = []
        for key in byAngle.keys.sorted() {
            guard let members = byAngle[key], members.count >= fewest else { continue }
            let first = segments[members[0]]
            let u = (first.1 - first.0).normalized
            let n = u.perpendicular
            // Edges with the same two ends (across) belong to one row
            var lanes: [[Edge]] = []
            var index: [Int: [Int]] = [:]
            for i in members {
                let a = segments[i].0, b = segments[i].1
                let ta = a.dot(u), tb = b.dot(u)
                let e = Edge(t0: min(ta, tb), t1: max(ta, tb), s: (a.dot(n) + b.dot(n)) / 2)
                let slot = Int((e.t0 / 0.2).rounded())
                var home: Int?
                for k in (slot - 1)...(slot + 1) {
                    for lane in index[k] ?? [] {
                        let f = lanes[lane][0]
                        if abs(f.t0 - e.t0) < 0.1 && abs(f.t1 - e.t1) < 0.1 { home = lane; break }
                    }
                    if home != nil { break }
                }
                if let home {
                    lanes[home].append(e)
                } else {
                    lanes.append([e])
                    index[slot, default: []].append(lanes.count - 1)
                }
            }
            for lane in lanes where lane.count >= fewest {
                for f in rows(lane, u, n, fewest: fewest) where sure || !isGrid(f, segments) { out.append(f) }
            }
        }
        return out
    }

    /// Runs of evenly spaced edges, 20–45 cm apart
    private static func rows(_ lane: [Edge], _ u: Vec2, _ n: Vec2, fewest: Int) -> [Flight] {
        var edges: [Edge] = []
        for e in lane.sorted(by: { $0.s < $1.s }) {
            if let last = edges.last, e.s - last.s < 0.03 { continue }
            edges.append(e)
        }
        var out: [Flight] = []
        var i = 0
        while i + 1 < edges.count {
            let pitch = edges[i + 1].s - edges[i].s
            guard pitch >= 0.2, pitch <= 0.45 else { i += 1; continue }
            var j = i + 1
            while j + 1 < edges.count {
                let next = edges[j + 1].s - edges[j].s
                if abs(next - pitch) > 0.035 { break }
                j += 1
            }
            let count = j - i + 1
            if count >= fewest && count <= 40 {
                let row = edges[i...j]
                let t0 = row.map(\.t0).reduce(0, +) / Double(count)
                let t1 = row.map(\.t1).reduce(0, +) / Double(count)
                out.append(Flight(u: u, n: n, t0: t0, t1: t1, s0: edges[i].s, s1: edges[j].s,
                                  pitch: (edges[j].s - edges[i].s) / Double(count - 1), edges: count))
            }
            i = max(j, i + 1)
        }
        return out
    }

    /// Floor tiles: several lines cross the whole row
    private static func isGrid(_ f: Flight, _ segments: [Segment]) -> Bool {
        var crossing = 0
        for s in segments {
            let d = s.1 - s.0
            let along = abs(d.dot(f.n))
            guard along > (f.s1 - f.s0) * 0.6, abs(d.dot(f.u)) < along * 0.05 else { continue }
            let t = s.0.dot(f.u)
            guard t > f.t0 + 0.1, t < f.t1 - 0.1 else { continue }
            let lo = min(s.0.dot(f.n), s.1.dot(f.n)), hi = max(s.0.dot(f.n), s.1.dot(f.n))
            if min(hi, f.s1) - max(lo, f.s0) > (f.s1 - f.s0) * 0.6 { crossing += 1 }
            if crossing >= 3 { return true }
        }
        return false
    }

    // MARK: Two flights

    private static func uShape(_ a: Flight, _ b: Flight, _ segments: [Segment]) -> Stair? {
        guard abs(a.u.dot(b.u)) > 0.999, abs(a.pitch - b.pitch) < 0.04, abs(a.width - b.width) < 0.15 else { return nil }
        // b in a's coordinates
        let b0 = b.point(b.t0, b.s0), b1 = b.point(b.t1, b.s1)
        let bt0 = min(b0.dot(a.u), b1.dot(a.u)), bt1 = max(b0.dot(a.u), b1.dot(a.u))
        let bs0 = min(b0.dot(a.n), b1.dot(a.n)), bs1 = max(b0.dot(a.n), b1.dot(a.n))
        let between = bt0 >= a.t1 - 0.05 ? bt0 - a.t1 : a.t0 - bt1
        guard between > -0.06, between < 0.6 else { return nil }
        let shared = min(a.s1, bs1) - max(a.s0, bs0)
        guard shared > 0.5 * min(a.s1 - a.s0, bs1 - bs0) else { return nil }
        // The landing is past the end that has a wall or edge about one width away
        let hi = max(a.s1, bs1), lo = min(a.s0, bs0)
        func edge(beyond s: Double, _ way: Double) -> Double? {
            var best: Double?
            for seg in segments {
                let d = seg.1 - seg.0
                guard abs(d.dot(a.u)) > a.width * 0.8, abs(d.dot(a.n)) < 0.05 else { continue }
                let t = (seg.0.dot(a.u) + seg.1.dot(a.u)) / 2
                guard t > min(a.t0, bt0), t < max(a.t1, bt1) else { continue }
                let gap = (seg.0.dot(a.n) - s) * way
                if gap > a.width * 0.6, gap < a.width * 1.8 { best = min(best ?? gap, gap) }
            }
            return best
        }
        let up = edge(beyond: hi, 1), down = edge(beyond: lo, -1)
        let landingAtTop = up != nil || down == nil
        let first = a
        let n: Vec2 = landingAtTop ? a.n : a.n * -1
        let s0 = landingAtTop ? a.s0 : a.s1
        let aligned = landingAtTop ? hi - a.s1 : a.s0 - lo
        // The start: the first flight's far end from the landing
        let start = first.end(s0)
        let toB: Vec2 = a.u * (((bt0 + bt1) - (a.t0 + a.t1)) / 2)
        let right = Vec2(n.y, -n.x)
        var s = Stair(id: "", start: start, yaw: atan2(n.y, n.x), width: (a.width + b.width) / 2, tread: (a.pitch + b.pitch) / 2,
                      steps: a.steps + b.steps + 1, rise: Double(a.steps + b.steps + 1) * Stair.usualRiser, shape: .uShape,
                      turnsRight: toB.dot(right) > 0, firstSteps: a.steps, gap: max(0, between), source: "detected")
        if let l = landingAtTop ? up : down { s.landing = l + aligned }
        return s
    }

    private static func lShape(_ a: Flight, _ b: Flight) -> Stair? {
        guard abs(a.u.dot(b.u)) < 0.02, abs(a.pitch - b.pitch) < 0.05 else { return nil }
        // Where the two middle lines cross is the middle of the landing
        let ca = a.end(a.s0), cb = b.end(b.s0)
        let corner: Vec2 = ca + a.n * ((cb - ca).dot(a.n))
        func nearest(_ f: Flight) -> (end: Double, distance: Double) {
            let s = corner.dot(f.n)
            let d0 = f.s0 - s, d1 = s - f.s1
            return d0 > d1 ? (f.s0, d0) : (f.s1, d1)
        }
        let ea = nearest(a), eb = nearest(b)
        guard abs(ea.distance - b.width / 2) < 0.35, abs(eb.distance - a.width / 2) < 0.35 else { return nil }
        let startS = ea.end == a.s0 ? a.s1 : a.s0
        let start = a.end(startS)
        let way = (corner - start).normalized
        let after = (b.end(eb.end == b.s0 ? b.s1 : b.s0) - corner).normalized
        let turn = way.x * after.y - way.y * after.x
        return Stair(id: "", start: start, yaw: atan2(way.y, way.x), width: a.width, tread: (a.pitch + b.pitch) / 2,
                     steps: a.steps + b.steps + 1, rise: Double(a.steps + b.steps + 1) * Stair.usualRiser, shape: .lShape,
                     turnsRight: turn < 0, firstSteps: a.steps, landing: b.width, source: "detected")
    }
}
