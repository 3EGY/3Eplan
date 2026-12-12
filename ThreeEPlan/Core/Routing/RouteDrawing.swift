import Foundation

/// How runs look on a plan, the same in the app, the PDF and the DXF: runs sharing a stretch side by side, a dashed line
/// under the floor, one slash per wire, the run's code, conduit size and wires beside it, and a riser mark where it
/// goes up into the ceiling (open circle) or down into the floor (filled circle).
enum RouteDrawing {
    /// Space between runs drawn side by side (metres)
    static let laneGap = 0.07

    /// Drawn path of every run: where runs share a stretch each gets its own lane
    static func lanes(_ routes: [TradeRoute], in design: TradeDesign, gap: Double = laneGap) -> [UUID: [Vec2]] {
        struct Taken { var a: Vec2; var b: Vec2; var lane: Int }
        var taken: [Taken] = []
        var result: [UUID: [Vec2]] = [:]
        for route in routes.sorted(by: { $0.code < $1.code }) {
            let path = RoutePath.simplified(route.horizontalPath(in: design))
            guard path.count >= 2 else { continue }
            var offsets: [Vec2] = []
            var previous = 0
            for (a, b) in zip(path, path.dropFirst()) {
                let used: Set<Int> = Set(taken.filter { overlap($0.a, $0.b, a, b) }.map { $0.lane })
                var lane: Int = previous
                if used.contains(lane) {
                    lane = 0
                    while used.contains(lane) { lane += 1 }
                }
                taken.append(Taken(a: a, b: b, lane: lane))
                previous = lane
                let normal: Vec2 = side(a, b)
                let shift: Double = laneOffset(lane) * gap
                offsets.append(normal * shift)
            }
            result[route.id] = offsetPath(path, offsets)
        }
        return result
    }

    /// Space between tubes laid side by side in 3D (metres)
    static let tubeGap = 0.05

    /// Centre line of a run in 3D: up (or down) from the element, along its lane at the run's level, to the other element
    static func path3D(_ route: TradeRoute, lane: [Vec2], in design: TradeDesign) -> [Vec3] {
        guard let a = design.item(route.startId), let b = design.item(route.endId), lane.count >= 2 else { return [] }
        return [a.position] + lane.map { Vec3($0.x, $0.y, route.elevation) } + [b.position]
    }

    /// 0, +1, −1, +2, −2 … lanes out from the middle
    static func laneOffset(_ lane: Int) -> Double { lane == 0 ? 0 : Double((lane + 1) / 2) * (lane % 2 == 1 ? 1 : -1) }

    /// Shapes of one run along its drawn path. Scale enlarges ticks and text (1 = plan size).
    static func shapes(_ route: TradeRoute, path: [Vec2], in design: TradeDesign, scale: Double = 1) -> [DrawingShape] {
        guard path.count >= 2 else { return [] }
        var out: [DrawingShape] = []
        if route.underFloor {
            out += dashed(path, dash: 0.12 * scale, gap: 0.07 * scale)
        } else {
            out.append(.polyline(path, closed: false, filled: false))
        }
        // The longest stretch carries the slashes and the label
        let (a, b) = zip(path, path.dropFirst()).max { ($0.1 - $0.0).length < ($1.1 - $1.0).length }!
        let length = (b - a).length
        guard length > 1e-6 else { return out }
        let u = (b - a) * (1 / length), n = Vec2(-u.y, u.x)
        let mid = (a + b) * 0.5
        let wires = route.conductors.filter { !$0.role.isCable }
        let cables = route.conductors.filter { $0.role.isCable }
        if !wires.isEmpty, length > 0.25 * scale {
            let step = 0.035 * scale, half = 0.05 * scale
            for k in wires.indices {
                let c = mid + u * (Double(k) - Double(wires.count - 1) / 2) * step
                // Slashes lean along the run; the earth wire's is longer
                let extra = wires[k].role == .earth ? 1.5 : 1
                out.append(.line(c - n * half * extra - u * half * 0.5, c + n * half * extra + u * half * 0.5))
            }
        }
        var label = route.code + " Ø\(route.diameterMM)"
        if !wires.isEmpty { label += " " + wireText(wires) }
        if !cables.isEmpty { label += " " + cableText(cables) }
        if route.underFloor { label += " " + tr("(floor)", "(أرضي)") }
        let readable = PlanDrawing.readable(a, b)
        let offset = n.y < 0 || (abs(n.y) < 1e-9 && n.x < 0) ? n * -1 : n
        out.append(.text(label, at: mid + offset * (0.1 * scale), height: 0.07 * scale, angle: readable, align: .center))
        // Risers where the run leaves the slab or the floor to reach the element
        for (id, end) in [(route.startId, path[0]), (route.endId, path[path.count - 1])] {
            guard let item = design.item(id), abs(item.position.z - route.elevation) > 0.1 else { continue }
            out.append(.circle(end, radius: 0.035 * scale, filled: route.underFloor))
        }
        return out
    }

