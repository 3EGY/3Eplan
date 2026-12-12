import Foundation

/// Editing a drawing the way AutoCAD does: pick and window/crossing selection, move, rotate, copy and paste,
/// erasing with a brush (only the parts it passes over), new lines, rectangles, circles and texts, and cleaning up
/// lines traced from a picture. Entities are referred to by their index in `entities`.
enum DrawingEdit {
    typealias Entity = CADDrawing.Entity
    typealias Box = (min: Vec2, max: Vec2)

    // MARK: - Geometry

    static func distance(_ p: Vec2, toSegment a: Vec2, _ b: Vec2) -> Double {
        let d: Vec2 = b - a
        let lengthSquared: Double = d.dot(d)
        guard lengthSquared > 1e-18 else { return (p - a).length }
        var t: Double = (p - a).dot(d) / lengthSquared
        t = min(max(t, 0), 1)
        let closest: Vec2 = a + d * t
        return (p - closest).length
    }

    /// How far the point is from the entity's line work (texts: from where they are written)
    static func distance(_ p: Vec2, to e: Entity) -> Double {
        switch e.kind {
        case .text:
            guard let at = e.vertices.first else { return .infinity }
            return (p - at).length
        case .circle:
            guard let c = e.center else { return .infinity }
            return abs((p - c).length - e.radius)
        case .line, .polyline, .arc:
            var best = Double.infinity
            for s in e.segments() { best = min(best, distance(p, toSegment: s.0, s.1)) }
            if best == .infinity, let only = e.vertices.first { best = (p - only).length }
            return best
        }
    }

    /// Lower left and upper right corners of an entity
    static func box(of e: Entity) -> Box? {
        var points: [Vec2] = (e.kind == .arc || e.kind == .circle) ? e.arcPoints() : e.vertices
        if e.kind == .text, let at = points.first {
            let height: Double = max(e.textHeight, 1e-9)
            let width: Double = height * 0.6 * Double(max(e.text?.count ?? 1, 1))
            points.append(at + Vec2(width, height))
        }
        guard var lo = points.first else { return nil }
        var hi = lo
        for q in points {
            lo = Vec2(min(lo.x, q.x), min(lo.y, q.y))
            hi = Vec2(max(hi.x, q.x), max(hi.y, q.y))
        }
        return (min: lo, max: hi)
    }

    static func overlaps(_ a: Box, _ b: Box) -> Bool {
        a.min.x <= b.max.x && b.min.x <= a.max.x && a.min.y <= b.max.y && b.min.y <= a.max.y
    }

    static func inside(_ p: Vec2, _ b: Box) -> Bool {
        p.x >= b.min.x && p.x <= b.max.x && p.y >= b.min.y && p.y <= b.max.y
    }

    /// Whether the segment passes through the box (Liang–Barsky clipping)
    static func segmentCrosses(_ a: Vec2, _ b: Vec2, _ box: Box) -> Bool {
        var t0: Double = 0
        var t1: Double = 1
        let dx: Double = b.x - a.x
        let dy: Double = b.y - a.y
        let p: [Double] = [-dx, dx, -dy, dy]
        let q: [Double] = [a.x - box.min.x, box.max.x - a.x, a.y - box.min.y, box.max.y - a.y]
        for i in 0..<4 {
            if p[i] == 0 {
                if q[i] < 0 { return false }
                continue
            }
            let r: Double = q[i] / p[i]
            if p[i] < 0 {
                if r > t1 { return false }
                if r > t0 { t0 = r }
            } else {
                if r < t0 { return false }
                if r < t1 { t1 = r }
            }
        }
        return t0 <= t1
    }

    static func normalizedBox(_ a: Vec2, _ b: Vec2) -> Box {
        (min: Vec2(min(a.x, b.x), min(a.y, b.y)), max: Vec2(max(a.x, b.x), max(a.y, b.y)))
    }

    // MARK: - Selecting

