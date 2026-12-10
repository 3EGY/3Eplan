import Foundation

/// A staircase: where it starts (the middle of the lowest edge), which way it climbs, and its steps.
/// In a project the lengths are metres; in a drawing the plan lengths are drawing units (`rise` and `base` stay metres).
struct Stair: Codable, Identifiable, Hashable {
    enum Shape: String, Codable, CaseIterable, Identifiable {
        case straight, lShape, uShape, threeFlights
        var id: String { rawValue }
        var title: String {
            switch self {
            case .straight: return tr("Straight", "مستقيم")
            case .lShape: return tr("L: two flights", "حرف L (قلبتان)")
            case .uShape: return tr("U: two flights", "حرف U (قلبتان)")
            case .threeFlights: return tr("U: three flights", "حرف U (ثلاث قلبات)")
            }
        }
    }

    /// What carries the steps
    enum Underside: String, Codable, CaseIterable, Identifiable {
        case slab, solid, treads
        var id: String { rawValue }
        var title: String {
            switch self {
            case .slab: return tr("Sloping slab", "بلاطة مائلة")
            case .solid: return tr("Solid to the floor", "مصمت حتى الأرض")
            case .treads: return tr("Treads only", "نوائم معلّقة")
            }
        }
    }

    /// The sides that have a rail, as seen while climbing
    enum Rail: String, Codable, CaseIterable, Identifiable {
        case off, right, left, both
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return tr("None", "بدون")
            case .right: return tr("Right", "يمين")
            case .left: return tr("Left", "يسار")
            case .both: return tr("Both sides", "الجانبان")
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
    /// Number of steps; a landing counts as one
    var steps: Int
    /// Height climbed, metres
    var rise: Double
    /// Level of the bottom above the floor, metres: 0 for a stair going up, −rise for one going down to the floor below
    var base: Double = 0
    var shape: Shape = .straight
    /// Turning stairs: which way they turn while climbing
    var turnsRight: Bool = true
    /// Turning stairs: steps of the first flight (nil = shared out evenly)
    var firstSteps: Int?
    /// Three flights: steps of the middle one (nil = a quarter of them)
    var middleSteps: Int?
    /// U stairs: space between the flight going up and the one coming back
    var gap: Double?
    /// Turning stairs: depth of the landing (nil = the width)
    var landing: Double?
    /// L and three-flight stairs: steps that wind around each corner in place of its landing (nil = a landing)
    var winders: Int?
    /// Changing the number of steps keeps its length on the plan (nil = yes for a stair found in a drawing or a scan)
    var keepLength: Bool?
    /// detected = found automatically, manual = added by the user
    var source: String = "manual"

    // How it is built, for the 3D model: metres always
    var under: Underside?
    /// Thickness of the slab under the steps (nil = 15 cm)
    var waist: Double?
    /// How far each step stands out over the one below (nil = not at all)
    var nosing: Double?
    var rail: Rail?
    /// Height of the rail above the steps (nil = 90 cm)
    var railHeight: Double?
    /// r, g, b (0…1); nil = the usual colour
    var color: [Double]?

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
        case id, start, yaw, width, tread, steps, rise, base, shape, turnsRight, firstSteps, middleSteps, gap, landing, winders
        case keepLength, source, under, waist, nosing, rail, railHeight, color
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
        middleSteps = try? c.decode(Int.self, forKey: .middleSteps)
        winders = try? c.decode(Int.self, forKey: .winders)
        keepLength = try? c.decode(Bool.self, forKey: .keepLength)
        under = try? c.decode(Underside.self, forKey: .under)
        waist = try? c.decode(Double.self, forKey: .waist)
        nosing = try? c.decode(Double.self, forKey: .nosing)
        rail = try? c.decode(Rail.self, forKey: .rail)
        railHeight = try? c.decode(Double.self, forKey: .railHeight)
        color = try? c.decode([Double].self, forKey: .color)
    }

    static let usualTread = 0.28
    static let usualRiser = 0.16
    /// Step heights that are comfortable to climb, metres
    static let usualRisers = 0.12...0.17