    /// "3×2.5" and "2×1.5" for the wires
    static func wireText(_ wires: [Conductor]) -> String {
        var groups: [(Double, Int)] = []
        for w in wires {
            if let i = groups.firstIndex(where: { $0.0 == w.sizeMM2 }) { groups[i].1 += 1 } else { groups.append((w.sizeMM2, 1)) }
        }
        return groups.map { "\($0.1)×\(Conductor.size($0.0))" }.joined(separator: "+")
    }

    static func cableText(_ cables: [Conductor]) -> String {
        var groups: [(String, Int)] = []
        for c in cables {
            let name = c.cable.isEmpty ? c.role.title : c.cable
            if let i = groups.firstIndex(where: { $0.0 == name }) { groups[i].1 += 1 } else { groups.append((name, 1)) }
        }
        return groups.map { $0.1 == 1 ? $0.0 : "\($0.1)×\($0.0)" }.joined(separator: "+")
    }

    // MARK: - Geometry

    /// Same line and overlapping by more than a few centimetres
    static func overlap(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Bool {
        let ab = b - a, cd = d - c
        let lab = ab.length, lcd = cd.length
        guard lab > 1e-6, lcd > 1e-6 else { return false }
        let u = ab * (1 / lab)
        guard abs(u.x * cd.y - u.y * cd.x) / lcd < 0.02 else { return false }
        let off = c - a
        guard abs(u.x * off.y - u.y * off.x) < 0.02 else { return false }
        let t0 = (c - a).dot(u), t1 = (d - a).dot(u)
        return min(max(t0, t1), lab) - max(min(t0, t1), 0) > 0.05
    }

    /// Side the lanes are counted toward, the same whichever way the run goes
    static func side(_ a: Vec2, _ b: Vec2) -> Vec2 {
        let v = b - a
        let l = v.length
        guard l > 1e-9 else { return Vec2(0, 0) }
        let n = Vec2(-v.y / l, v.x / l)
        return n.x > 1e-9 || (abs(n.x) <= 1e-9 && n.y > 0) ? n : n * -1
    }

    /// The path moved sideways stretch by stretch, corners joined where the moved stretches meet;
    /// the ends still start at the elements
    static func offsetPath(_ path: [Vec2], _ offsets: [Vec2]) -> [Vec2] {
        guard path.count >= 2, offsets.count == path.count - 1 else { return path }
        var out = [path[0]]
        out.append(path[0] + offsets[0])
        for i in 1..<(path.count - 1) {
            let a0 = path[i - 1] + offsets[i - 1], a1 = path[i] + offsets[i - 1]
            let b0 = path[i] + offsets[i], b1 = path[i + 1] + offsets[i]
            if let x = intersection(a0, a1, b0, b1) { out.append(x) } else { out.append(a1); out.append(b0) }
        }
        out.append(path[path.count - 1] + offsets[offsets.count - 1])
        out.append(path[path.count - 1])
        return RoutePath.simplified(out)
    }

    static func intersection(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Vec2? {
        let r = b - a, s = d - c
        let den = r.x * s.y - r.y * s.x
        guard abs(den) > 1e-9 else { return nil }
        let t = ((c.x - a.x) * s.y - (c.y - a.y) * s.x) / den
        return a + r * t
    }

    /// Dashes along a polyline
    static func dashed(_ path: [Vec2], dash: Double, gap: Double) -> [DrawingShape] {
        var out: [DrawingShape] = []
        var drawing = true, left = dash
        for (a, b) in zip(path, path.dropFirst()) {
            let length = (b - a).length
            guard length > 1e-9 else { continue }
            let u = (b - a) * (1 / length)
            var at = 0.0
            while at < length - 1e-9 {
                let step = min(left, length - at)
                if drawing { out.append(.line(a + u * at, a + u * (at + step))) }
                at += step
                left -= step
                if left <= 1e-9 { drawing.toggle(); left = drawing ? dash : gap }
            }
        }
        return out
    }
}