    /// The visible entity nearest to `p`, within `radius`
    static func pick(_ p: Vec2, radius: Double, in d: CADDrawing) -> Int? {
        let visible = d.visibleLayerIds
        let around: Box = (min: p - Vec2(radius, radius), max: p + Vec2(radius, radius))
        var best: Int?
        var bestDistance = radius
        for (i, e) in d.entities.enumerated() where visible.contains(e.layer) {
            guard let b = box(of: e), overlaps(b, around) else { continue }
            let gap = distance(p, to: e)
            if gap <= bestDistance {
                bestDistance = gap
                best = i
            }
        }
        return best
    }

    /// Window (only what lies wholly inside) or crossing (anything the box touches), as in AutoCAD:
    /// dragging to the right makes a window, dragging to the left a crossing
    static func select(from a: Vec2, to b: Vec2, crossing: Bool, in d: CADDrawing) -> Set<Int> {
        let area = normalizedBox(a, b)
        let visible = d.visibleLayerIds
        var out = Set<Int>()
        for (i, e) in d.entities.enumerated() where visible.contains(e.layer) {
            guard let eb = box(of: e), overlaps(eb, area) else { continue }
            if inside(eb.min, area), inside(eb.max, area) {
                out.insert(i)
                continue
            }
            guard crossing else { continue }
            if e.kind == .text {
                out.insert(i)
                continue
            }
            let pieces = e.segments()
            if pieces.contains(where: { segmentCrosses($0.0, $0.1, area) }) { out.insert(i) }
        }
        return out
    }

    /// Middle of the box around the chosen entities
    static func center(of chosen: Set<Int>, in d: CADDrawing) -> Vec2? {
        var all: Box?
        for i in chosen where d.entities.indices.contains(i) {
            guard let b = box(of: d.entities[i]) else { continue }
            if let a = all {
                let lo = Vec2(min(a.min.x, b.min.x), min(a.min.y, b.min.y))
                let hi = Vec2(max(a.max.x, b.max.x), max(a.max.y, b.max.y))
                all = (min: lo, max: hi)
            } else {
                all = b
            }
        }
        guard let all else { return nil }
        return (all.min + all.max) * 0.5
    }

    // MARK: - Moving, turning, copying