    /// Turns between its flights
    var turns: Int {
        switch shape {
        case .straight: return 0
        case .lShape, .uShape: return 1
        case .threeFlights: return 2
        }
    }
    /// Steps a turn takes: a landing is one
    var turnSteps: Int {
        guard shape == .lShape || shape == .threeFlights, let w = winders, w >= 2 else { return 1 }
        return min(w, 4)
    }
    /// The fewest steps its shape can have
    var fewestSteps: Int { shape == .straight ? 2 : turns + 1 + turns * turnSteps }
    var count: Int { min(max(steps, fewestSteps), 200) }
    var riser: Double { rise / Double(count) }
    /// The way up
    var direction: Vec2 { Vec2(cos(yaw), sin(yaw)) }
    /// To the right hand of someone climbing
    var right: Vec2 { Vec2(sin(yaw), -cos(yaw)) }
    var landingDepth: Double { max(landing ?? width, 0.01) }
    /// It leads down from this floor rather than up
    var leadsDown: Bool { base < -0.01 }
    /// Changing the number of steps keeps its length on the plan
    var keepsLength: Bool { keepLength ?? (source == "detected") }

    /// Steps of each flight from the bottom up; landings and winding steps are not counted
    var flightSteps: [Int] {
        let free = count - turns * turnSteps
        switch shape {
        case .straight:
            return [count]
        case .lShape, .uShape:
            let first = min(max(firstSteps ?? free / 2, 1), free - 1)
            return [first, free - first]
        case .threeFlights:
            let middle = min(max(middleSteps ?? free / 4, 1), free - 2)
            let rest = free - middle
            let first = min(max(firstSteps ?? (rest + 1) / 2, 1), rest - 1)
            return [first, middle, rest - first]
        }
    }

    /// Steps in the first and last flights (a straight stair has one flight)
    var flights: (first: Int, second: Int) {
        let all = flightSteps
        return (all[0], all.count > 1 ? all[all.count - 1] : 0)
    }

    /// Depth of the middle flight's steps: they fill the space between the other two
    private var middleTread: Double {
        guard shape == .threeFlights, let space = gap else { return tread }
        let n = Double(flightSteps[1])
        return space > tread * n * 0.5 ? space / n : tread
    }

    /// U stairs: space between the flight going up and the one coming back
    var flightGap: Double {
        shape == .threeFlights ? middleTread * Double(flightSteps[1]) : max(gap ?? 0, 0)
    }

    /// One step: its outline on the plan and the level of its top above the floor
    struct Step: Equatable {
        var polygon: [Vec2]
        var top: Double
        var isLanding: Bool
        var isWinder = false
        /// The first winding step: the whole corner it starts
        var corner: [Vec2]?
    }

    /// One flight: its steps climb along `way` from the middle of their first edge, starting at `level`
    struct Run: Equatable {
        var start: Vec2
        var way: Vec2
        var width: Double
        var tread: Double
        var steps: Int
        var level: Double

        /// To the right hand of someone climbing
        var right: Vec2 { Vec2(way.y, -way.x) }
        var length: Double { tread * Double(steps) }
        var end: Vec2 { start + way * length }
        /// The part between two distances from the start, counter-clockwise from its near left corner
        func outline(_ from: Double, _ to: Double) -> [Vec2] {
            let side: Vec2 = right * (width / 2)
            let near: Vec2 = start + way * from
            let far: Vec2 = start + way * to
            return [near - side, near + side, far + side, far - side]
        }
    }

    struct Layout {
        var runs: [Run] = []
        var steps: [Step] = []
        /// The line walked from the bottom to the top
        var path: [Vec2] = []
    }

