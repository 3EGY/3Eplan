import Foundation

/// A staircase in 3D: its steps on their slab, its rails, and the arrow that points up. Metres, Z up.
extension Stair {
    private var railTop: Double { min(max(railHeight ?? 0.9, 0.3), 1.5) }
    private var nose: Double { min(max(nosing ?? 0, 0), 0.1) }
    /// Thickness of a step that stands on its own
    private static let plank = 0.05

    /// Every step with what carries it
    func addBody(to part: inout Model3D.Part) {
        let whole = layout
        let high = riser
        let kind = under ?? .slab
        for run in whole.runs {
            // The underside of the slab runs along the inner corners of the steps
            let slope = high / max(run.tread, 0.01)
            let hang = slab * (1 + slope * slope).squareRoot()
            func underside(_ v: Double) -> Double { max(base, run.level + slope * v - hang) }
            for j in 0..<run.steps {
                let v0 = Double(j) * run.tread
                let v1 = v0 + run.tread
                let top = run.level + high * Double(j + 1)
                let ring = run.outline(v0, v1)
                switch kind {
                case .treads:
                    part.addPrism(run.outline(v0 - nose, v1), z0: top - Stair.plank, z1: top)
                case .solid:
                    part.addPrism(ring, z0: base, z1: top)
                case .slab:
                    let near = underside(v0)
                    let far = underside(v1)
                    let low: [Vec3] = [ring[0].at(near), ring[1].at(near), ring[2].at(far), ring[3].at(far)]
                    let up: [Vec3] = ring.map { $0.at(top) }
                    part.addBox(corners: low + up)
                }
                if nose > 0, kind != .treads {
                    part.addPrism(run.outline(v0 - nose, v0 + 0.02), z0: top - 0.03, z1: top)
                }
            }
        }
        for s in whole.steps where s.isLanding || s.isWinder {
            let floor: Double
            switch kind {
            case .treads: floor = s.top - Stair.plank * (s.isLanding ? 2 : 1)
            case .solid: floor = base
            case .slab: floor = max(base, s.top - (s.isLanding ? max(slab, 0.08) : high + slab))
            }
            part.addPrism(s.polygon, z0: floor, z1: s.top)
        }
    }

    /// A darker line along the edge of every step, so that they can be told apart from any side
    func addEdges(to part: inout Model3D.Part) {
        let whole = layout
        let high = riser
        let deep = 0.025
        for (i, run) in whole.runs.enumerated() {
            // The last one is the edge of the landing or of the first winding step
            let more = i + 1 < whole.runs.count ? 1 : 0
            for j in 0..<(run.steps + more) {
                let v = run.tread * Double(j) - (j < run.steps ? nose : 0)
                let top = run.level + high * Double(j + 1)
                part.addPrism(run.outline(v, v + deep), z0: top, z1: top + 0.004)
            }
        }
        for (a, b) in zip(whole.steps, whole.steps.dropFirst()) where a.isWinder && b.isWinder {
            let shared = b.polygon.filter { p in a.polygon.contains { ($0 - p).length < 1e-6 } }
            guard shared.count >= 2 else { continue }
            part.addBeam(shared[0], shared[1], thickness: deep, z0: b.top, z1: b.top + 0.004)
        }
    }

    // MARK: - Rails

    /// A rail's way up one side: points at the level of the steps' edges. `hand` is 1 for the right side, −1 for the left.
    private func railWay(_ hand: Double, _ whole: Layout) -> [Vec3] {
        let inset = 0.05
        let high = riser
        let side: Double = turnsRight ? 1 : -1
        var out: [Vec3] = []
        for (i, run) in whole.runs.enumerated() {
            let off: Vec2 = run.right * (hand * (run.width / 2 - inset))
            let from: Vec2 = run.start + off
            let to: Vec2 = run.end + off
            let last = i + 1 == whole.runs.count
            let top = run.level + high * Double(run.steps)
            out.append(from.at(run.level + high))
            if last {
                out.append((to - run.way * run.tread).at(top))
                out.append(to.at(top))
                break
            }
            // Over the edge of the landing, then around it to the next flight
            let landing = top + high
            out.append(to.at(landing))
            let next = whole.runs[i + 1]
            let arrive: Vec2 = next.start + next.right * (hand * (next.width / 2 - inset))
            if hand != side {
                if shape == .uShape {
                    let ahead: Vec2 = run.way * (landingDepth - inset)
                    out.append((to + ahead).at(landing))
                    out.append((arrive + ahead).at(landing))
                } else {
                    // Halfway up the winding steps at their outer corner
                    let ahead: Vec2 = run.way * (arrive - to).dot(run.way)
                    out.append((to + ahead).at((landing + next.level) / 2))
                }
            }
            out.append(arrive.at(next.level))
        }
        return out
    }