    private static func flat(_ points: [Vec2]) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(points.count * 2)
        for p in points {
            out.append(p.x)
            out.append(p.y)
        }
        return out
    }

    static func moved(_ e: Entity, by delta: Vec2) -> Entity {
        var out = e
        if !e.points.isEmpty { out.points = flat(e.vertices.map { $0 + delta }) }
        if var arc = e.arc, arc.count >= 2 {
            arc[0] += delta.x
            arc[1] += delta.y
            out.arc = arc
        }
        return out
    }

    /// Turned about `pivot` by `degrees`, counter-clockwise
    static func rotated(_ e: Entity, about pivot: Vec2, degrees: Double) -> Entity {
        let radians: Double = degrees * Double.pi / 180
        let c: Double = cos(radians)
        let s: Double = sin(radians)
        func turn(_ p: Vec2) -> Vec2 {
            let d: Vec2 = p - pivot
            let x: Double = d.x * c - d.y * s
            let y: Double = d.x * s + d.y * c
            return Vec2(pivot.x + x, pivot.y + y)
        }
        var out = e
        if !e.points.isEmpty { out.points = flat(e.vertices.map(turn)) }
        if var arc = e.arc, arc.count >= 5 {
            let centre = turn(Vec2(arc[0], arc[1]))
            arc[0] = centre.x
            arc[1] = centre.y
            if e.kind == .arc {
                arc[3] = wrapped(arc[3] + degrees)
                arc[4] = wrapped(arc[4] + degrees)
            }
            out.arc = arc
        }
        if e.kind == .text {
            out.size = [e.textHeight, wrapped(e.textRotation + degrees)]
        }
        return out
    }

    /// An angle in 0…360°
    static func wrapped(_ degrees: Double) -> Double {
        var a = degrees.truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        return a
    }

    static func move(_ chosen: Set<Int>, by delta: Vec2, in d: inout CADDrawing) {
        for i in chosen where d.entities.indices.contains(i) { d.entities[i] = moved(d.entities[i], by: delta) }
    }

    static func rotate(_ chosen: Set<Int>, about pivot: Vec2, degrees: Double, in d: inout CADDrawing) {
        for i in chosen where d.entities.indices.contains(i) {
            d.entities[i] = rotated(d.entities[i], about: pivot, degrees: degrees)
        }
    }

    static func delete(_ chosen: Set<Int>, in d: inout CADDrawing) {
        guard !chosen.isEmpty else { return }
        d.entities = d.entities.enumerated().filter { !chosen.contains($0.offset) }.map(\.element)
    }

    /// The chosen entities, in drawing order
    static func copy(_ chosen: Set<Int>, in d: CADDrawing) -> [Entity] {
        chosen.sorted().filter { d.entities.indices.contains($0) }.map { d.entities[$0] }
    }

    /// Adds the entities with the middle of their box at `at` (their own place when nil); returns their indices.
    /// Layers they use that the drawing lacks are added.
    @discardableResult
    static func paste(_ items: [Entity], at: Vec2?, in d: inout CADDrawing) -> Set<Int> {
        guard !items.isEmpty else { return [] }
        var delta = Vec2(0, 0)
        if let at {
            let probe = CADDrawing(name: "", source: d.source, layers: [], entities: items)
            if let b = probe.bounds { delta = at - (b.min + b.max) * 0.5 }
        }
        let first = d.entities.count
        for e in items {
            if d.layer(e.layer) == nil { d.layers.append(CADDrawing.Layer(id: e.layer, aci: 7, visible: true)) }
            d.entities.append(moved(e, by: delta))
        }
        return Set(first..<d.entities.count)
    }

    static func setLayer(_ chosen: Set<Int>, to layer: String, in d: inout CADDrawing) {
        if d.layer(layer) == nil { d.layers.append(CADDrawing.Layer(id: layer, aci: 7, visible: true)) }
        for i in chosen where d.entities.indices.contains(i) { d.entities[i].layer = layer }
    }

    /// A new layer with a name not used yet and a colour of its own; returns its name
    @discardableResult
    static func addLayer(_ name: String, in d: inout CADDrawing) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Layer" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        var id = base
        var n = 2
        while d.layer(id) != nil {
            id = base + " \(n)"
            n += 1
        }
        let used = Set(d.layers.map(\.aci))
        let palette: [Int] = [1, 3, 5, 6, 4, 2, 30, 140, 210, 8]
        let aci = palette.first { !used.contains($0) } ?? 7
        d.layers.append(CADDrawing.Layer(id: id, aci: aci, visible: true))
        return id
    }

    // MARK: - Drawing

    /// Level or upright from `from`, whichever is nearer
    static func ortho(_ p: Vec2, from: Vec2) -> Vec2 {
        let d: Vec2 = p - from
        return abs(d.x) >= abs(d.y) ? Vec2(p.x, from.y) : Vec2(from.x, p.y)
    }

    /// The point `length` away at `degrees` (0 = right, 90 = up)
    static func point(from: Vec2, length: Double, degrees: Double) -> Vec2 {
        let radians: Double = degrees * Double.pi / 180
        return Vec2(from.x + length * cos(radians), from.y + length * sin(radians))
    }

    /// Direction from a to b in degrees, 0…360
    static func angle(from a: Vec2, to b: Vec2) -> Double {
        let d: Vec2 = b - a
        return wrapped(atan2(d.y, d.x) * 180 / Double.pi)
    }

    /// Where drawing snaps to: ends and corners, middles of straight pieces, arc ends and centres
    static func snapPoints(_ d: CADDrawing, excluding: Set<Int> = []) -> [Vec2] {
        let visible = d.visibleLayerIds
        var out: [Vec2] = []
        for (i, e) in d.entities.enumerated() where visible.contains(e.layer) && !excluding.contains(i) {
            switch e.kind {
            case .line, .polyline:
                let v = e.vertices
                out += v
                for s in e.segments() { out.append((s.0 + s.1) * 0.5) }
            case .arc:
                let pts = e.arcPoints()
                if let f = pts.first, let l = pts.last { out += [f, l] }
                if let c = e.center { out.append(c) }
            case .circle:
                if let c = e.center {
                    out.append(c)
                    let r = e.radius
                    out += [c + Vec2(r, 0), c + Vec2(0, r), c - Vec2(r, 0), c - Vec2(0, r)]
                }
            case .text:
                if let at = e.vertices.first { out.append(at) }
            }
        }
        return out
    }

    static func rectangle(_ a: Vec2, _ b: Vec2, layer: String) -> Entity {
        .polyline([a, Vec2(b.x, a.y), b, Vec2(a.x, b.y)], closed: true, layer: layer)
    }

    // MARK: - Erasing

    /// Points along the stroke no more than `spacing` apart
    static func resample(_ stroke: [Vec2], spacing: Double) -> [Vec2] {
        guard let first = stroke.first else { return [] }
        guard spacing > 0 else { return stroke }
        var out: [Vec2] = [first]
        for i in stroke.indices.dropFirst() {
            let a = stroke[i - 1]
            let b = stroke[i]
            let length = (b - a).length
            let steps = Int((length / spacing).rounded(.up))
            if steps < 1 { continue }
            for k in 1...steps { out.append(a + (b - a) * (Double(k) / Double(steps))) }
        }
        return out
    }

    /// Parts of the segment a→b (as 0…1 along it) within `radius` of any of the points, sorted and joined
    static func covered(_ a: Vec2, _ b: Vec2, by points: [Vec2], radius: Double) -> [(Double, Double)] {
        let d: Vec2 = b - a
        let aa: Double = d.dot(d)
        guard aa > 1e-18 else { return [] }
        let lo = Vec2(min(a.x, b.x) - radius, min(a.y, b.y) - radius)
        let hi = Vec2(max(a.x, b.x) + radius, max(a.y, b.y) + radius)
        var list: [(Double, Double)] = []
        let rr: Double = radius * radius
        for c in points {
            guard c.x >= lo.x, c.x <= hi.x, c.y >= lo.y, c.y <= hi.y else { continue }
            let f: Vec2 = a - c
            let bb: Double = 2 * d.dot(f)
            let cc: Double = f.dot(f) - rr
            let disc: Double = bb * bb - 4 * aa * cc
            guard disc > 0 else { continue }
            let root: Double = disc.squareRoot()
            let t0: Double = max(0, (-bb - root) / (2 * aa))
            let t1: Double = min(1, (-bb + root) / (2 * aa))
            if t1 > t0 { list.append((t0, t1)) }
        }
        guard !list.isEmpty else { return [] }
        list.sort { $0.0 < $1.0 }
        var merged: [(Double, Double)] = [list[0]]
        for piece in list.dropFirst() {
            if piece.0 <= merged[merged.count - 1].1 {
                merged[merged.count - 1].1 = max(merged[merged.count - 1].1, piece.1)
            } else {
                merged.append(piece)
            }
        }
        return merged
    }

    /// Takes away the parts of visible entities the brush passed over (`whole`: any entity it touches);
    /// returns whether anything changed
    @discardableResult
    static func erase(along stroke: [Vec2], radius: Double, whole: Bool = false, in d: inout CADDrawing) -> Bool {
        guard !stroke.isEmpty, radius > 0 else { return false }
        let brush = resample(stroke, spacing: radius / 3)
        var lo = brush[0]
        var hi = brush[0]
        for p in brush {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        let area: Box = (min: lo - Vec2(radius, radius), max: hi + Vec2(radius, radius))
        let visible = d.visibleLayerIds
        var out: [Entity] = []
        out.reserveCapacity(d.entities.count)
        var changed = false
        for e in d.entities {
            guard visible.contains(e.layer), let b = box(of: e), overlaps(b, area) else {
                out.append(e)
                continue
            }
            if whole {
                let touched = brush.contains { distance($0, to: e) <= radius }
                if touched { changed = true } else { out.append(e) }
                continue
            }
            switch e.kind {
            case .text:
                guard let at = e.vertices.first, brush.contains(where: { ($0 - at).length <= radius }) else {
                    out.append(e)
                    continue
                }
                changed = true
            case .line, .polyline:
                if let pieces = cut(e, brush: brush, radius: radius) {
                    changed = true
                    out += pieces
                } else {
                    out.append(e)
                }
            case .arc, .circle:
                if let pieces = cutArc(e, brush: brush, radius: radius) {
                    changed = true
                    out += pieces
                } else {
                    out.append(e)
                }
            }
        }
        if changed { d.entities = out }
        return changed
    }

    /// What is left of a line or polyline after the brush; nil when the brush missed it
    static func cut(_ e: Entity, brush: [Vec2], radius: Double) -> [Entity]? {
        var v = e.vertices
        guard v.count >= 2 else { return nil }
        let closed = e.closed == true && v.count > 2
        if closed { v.append(v[0]) }
        var runs: [[Vec2]] = []
        var current: [Vec2] = []
        var touched = false
        var startsAtFirst = false
        for i in 0..<(v.count - 1) {
            let a = v[i]
            let b = v[i + 1]
            let gone = covered(a, b, by: brush, radius: radius)
            if !gone.isEmpty { touched = true }
            // The parts kept: what lies between the covered parts
            var kept: [(Double, Double)] = []
            var t: Double = 0
            for g in gone {
                if g.0 > t { kept.append((t, g.0)) }
                t = max(t, g.1)
            }
            if t < 1 { kept.append((t, 1)) }
            if kept.isEmpty {
                if current.count >= 2 { runs.append(current) }
                current = []
                continue
            }
            for piece in kept {
                let p0: Vec2 = a + (b - a) * piece.0
                let p1: Vec2 = a + (b - a) * piece.1
                if piece.0 == 0, !current.isEmpty {
                    current.append(p1)
                } else {
                    if current.count >= 2 { runs.append(current) }
                    current = [p0, p1]
                    if i == 0, piece.0 == 0 { startsAtFirst = true }
                }
                if piece.1 < 1 {
                    runs.append(current)
                    current = []
                }
            }
        }
        guard touched else { return nil }
        let endsAtLast = !current.isEmpty
        if current.count >= 2 { runs.append(current) }
        // A closed outline cut open: its last piece runs on into its first
        if closed, startsAtFirst, endsAtLast, runs.count >= 2, let last = runs.popLast() {
            runs[0] = last + runs[0].dropFirst()
        }
        let shortest: Double = radius * 0.2
        var out: [Entity] = []
        for run in runs where run.count >= 2 && CADDrawing.length(run) > shortest {
            if run.count == 2 {
                out.append(.line(run[0], run[1], layer: e.layer))
            } else {
                out.append(.polyline(run, closed: false, layer: e.layer))
            }
        }
        return out
    }

    /// What is left of an arc or circle after the brush, as arcs; nil when the brush missed it
    static func cutArc(_ e: Entity, brush: [Vec2], radius: Double) -> [Entity]? {
        guard let a = e.arc, a.count >= 5, let centre = e.center else { return nil }
        let full = e.kind == .circle
        let start: Double = full ? 0 : a[3]
        var sweep: Double = full ? 360 : a[4] - a[3]
        while sweep <= 0 { sweep += 360 }
        let steps = max(12, Int((sweep / 2).rounded(.up)))
        var angles: [Double] = []
        var hit: [Bool] = []
        for k in 0...steps {
            let angle: Double = start + sweep * Double(k) / Double(steps)
            let p = point(from: centre, length: e.radius, degrees: angle)
            angles.append(angle)
            hit.append(brush.contains { ($0 - p).length <= radius })
        }
        guard hit.contains(true) else { return nil }
        var runs: [(Double, Double)] = []
        var runStart: Int?
        for k in 0...steps {
            if !hit[k] {
                if runStart == nil { runStart = k }
            } else if let s = runStart {
                if k - 1 > s { runs.append((angles[s], angles[k - 1])) }
                runStart = nil
            }
        }
        if let s = runStart, steps > s { runs.append((angles[s], angles[steps])) }
        // A circle cut once: the piece after the cut runs on into the piece before it
        if full, !hit[0], !hit[steps], runs.count >= 2, let last = runs.popLast() {
            runs[0] = (last.0, runs[0].1 + 360)
        }
        return runs.map { run -> Entity in
            Entity.arc(centre, radius: e.radius, start: wrapped(run.0), end: wrapped(run.1), layer: e.layer)
        }
    }

    // MARK: - Cleaning up traced lines

    /// Nearly level or upright lines made exactly so, pieces of one line joined, and ends that stop short of a line
    /// carried on to meet it. Works on the chosen lines (every visible line when none are chosen); returns the
    /// indices of the lines it made and how many lines there were before.
    @discardableResult
    static func cleanUp(_ chosen: Set<Int>, tolerance: Double, degrees: Double = 3, in d: inout CADDrawing) -> (made: Set<Int>, before: Int) {
        let visible = d.visibleLayerIds
        var byLayer: [String: [LineExtractor.Segment]] = [:]
        var layerOrder: [String] = []
        var taken = Set<Int>()
        for (i, e) in d.entities.enumerated() where e.kind == .line && visible.contains(e.layer) {
            guard chosen.isEmpty || chosen.contains(i) else { continue }
            let v = e.vertices
            guard v.count == 2 else { continue }
            if byLayer[e.layer] == nil { layerOrder.append(e.layer) }
            byLayer[e.layer, default: []].append((v[0], v[1]))
            taken.insert(i)
        }
        guard !taken.isEmpty else { return ([], 0) }
        var kept: [Entity] = d.entities.enumerated().filter { !taken.contains($0.offset) }.map(\.element)
        let first = kept.count
        for layer in layerOrder {
            let straight: [LineExtractor.Segment] = (byLayer[layer] ?? []).map { LineExtractor.straighten($0, degrees: degrees) }
            let joined = LineExtractor.merge(straight, degrees: degrees, distance: tolerance, gap: tolerance)
            let met = LineExtractor.extendToCorners(joined, reach: tolerance * 2)
            for s in met where (s.1 - s.0).length > tolerance {
                kept.append(.line(s.0, s.1, layer: layer))
            }
        }
        d.entities = kept
        return (Set(first..<kept.count), taken.count)
    }

    /// Two lines made to meet at a clean corner (AutoCAD's FILLET with radius 0): each keeps its far end
    @discardableResult
    static func corner(_ i: Int, _ j: Int, in d: inout CADDrawing) -> Bool {
        guard i != j, d.entities.indices.contains(i), d.entities.indices.contains(j) else { return false }
        let a = d.entities[i].vertices
        let b = d.entities[j].vertices
        guard d.entities[i].kind == .line, d.entities[j].kind == .line, a.count == 2, b.count == 2,
              let x = LineExtractor.intersection(a[0], a[1] - a[0], b[0], b[1] - b[0]) else { return false }
        func meet(_ v: [Vec2]) -> [Vec2] {
            (v[0] - x).length < (v[1] - x).length ? [x, v[1]] : [v[0], x]
        }
        let na = meet(a)
        let nb = meet(b)
        d.entities[i].points = [na[0].x, na[0].y, na[1].x, na[1].y]
        d.entities[j].points = [nb[0].x, nb[0].y, nb[1].x, nb[1].y]
        return true
    }
}

extension CADDrawing {
    /// The AutoCAD colour index nearest to a colour on paper (greys become 7, 8 or 9)
    static func aci(nearest c: DrawingColor) -> Int {
        let high: Double = max(c.r, c.g, c.b)
        let low: Double = min(c.r, c.g, c.b)
        if high - low < 0.15 {
            let level: Double = (c.r + c.g + c.b) / 3
            if level < 0.35 { return 7 }
            return level < 0.6 ? 8 : 9
        }
        var best = 7
        var bestDistance = Double.infinity
        for aci in 1...6 {
            let p = CADDrawing.color(aci: aci)
            let dr: Double = p.r - c.r
            let dg: Double = p.g - c.g
            let db: Double = p.b - c.b
            let gap: Double = dr * dr + dg * dg + db * db
            if gap < bestDistance {
                bestDistance = gap
                best = aci
            }
        }
        return best
    }
}