    /// The whole stair walked from the bottom up
    var layout: Layout {
        var out = Layout()
        let flights = flightSteps
        let side: Double = turnsRight ? 1 : -1
        let high = riser
        func level(_ n: Int) -> Double { base + high * Double(n) }
        var p = start
        var way = direction
        var across = width
        var n = 0
        out.path.append(p)
        for (i, k) in flights.enumerated() {
            let deep = i == 1 ? middleTread : tread
            let run = Run(start: p, way: way, width: across, tread: deep, steps: k, level: level(n))
            out.runs.append(run)
            for j in 0..<k {
                let ring = run.outline(Double(j) * deep, Double(j + 1) * deep)
                out.steps.append(Step(polygon: ring, top: level(n + j + 1), isLanding: false))
            }
            n += k
            p = run.end
            guard i + 1 < flights.count else { break }
            let right = run.right
            if shape == .uShape {
                // A landing in front of both flights; the second comes back beside the first
                let reach = side * (across + flightGap)
                let ahead: Vec2 = way * landingDepth
                let near: Vec2 = p - right * (side * across / 2)
                let far: Vec2 = p + right * (reach + side * across / 2)
                out.steps.append(Step(polygon: Geo.ensureCCW([near, far, far + ahead, near + ahead]), top: level(n + 1), isLanding: true))
                n += 1
                let half: Vec2 = p + way * (landingDepth / 2)
                out.path.append(half)
                out.path.append(half + right * reach)
                p = p + right * reach
                way = way * -1
            } else {
                // A quarter turn; the next flight is as wide as this corner is deep
                let next = i == 0 ? landingDepth : width
                let pieces = quarter(at: p, way: way, across: across, depth: next, side: side)
                let whole = quarter(at: p, way: way, across: across, depth: next, side: side, pieces: 1)[0]
                for (j, ring) in pieces.enumerated() {
                    out.steps.append(Step(polygon: ring, top: level(n + j + 1), isLanding: pieces.count == 1, isWinder: pieces.count > 1,
                                          corner: pieces.count > 1 && j == 0 ? whole : nil))
                }
                n += pieces.count
                let middle: Vec2 = p + way * (next / 2)
                out.path.append(middle)
                p = middle + right * (side * across / 2)
                way = right * side
                across = next
            }
        }
        out.path.append(p)
        return out
    }

    /// The corner of a quarter turn, whole or cut into winding steps around its inner corner
    private func quarter(at p: Vec2, way: Vec2, across w: Double, depth: Double, side: Double, pieces: Int? = nil) -> [[Vec2]] {
        let right = Vec2(way.y, -way.x)
        // u from the inner corner towards the outer side, v ahead
        func at(_ u: Double, _ v: Double) -> Vec2 {
            let sideways: Vec2 = right * (side * (w / 2 - u))
            let ahead: Vec2 = way * v
            return p + sideways + ahead
        }
        let parts = pieces ?? turnSteps
        guard parts >= 2 else { return [Geo.ensureCCW([at(0, 0), at(w, 0), at(w, depth), at(0, depth)])] }
        func edge(_ angle: Double) -> Vec2 {
            let c = cos(angle), n = sin(angle)
            let toSide = c > 1e-9 ? w / c : Double.infinity
            let toFront = n > 1e-9 ? depth / n : Double.infinity
            let reach = min(toSide, toFront)
            return Vec2(c * reach, n * reach)
        }
        let outer = atan2(depth, w)
        let part = Double.pi / 2 / Double(parts)
        var out: [[Vec2]] = []
        for j in 0..<parts {
            let from = Double(j) * part
            let to = from + part
            var ring: [Vec2] = [Vec2(0, 0), edge(from)]
            if outer > from + 1e-6 && outer < to - 1e-6 { ring.append(Vec2(w, depth)) }
            ring.append(edge(to))
            out.append(Geo.ensureCCW(ring.map { at($0.x, $0.y) }))
        }
        return out
    }

    /// Every step from the bottom up
    var stepList: [Step] { layout.steps }

