import Foundation

/// Finds staircases in the lines of a drawing: rows of equal, evenly spaced parallel lines (the edges of the steps).
/// Rows that meet around a landing are one stair: an L, a U of two flights, or a U of three.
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
        var length: Double { s1 - s0 }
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

    /// Stairs among lines in metres. `sure`: the lines are known to be a stair (its own layer, or chosen by the user), so
    /// fewer steps are enough. `anyScale`: the metres may be wrong, so when nothing fits, the evenness of the lines says
    /// how deep a step is.
    static func find(_ segments: [Segment], sure: Bool = false, anyScale: Bool = false,
                     words: [(text: String, at: Vec2)] = []) -> [Stair] {
        var out = assemble(segments, sure: sure)
        if !out.isEmpty {
            orient(&out, segments, words)
        } else if anyScale, let k = scaleOfSteps(segments) {
            let resized = segments.map { ($0.0 * k, $0.1 * k) }
            out = assemble(resized, sure: sure)
            orient(&out, resized, words.map { (text: $0.text, at: $0.at * k) })
            out = out.map { $0.scaled(1 / k) }
        }
        for i in out.indices { out[i].id = "ST\(i + 1)" }
        return out
    }

    private static func assemble(_ segments: [Segment], sure: Bool) -> [Stair] {
        let rows = divided(flights(segments, sure: sure), segments)
        // Rows of three edges count only beside a longer one
        let enough = sure ? 3 : 4
        func strong(_ i: Int) -> Bool { rows[i].edges >= enough }
        var out: [Stair] = []
        var used = Set<Int>()
        func take(_ s: Stair, _ parts: [Int]) {
            out.append(s)
            used.formUnion(parts)
        }

        // Two rows side by side with a third across their ends: three flights around a well
        if rows.count <= 150 {
            for m in rows.indices where !used.contains(m) {
                pairs: for a in rows.indices where a != m && !used.contains(a) {
                    guard abs(rows[a].u.dot(rows[m].u)) < 0.02 else { continue }
                    for b in rows.indices where b > a && b != m && !used.contains(b) {
                        guard strong(a) || strong(b) || strong(m) else { continue }
                        guard let s = threeFlights(rows[a], rows[m], rows[b]) else { continue }
                        take(s, [a, m, b])
                        break pairs
                    }
                }
            }
        }
        // Two rows side by side with the same steps: two flights with a landing
        for a in rows.indices {
            for b in rows.indices where b > a && !used.contains(a) && !used.contains(b) {
                guard strong(a) || strong(b) else { continue }
                if let s = uShape(rows[a], rows[b], segments) { take(s, [a, b]) }
            }
        }
        // Two rows at right angles meeting at a corner
        for a in rows.indices {
            for b in rows.indices where b > a && !used.contains(a) && !used.contains(b) {
                guard strong(a) || strong(b) else { continue }
                if let s = lShape(rows[a], rows[b], segments) { take(s, [a, b]) }
            }
        }
        for i in rows.indices where !used.contains(i) && strong(i) {
            let f = rows[i]
            out.append(Stair(id: "", start: f.end(f.s0), yaw: atan2(f.n.y, f.n.x), width: f.width, tread: f.pitch, steps: f.steps,
                             rise: Double(f.steps) * Stair.usualRiser, source: "detected"))
        }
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
        let found = find(segments, sure: true, anyScale: true)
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
        let wide = t1 - t0, long = s1 - s0
        let first: Vec2 = n * s0
        // Too wide for one flight: up one side and back along the other
        if wide >= 1.8 && long >= 2 {
            let flight = (wide - 0.1) / 2
            let reach = max(long - flight, 0.6)
            let k = max(2, Int((reach / Stair.usualTread).rounded()))
            let across: Vec2 = u * (t0 + flight / 2)
            let right = Vec2(n.y, -n.x)
            return [Stair(id: "ST1", start: across + first, yaw: atan2(n.y, n.x), width: flight, tread: reach / Double(k),
                          steps: 2 * k + 1, rise: Double(2 * k + 1) * Stair.usualRiser, shape: .uShape, turnsRight: u.dot(right) > 0,
                          firstSteps: k, gap: 0.1)]
        }
        let count = max(2, Int((long / Stair.usualTread).rounded()))
        let across: Vec2 = u * ((t0 + t1) / 2)
        return [Stair(id: "ST1", start: across + first, yaw: atan2(n.y, n.x), width: wide, tread: long / Double(count),
                      steps: count, rise: Double(count) * Stair.usualRiser)]
    }

    // MARK: - Which way is up

    /// "UP" is written where the stair starts, "DN" where it is entered from above; without words, the arrow points up
    private static func orient(_ stairs: inout [Stair], _ segments: [Segment], _ words: [(text: String, at: Vec2)]) {
        guard !stairs.isEmpty else { return }
        let heads = arrows(segments)
        for i in stairs.indices {
            let line = stairs[i].path
            guard let a = line.first, let b = line.last else { continue }
            var settled = false
            for w in words {
                guard let goesUp = meaning(w.text) else { continue }
                let toBottom = (w.at - a).length, toTop = (w.at - b).length
                guard min(toBottom, toTop) < max(1.5, stairs[i].width * 1.2) else { continue }
                let nearBottom = toBottom <= toTop
                if goesUp != nearBottom { stairs[i] = stairs[i].flipped() }
                settled = true
                break
            }
            if settled { continue }
            for h in heads where stairs[i].contains(h.tip, tolerance: 0.35) {
                guard let way = wayUp(line, near: h.tip) else { continue }
                let same = way.dot(h.way)
                if abs(same) < 0.7 { continue }
                if same < 0 { stairs[i] = stairs[i].flipped() }
                break
            }
        }
    }

    /// The way a line is walked at the part of it nearest to a point
    private static func wayUp(_ line: [Vec2], near p: Vec2) -> Vec2? {
        var best = Double.infinity
        var way: Vec2?
        for (a, b) in zip(line, line.dropFirst()) {
            let d = Geo.distance(p, segment: a, b)
            if d < best && (b - a).length > 0.2 {
                best = d
                way = (b - a).normalized
            }
        }
        return way
    }

    private struct Cell: Hashable { var x: Int; var y: Int }

    /// Arrow heads: two short strokes meeting at a point, with a longer line ending there or between their other ends
    private static func arrows(_ segments: [Segment]) -> [(tip: Vec2, way: Vec2)] {
        let size = 0.05
        func cell(_ p: Vec2) -> Cell { Cell(x: Int((p.x / size).rounded()), y: Int((p.y / size).rounded())) }
        /// Short strokes by the cell of the end they start from; shafts by the cell of the end they reach
        var strokes: [Cell: [(tip: Vec2, tail: Vec2)]] = [:]
        var shafts: [Cell: [(end: Vec2, way: Vec2)]] = [:]
        for (a, b) in segments {
            let length = (b - a).length
            if length >= 0.04 && length <= 0.5 {
                strokes[cell(a), default: []].append((tip: a, tail: b))
                strokes[cell(b), default: []].append((tip: b, tail: a))
            }
            if length >= 0.25 {
                let u = (b - a).normalized
                shafts[cell(b), default: []].append((end: b, way: u))
                shafts[cell(a), default: []].append((end: a, way: u * -1))
            }
        }
        func shaft(at p: Vec2, way: Vec2) -> Bool {
            let c = cell(p)
            for x in (c.x - 2)...(c.x + 2) {
                for y in (c.y - 2)...(c.y + 2) {
                    for s in shafts[Cell(x: x, y: y)] ?? [] where (s.end - p).length < 0.1 && s.way.dot(way) > 0.97 { return true }
                }
            }
            return false
        }
        var out: [(tip: Vec2, way: Vec2)] = []
        for list in strokes.values where list.count >= 2 && list.count <= 8 {
            for i in list.indices {
                for j in list.indices where j > i {
                    let p = list[i].tip
                    guard (list[j].tip - p).length < 0.03 else { continue }
                    let d0 = list[i].tail - p, d1 = list[j].tail - p
                    guard abs(d0.length - d1.length) < 0.3 * max(d0.length, d1.length) else { continue }
                    let together = d0.normalized.dot(d1.normalized)
                    // Between about 14° and 110° apart
                    guard together < 0.972, together > -0.35 else { continue }
                    let between: Vec2 = (d0 + d1) * 0.5
                    let way = (between * -1).normalized
                    if shaft(at: p, way: way) || shaft(at: p + between, way: way) { out.append((tip: p, way: way)) }
                }
            }
        }
        return out
    }

    // MARK: - Rows of step edges

    private struct Edge { var t0: Double; var t1: Double; var s: Double }

    static func flights(_ segments: [Segment], sure: Bool) -> [Flight] {
        let shortest = sure ? 0.4 : 0.6, longest = sure ? 8.0 : 5.0
        let fewest = 3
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
            var all: [Edge] = []
            for i in members {
                let a = segments[i].0, b = segments[i].1
                let ta = a.dot(u), tb = b.dot(u)
                let e = Edge(t0: min(ta, tb), t1: max(ta, tb), s: (a.dot(n) + b.dot(n)) / 2)
                all.append(e)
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
                for f in rows(lane, u, n, fewest: fewest) where sure || !isGrid(f, segments) { out.append(extended(f, all)) }
            }
        }
        return out
    }

    /// Runs of evenly spaced edges, 20–45 cm apart
    private static func rows(_ lane: [Edge], _ u: Vec2, _ n: Vec2, fewest: Int) -> [Flight] {
        var edges: [Edge] = []
        for e in lane.sorted(by: { $0.s < $1.s }) {
            // The edge of a step and its nosing are drawn side by side
            if let last = edges.last, e.s - last.s < 0.07 { continue }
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

    /// Steps cut short where the drawing breaks the stair belong to its row too
    private static func extended(_ f: Flight, _ edges: [Edge]) -> Flight {
        guard f.edges >= 4 else { return f }
        let inside = edges.filter { $0.t0 > f.t0 - 0.12 && $0.t1 < f.t1 + 0.12 && $0.t1 - $0.t0 > f.width * 0.35 }
        var out = f
        while out.edges < 40, inside.contains(where: { abs($0.s - (out.s1 + f.pitch)) < 0.04 }) {
            out.s1 += f.pitch
            out.edges += 1
        }
        while out.edges < 40, inside.contains(where: { abs($0.s - (out.s0 - f.pitch)) < 0.04 }) {
            out.s0 -= f.pitch
            out.edges += 1
        }
        return out
    }

    /// Lines along a row that cross most of its steps: where they stand across it
    private static func crossings(_ f: Flight, _ segments: [Segment]) -> [Double] {
        var out: [Double] = []
        for s in segments {
            let d = s.1 - s.0
            let along = abs(d.dot(f.n))
            guard along > f.length * 0.5, abs(d.dot(f.u)) < along * 0.05 else { continue }
            let t = (s.0.dot(f.u) + s.1.dot(f.u)) / 2
            guard t > f.t0 + 0.1, t < f.t1 - 0.1 else { continue }
            let lo = min(s.0.dot(f.n), s.1.dot(f.n)), hi = max(s.0.dot(f.n), s.1.dot(f.n))
            if min(hi, f.s1) - max(lo, f.s0) > f.length * 0.5 { out.append(t) }
        }
        return out.sorted()
    }

    /// Floor tiles: lines cross the whole row again and again. A stair has at most a rail and the arrows across it.
    private static func isGrid(_ f: Flight, _ segments: [Segment]) -> Bool {
        var distinct = 0
        var last = -Double.infinity
        for t in crossings(f, segments) where t - last > 0.15 {
            distinct += 1
            last = t
        }
        let tiles = f.width / max(f.pitch, 0.05) - 1
        return Double(distinct) >= max(3, tiles * 0.6)
    }

    /// Rows as wide as two flights, with a rail along their middle, are two flights drawn together
    private static func divided(_ rows: [Flight], _ segments: [Segment]) -> [Flight] {
        var out: [Flight] = []
        for f in rows {
            let middle = crossings(f, segments).filter { $0 > f.t0 + f.width * 0.35 && $0 < f.t1 - f.width * 0.35 }
            guard f.width > 1.6, f.edges >= 4, let lo = middle.first, let hi = middle.last, hi - lo < 0.6,
                  hi - lo > 0.02 || f.width > 2.4 else {
                out.append(f)
                continue
            }
            var left = f
            var right = f
            left.t1 = lo
            right.t0 = hi
            out.append(left)
            out.append(right)
        }
        return out
    }

    /// What the lines must be multiplied by for their steps to be of a usual depth: the rows of lines are found by how
    /// even they are, whatever their size
    static func scaleOfSteps(_ segments: [Segment]) -> Double? {
        var byAngle: [Int: [Segment]] = [:]
        for s in segments where (s.1 - s.0).length > 1e-6 {
            let d = s.1 - s.0
            var degrees = atan2(d.y, d.x) * 180 / Double.pi
            if degrees < -0.5 { degrees += 180 }
            if degrees >= 179.5 { degrees -= 180 }
            byAngle[Int(degrees.rounded()), default: []].append(s)
        }
        var best: (count: Int, pitch: Double)?
        for members in byAngle.values where members.count >= 5 && members.count <= 4000 {
            let u = (members[0].1 - members[0].0).normalized
            let n = u.perpendicular
            var lanes: [[Edge]] = []
            for (a, b) in members.sorted(by: { ($0.1 - $0.0).length > ($1.1 - $1.0).length }) {
                let ta = a.dot(u), tb = b.dot(u)
                let e = Edge(t0: min(ta, tb), t1: max(ta, tb), s: (a.dot(n) + b.dot(n)) / 2)
                let near = (e.t1 - e.t0) * 0.06
                if let i = lanes.firstIndex(where: { abs($0[0].t0 - e.t0) < near && abs($0[0].t1 - e.t1) < near }) {
                    lanes[i].append(e)
                } else if lanes.count < 400 {
                    lanes.append([e])
                }
            }
            for lane in lanes where lane.count >= 5 {
                let width = lane[0].t1 - lane[0].t0
                let at = lane.map(\.s).sorted()
                var gaps: [Double] = []
                for (p, q) in zip(at, at.dropFirst()) where q - p > width * 0.03 { gaps.append(q - p) }
                guard gaps.count >= 4 else { continue }
                let usual = gaps.sorted()[gaps.count / 2]
                let even = gaps.filter { abs($0 - usual) < usual * 0.12 }
                guard even.count >= 4, width > usual * 2, width < usual * 14 else { continue }
                let pitch = even.reduce(0, +) / Double(even.count)
                if even.count > best?.count ?? 0 { best = (count: even.count, pitch: pitch) }
            }
        }
        guard let best, best.pitch > 1e-9 else { return nil }
        return Stair.usualTread / best.pitch
    }

    // MARK: - Flights that belong together

    /// Where a row lies along and across another
    private static func box(_ f: Flight, in a: Flight) -> (t0: Double, t1: Double, s0: Double, s1: Double) {
        let c: [Vec2] = [f.point(f.t0, f.s0), f.point(f.t1, f.s0), f.point(f.t0, f.s1), f.point(f.t1, f.s1)]
        let ts = c.map { $0.dot(a.u) }
        let ss = c.map { $0.dot(a.n) }
        return (t0: ts.min() ?? 0, t1: ts.max() ?? 0, s0: ss.min() ?? 0, s1: ss.max() ?? 0)
    }

    /// `a` and `b` side by side with room between them, and `m` across that room past the same end of both
    private static func threeFlights(_ a: Flight, _ m: Flight, _ b: Flight) -> Stair? {
        guard abs(a.u.dot(b.u)) > 0.999, abs(a.u.dot(m.u)) < 0.02 else { return nil }
        guard abs(a.pitch - b.pitch) < 0.05, abs(a.pitch - m.pitch) < 0.06, abs(a.width - b.width) < 0.25 else { return nil }
        let other = box(b, in: a)
        let middle = box(m, in: a)
        let after = other.t0 >= a.t1 - 0.05
        // The room between the two flights, filled by the middle one
        let from = after ? a.t1 : other.t1
        let to = after ? other.t0 : a.t0
        let room = to - from
        guard room > 0.25, abs(middle.t0 - from) < 0.4, abs(middle.t1 - to) < 0.4 else { return nil }
        let atTop = abs(middle.s0 - a.s1) < 0.5 && abs(middle.s0 - other.s1) < 0.5
        let atBottom = abs(middle.s1 - a.s0) < 0.5 && abs(middle.s1 - other.s0) < 0.5
        guard atTop || atBottom else { return nil }
        let n: Vec2 = atTop ? a.n : a.n * -1
        // The first flight ends where the middle one's corner begins
        let reach = atTop ? middle.s0 - a.s0 : a.s1 - middle.s1
        let tread = reach > a.pitch ? reach / Double(a.steps) : a.pitch
        let right = Vec2(n.y, -n.x)
        let sideways: Vec2 = after ? a.u : a.u * -1
        let between = max(1, Int((room / m.pitch).rounded()))
        let steps = a.steps + between + b.steps + 2
        var s = Stair(id: "", start: a.end(atTop ? a.s0 : a.s1), yaw: atan2(n.y, n.x), width: (a.width + b.width) / 2, tread: tread,
                      steps: steps, rise: Double(steps) * Stair.usualRiser, shape: .threeFlights, turnsRight: sideways.dot(right) > 0,
                      firstSteps: a.steps, gap: room, landing: m.width, source: "detected")
        s.middleSteps = between
        return s
    }

    private static func uShape(_ a: Flight, _ b: Flight, _ segments: [Segment]) -> Stair? {
        guard abs(a.u.dot(b.u)) > 0.999, abs(a.pitch - b.pitch) < 0.04, abs(a.width - b.width) < 0.25 else { return nil }
        let other = box(b, in: a)
        let after = other.t0 >= a.t1 - 0.06
        let between = after ? other.t0 - a.t1 : a.t0 - other.t1
        guard between > -0.06, between < 0.8 else { return nil }
        let shared = min(a.s1, other.s1) - max(a.s0, other.s0)
        guard shared > 0.5 * min(a.length, other.s1 - other.s0) else { return nil }
        // The landing is past the end that has a wall or edge about one width away
        let hi = max(a.s1, other.s1), lo = min(a.s0, other.s0)
        func edge(beyond s: Double, _ way: Double) -> Double? {
            var best: Double?
            for seg in segments {
                let d = seg.1 - seg.0
                guard abs(d.dot(a.u)) > a.width * 0.8, abs(d.dot(a.n)) < 0.05 else { continue }
                let t = (seg.0.dot(a.u) + seg.1.dot(a.u)) / 2
                guard t > min(a.t0, other.t0), t < max(a.t1, other.t1) else { continue }
                let gap = (seg.0.dot(a.n) - s) * way
                if gap > a.width * 0.6, gap < a.width * 1.8 { best = min(best ?? gap, gap) }
            }
            return best
        }
        let up = edge(beyond: hi, 1), down = edge(beyond: lo, -1)
        let landingAtTop: Bool
        if let up, let down {
            landingAtTop = abs(up - a.width) <= abs(down - a.width) + 0.05
        } else {
            landingAtTop = up != nil || down == nil
        }
        let n: Vec2 = landingAtTop ? a.n : a.n * -1
        let s0 = landingAtTop ? a.s0 : a.s1
        let aligned = landingAtTop ? hi - a.s1 : a.s0 - lo
        // The start: the first flight's far end from the landing
        let toB: Vec2 = a.u * (((other.t0 + other.t1) - (a.t0 + a.t1)) / 2)
        let right = Vec2(n.y, -n.x)
        var s = Stair(id: "", start: a.end(s0), yaw: atan2(n.y, n.x), width: (a.width + b.width) / 2, tread: (a.pitch + b.pitch) / 2,
                      steps: a.steps + b.steps + 1, rise: Double(a.steps + b.steps + 1) * Stair.usualRiser, shape: .uShape,
                      turnsRight: toB.dot(right) > 0, firstSteps: a.steps, gap: max(0, between), source: "detected")
        if let l = landingAtTop ? up : down { s.landing = l + aligned }
        return s
    }

    private static func lShape(_ a: Flight, _ b: Flight, _ segments: [Segment]) -> Stair? {
        guard abs(a.u.dot(b.u)) < 0.02, abs(a.pitch - b.pitch) < 0.06 else { return nil }
        // Where the two middle lines cross is the middle of the landing
        let ca = a.end(a.s0), cb = b.end(b.s0)
        let corner: Vec2 = ca + a.n * ((cb - ca).dot(a.n))
        func nearest(_ f: Flight) -> (end: Double, distance: Double) {
            let s = corner.dot(f.n)
            let d0 = f.s0 - s, d1 = s - f.s1
            return d0 > d1 ? (f.s0, d0) : (f.s1, d1)
        }
        let ea = nearest(a), eb = nearest(b)
        guard abs(ea.distance - b.width / 2) < 0.4, abs(eb.distance - a.width / 2) < 0.4 else { return nil }
        let startS = ea.end == a.s0 ? a.s1 : a.s0
        let start = a.end(startS)
        let way = (corner - start).normalized
        let after = (b.end(eb.end == b.s0 ? b.s1 : b.s0) - corner).normalized
        let turn = way.x * after.y - way.y * after.x
        let turnsRight = turn < 0
        // Winding steps: slanting lines from the inner corner
        let inner: Vec2 = corner + after * (a.width / 2) - way * (b.width / 2)
        var slanting = 0
        for (p, q) in segments {
            let d = (q - p).normalized
            guard abs(d.dot(way)) > 0.2, abs(d.dot(way)) < 0.98, (q - p).length > min(a.width, b.width) * 0.6 else { continue }
            if min((p - inner).length, (q - inner).length) < 0.15 { slanting += 1 }
        }
        let winding = slanting == 1 || slanting == 2 ? slanting + 1 : 1
        let steps = a.steps + b.steps + winding
        var s = Stair(id: "", start: start, yaw: atan2(way.y, way.x), width: a.width, tread: (a.pitch + b.pitch) / 2,
                      steps: steps, rise: Double(steps) * Stair.usualRiser, shape: .lShape,
                      turnsRight: turnsRight, firstSteps: a.steps, landing: b.width, source: "detected")
        if winding > 1 { s.winders = winding }
        return s
    }
}