    func addRails(to part: inout Model3D.Part) {
        guard let rail, rail != .off else { return }
        let whole = layout
        let up = Vec3(0, 0, railTop)
        if rail == .right || rail == .both { addRail(1, whole, up, to: &part) }
        if rail == .left || rail == .both { addRail(-1, whole, up, to: &part) }
    }

    private func addRail(_ hand: Double, _ whole: Layout, _ up: Vec3, to part: inout Model3D.Part) {
        let way = railWay(hand, whole)
        guard way.count >= 2 else { return }
        for i in 1..<way.count where (way[i] - way[i - 1]).length > 0.005 {
            part.addTube(way[i - 1] + up, way[i] + up, width: 0.05)
        }
        // Bars: one a step, and every 25 cm around the landings
        let high = riser
        for (i, run) in whole.runs.enumerated() {
            let off: Vec2 = run.right * (hand * (run.width / 2 - 0.05))
            let last = i + 1 == whole.runs.count
            for j in 0..<run.steps {
                let along: Vec2 = run.way * (run.tread * (Double(j) + 0.5))
                let foot: Vec2 = run.start + along + off
                let top = run.level + high * Double(j + 1)
                let over: Double = last && j + 1 == run.steps ? 0 : high / 2
                let end = top + railTop + over
                part.addTube(foot.at(top), foot.at(end), width: 0.02)
            }
        }
        for i in 1..<way.count {
            let a = way[i - 1]
            let b = way[i]
            let length = (b.xy - a.xy).length
            // The flights have theirs already
            guard length > 0.3, onTurn(a, b, whole) else { continue }
            let n = max(1, Int((length / 0.25).rounded()))
            for k in 0...n {
                let foot = a + (b - a) * (Double(k) / Double(n))
                part.addTube(foot, foot + up, width: 0.02)
            }
        }
        for post in [way[0], way[way.count - 1]] {
            part.addTube(post - Vec3(0, 0, high), post + up, width: 0.06)
        }
    }

    /// Whether a piece of the rail goes around a landing rather than up a flight
    private func onTurn(_ a: Vec3, _ b: Vec3, _ whole: Layout) -> Bool {
        let mid = (a.xy + b.xy) * 0.5
        return !whole.runs.contains { run in
            let d = mid - run.start
            let v = d.dot(run.way)
            let u = d.dot(run.right)
            return v > 0.02 && v < run.length - 0.02 && abs(u) < run.width / 2 + 0.02
        }
    }

    // MARK: - The arrow

    /// An arrow lying on the steps, pointing up the stair
    func addArrow(to part: inout Model3D.Part) {
        let whole = layout
        let line = whole.path
        let width = min(0.06, max(self.width * 0.06, 0.02))
        guard line.count >= 2 else { return }
        // The walking line cut at every step, each piece lying on its step
        for s in whole.steps {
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

extension Vec2 {
    /// The point above this one at height z
    fileprivate func at(_ z: Double) -> Vec3 { Vec3(x, y, z) }
}

extension Model3D {
    /// A staircase (metres): its steps, its rails, and an arrow on them pointing up
    mutating func addStair(_ s: Stair, info extra: [(String, String)] = []) {
        var look = Layer3D.Role.stairs.color
        var name = "Stairs"
        if let c = s.color, c.count >= 3 {
            look = DrawingColor(c[0], c[1], c[2])
            name += " " + c.prefix(3).map { String(Int(($0 * 255).rounded())) }.joined(separator: "-")
        }
        let stone = material(name, look)
        let arrow = material("Stairs arrow", DrawingColor(0.85, 0.30, 0.10))
        let flights = s.flightSteps.map { String($0) }.joined(separator: " + ")
        let info: [(String, String)] = [
            ("type", "stairs"), ("id", s.id), ("shape", s.shape.rawValue), ("steps", "\(s.count)"), ("flights", flights),
            ("riser_mm", Model3D.mm(s.riser)), ("tread_mm", Model3D.mm(s.tread)), ("width_mm", Model3D.mm(s.width)),
            ("rise_mm", Model3D.mm(s.rise)), ("bottom_mm", Model3D.mm(s.base)),
        ] + extra
        var body = Part(name: "Stairs \(s.id)", group: "Stairs", material: stone, info: info)
        s.addBody(to: &body)
        add(body)
        let dark = DrawingColor(look.r * 0.6, look.g * 0.6, look.b * 0.6)
        var edges = Part(name: "Stairs \(s.id) edges", group: "Stairs", material: material(name + " edges", dark), info: info)
        s.addEdges(to: &edges)
        add(edges)
        if let rail = s.rail, rail != .off {
            let metal = material("Stairs rail", DrawingColor(0.25, 0.25, 0.28))
            var rails = Part(name: "Stairs \(s.id) rail", group: "Stairs", material: metal, info: info)
            s.addRails(to: &rails)
            add(rails)
        }
        var pointer = Part(name: "Stairs \(s.id) up", group: "Stairs", material: arrow, info: info)
        s.addArrow(to: &pointer)
        add(pointer)
    }
}