    /// The line walked from the bottom to the top
    var path: [Vec2] { layout.path }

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
            let f = flightSteps
            s.firstSteps = f[f.count - 1]
            if f.count == 3 { s.middleSteps = f[1] }
            s.turnsRight.toggle()
        }
        // The last flight of an L is as wide as its landing is deep
        if shape == .lShape {
            s.width = landingDepth
            s.landing = width
        }
        return s
    }

    /// Another shape, its steps shared out again
    func reshaped(_ shape: Shape) -> Stair {
        var s = self
        s.shape = shape
        s.firstSteps = nil
        s.middleSteps = nil
        s.gap = nil
        s.landing = nil
        s.steps = s.count
        return s
    }

    /// Another height to climb, with the same steps. A stair going down hangs below the floor by the whole of it.
    func withRise(_ value: Double) -> Stair {
        var s = self
        s.rise = min(max(value, 0.05), 50)
        if leadsDown { s.base = -s.rise }
        return s
    }

    /// Steps of another height, as many as before
    func withRiser(_ value: Double) -> Stair { withRise(min(max(value, 0.02), 1) * Double(count)) }

    /// Another number of steps for the same height
    func withSteps(_ value: Int) -> Stair {
        var s = self
        s.steps = value
        s.steps = s.count
        s.firstSteps = nil
        s.middleSteps = nil
        guard keepsLength else { return s }
        // The flights keep their length: each step grows or shrinks
        let before = flightSteps, after = s.flightSteps
        func longest(_ f: [Int]) -> Double { Double(f.count == 3 ? max(f[0], f[2]) : (f.max() ?? 1)) }
        s.tread = tread * min(max(longest(before) / longest(after), 0.25), 4)
        return s
    }

    /// Landings, or winding steps, at its corners: the flights stay as they are and so does the height it climbs
    func withWinders(_ value: Int?) -> Stair {
        var s = self
        let flights = flightSteps
        s.winders = (value ?? 0) >= 2 ? value : nil
        s.steps = flights.reduce(0, +) + turns * s.turnSteps
        if turns > 0 { s.firstSteps = flights[0] }
        if flights.count == 3 { s.middleSteps = flights[1] }
        return s
    }

    /// As many steps as bring each close to this height
    func fitted(riser value: Double) -> Stair {
        guard value > 0.02 else { return self }
        return withSteps(Int((rise / value).rounded()))
    }

    /// What is worth saying about its steps (metres): whether they are comfortable, and what to change
    var comfort: (good: Bool, text: String) {
        func cm(_ v: Double) -> String {
            let mm = Int((v * 1000).rounded())
            return mm % 10 == 0 ? "\(mm / 10)" : "\(mm / 10).\(mm % 10)"
        }
        let r = riser
        let sizes = tr("Riser \(cm(r)) cm, tread \(cm(tread)) cm", "القائم \(cm(r)) سم، والنائم \(cm(tread)) سم")
        if r > Stair.usualRisers.upperBound + 0.0005 {
            return (false, sizes + tr(": steeper than usual (12–17 cm). Add steps or lower the total height.",
                                      ": أعلى من المعتاد (12–17 سم). زِد عدد الدرجات أو قلِّل الارتفاع الكلي."))
        }
        if r < Stair.usualRisers.lowerBound - 0.0005 {
            return (false, sizes + tr(": lower than usual (12–17 cm). Use fewer steps or raise the total height.",
                                      ": أقل من المعتاد (12–17 سم). قلِّل عدد الدرجات أو زِد الارتفاع الكلي."))
        }
        if tread < 0.245 {
            return (false, sizes + tr(": the tread is shallow (25–32 cm is usual).", ": النائم ضيق (المعتاد 25–32 سم)."))
        }
        return (true, sizes + tr(": comfortable.", ": مقاس مريح."))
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
        s.steps = s.count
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
        let d = Vec2(cos(way), sin(way))
        let from: Vec2 = center - d * (length / 2)
        let high: Double? = size.z > 0.3 ? size.z : nil
        // Wide enough for two flights side by side: it goes up and comes back
        if width >= 1.8 {
            let flight = (width - 0.1) / 2
            let run = max(length - flight, 0.6)
            let k = max(2, Int((run / usualTread).rounded()))
            let left: Vec2 = Vec2(-d.y, d.x) * ((flight + 0.1) / 2)
            return Stair(id: id, start: from + left, yaw: way, width: flight, tread: run / Double(k), steps: 2 * k + 1,
                         rise: high ?? Double(2 * k + 1) * usualRiser, shape: .uShape, firstSteps: k, gap: 0.1, source: "detected")
        }
        let n = max(2, Int((length / usualTread).rounded()))
        return Stair(id: id, start: from, yaw: way, width: width, tread: length / Double(n), steps: n,
                     rise: high ?? Double(n) * usualRiser, source: "detected")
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

    /// Thickness of the slab under the steps in 3D
    var slab: Double { min(max(waist ?? 0.15, 0.02), 1) }

    /// Upright blocks standing for the steps in the simple models: a corner of winding steps is one block
    var blocks: [(polygon: [Vec2], z0: Double, z1: Double)] {
        var out: [(polygon: [Vec2], z0: Double, z1: Double)] = []
        let high = riser
        for s in stepList where !s.isWinder || s.corner != nil {
            let drop = s.isLanding ? slab : high + slab
            let floor = under == .solid ? base : max(base, s.top - drop)
            out.append((polygon: s.corner ?? s.polygon, z0: floor, z1: s.top))
        }
        return out
    }
}
