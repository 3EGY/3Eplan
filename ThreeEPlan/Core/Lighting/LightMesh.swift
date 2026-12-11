import Foundation

/// Which room each spot of the plan is in, on a 5 cm grid: quick to ask for thousands of points
struct RoomMap {
    /// Outside every room, and inside a wall
    static let outside = -1
    static let wall = -2

    let cell = 0.05
    let origin: Vec2
    let columns: Int
    let rows: Int
    private var cells: [Int16]
    /// Doors, windows and passages: between these heights their place in the wall looks into this room
    private var gaps: [(z0: Double, z1: Double, room: Int)] = []
    private let heights: [Double]
    private static let firstGap = -10
    /// Rooms light passes between: by an open passage, or with no wall in between
    private(set) var together: [[Int]] = []

    init(_ plan: FloorPlanData) {
        let b = plan.bounds
        let margin = 0.6
        origin = Vec2(b.min.x - margin, b.min.y - margin)
        columns = min(max(Int((b.max.x - b.min.x + 2 * margin) / cell) + 1, 1), 3000)
        rows = min(max(Int((b.max.y - b.min.y + 2 * margin) / cell) + 1, 1), 3000)
        cells = Array(repeating: Int16(Self.outside), count: columns * rows)
        heights = plan.rooms.map(\.height)
        for (k, room) in plan.rooms.enumerated() where room.floorPolygon.count >= 3 { fill(room.floorPolygon, Int16(k)) }
        for w in plan.walls {
            let d = w.direction
            let out = w.outward * max(w.thickness, 0.02)
            for (from, to) in Self.solid(w, plan) {
                let a = w.start + d * from, c = w.start + d * to
                fill([a, c, c + out, a + out], Int16(Self.wall))
            }
        }
        for o in plan.openings {
            guard let w = plan.wall(o.wallId) else { continue }
            let mid = w.start + w.direction * o.centerOffset
            let near = at(mid - w.outward * 0.2), far = at(mid + w.outward * (w.thickness + 0.2))
            let a = w.start + w.direction * (o.centerOffset - o.width / 2), b = a + w.direction * o.width
            let half = w.outward * (max(w.thickness, 0.02) / 2)
            for (room, from) in [(near, a), (far, a + half)] {
                gaps.append((o.sillHeight - 0.03, o.sillHeight + o.height + 0.03, max(room, Self.outside)))
                let along = b - a
                fill([from, from + along, from + along + half, from + half], Int16(Self.firstGap - gaps.count + 1), onlyFree: true)
            }
        }
        together = groups(plan)
    }

    /// Stretches of a wall without its open passages
    private static func solid(_ w: FloorPlanData.Wall, _ plan: FloorPlanData) -> [(Double, Double)] {
        let length = (w.end - w.start).length
        var gaps = plan.openings.filter { $0.wallId == w.id && $0.kind == .opening }
            .map { (max($0.centerOffset - $0.width / 2, 0), min($0.centerOffset + $0.width / 2, length)) }
        gaps.sort { $0.0 < $1.0 }
        var out: [(Double, Double)] = []
        var at = 0.0
        for g in gaps {
            if g.0 > at { out.append((at, g.0)) }
            at = max(at, g.1)
        }
        if at < length { out.append((at, length)) }
        return out
    }

    private mutating func fill(_ polygon: [Vec2], _ value: Int16, onlyFree: Bool = false) {
        let lowest = polygon.map(\.y).min() ?? 0, highest = polygon.map(\.y).max() ?? 0
        let r0 = max(0, Int(((lowest - origin.y) / cell).rounded(.down)))
        let r1 = min(rows - 1, Int(((highest - origin.y) / cell).rounded(.up)))
        guard r0 <= r1 else { return }
        for r in r0...r1 {
            let y = origin.y + (Double(r) + 0.5) * cell
            var cuts: [Double] = []
            for i in polygon.indices {
                let a = polygon[i], b = polygon[(i + 1) % polygon.count]
                if (a.y > y) != (b.y > y) { cuts.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            cuts.sort()
            var k = 0
            while k + 1 < cuts.count {
                let c0 = max(0, Int(((cuts[k] - origin.x) / cell - 0.5).rounded(.up)))
                let c1 = min(columns - 1, Int(((cuts[k + 1] - origin.x) / cell - 0.5).rounded(.down)))
                if c0 <= c1 {
                    for c in c0...c1 where !onlyFree || cells[r * columns + c] < 0 { cells[r * columns + c] = value }
                }
                k += 2
            }
        }
    }

    func at(_ x: Double, _ y: Double) -> Int {
        let c = Int(((x - origin.x) / cell).rounded(.down)), r = Int(((y - origin.y) / cell).rounded(.down))
        guard c >= 0, r >= 0, c < columns, r < rows else { return Self.outside }
        let v = Int(cells[r * columns + c])
        return v <= Self.firstGap ? Self.wall : v
    }

    /// The room a spot of a surface looks into: `up` is how far the surface faces up, -1…1
    func look(_ x: Double, _ y: Double, _ z: Double, up: Double) -> Int {
        let c = Int(((x - origin.x) / cell).rounded(.down)), r = Int(((y - origin.y) / cell).rounded(.down))
        guard c >= 0, r >= 0, c < columns, r < rows else { return Self.outside }
        let v = Int(cells[r * columns + c])
        // Under the floor and over the ceiling
        if v >= 0 { return z < -0.01 || z > heights[v] + 0.005 ? Self.outside : v }
        if v <= Self.firstGap {
            let g = gaps[Self.firstGap - v]
            if z > g.z0, z < g.z1 { return g.room }
            return abs(up) > 0.9 ? Self.outside : Self.wall
        }
        // Tops of walls
        return v == Self.wall && abs(up) > 0.9 ? Self.outside : v
    }

    func at(_ p: Vec2) -> Int { at(p.x, p.y) }

    private func groups(_ plan: FloorPlanData) -> [[Int]] {
        let n = plan.rooms.count
        var joined: [[Bool]] = Array(repeating: Array(repeating: false, count: n), count: n)
        for o in plan.openings where o.kind == .opening {
            guard let w = plan.wall(o.wallId) else { continue }
            let p = w.start + w.direction * o.centerOffset
            let near = at(p - w.outward * 0.2), far = at(p + w.outward * (w.thickness + 0.2))
            if near >= 0, far >= 0, near != far { joined[near][far] = true; joined[far][near] = true }
        }
        // Rooms side by side with nothing between them, for half a metre at least
        var touching: [Int: Int] = [:]
        for r in 0..<rows {
            for c in 0..<columns {
                let a = Int(cells[r * columns + c])
                guard a >= 0 else { continue }
                if c + 1 < columns {
                    let b = Int(cells[r * columns + c + 1])
                    if b >= 0, b != a { touching[min(a, b) * 10000 + max(a, b), default: 0] += 1 }
                }
                if r + 1 < rows {
                    let b = Int(cells[(r + 1) * columns + c])
                    if b >= 0, b != a { touching[min(a, b) * 10000 + max(a, b), default: 0] += 1 }
                }
            }
        }
        for (key, count) in touching where count >= 10 {
            joined[key / 10000][key % 10000] = true
            joined[key % 10000][key / 10000] = true
        }
        return (0..<n).map { start in
            var seen = [start]
            var at = 0
            while at < seen.count {
                for k in 0..<n where joined[seen[at]][k] && !seen.contains(k) { seen.append(k) }
                at += 1
            }
            return seen
        }
    }
}

/// The project's 3D model cut into small faces, so that light can be worked out at every corner of them.
struct LightMesh {
    /// The model with its faces cut; each part says in its details ("v0") where its points start in the lists below
    var model: Model3D
    /// Points and the way each faces, metres, plan axes
    var position: [Float] = []
    var normal: [Float] = []
    /// Where light is measured for each point: a little off the surface
    var sample: [Float] = []
    /// The room each point looks into (RoomMap.outside or .wall for none)
    var room: [Int16] = []
    /// Surface each point stands for, m²
    var area: [Float] = []
    /// The lamp each point is the shining part of (index into lampIds), or -1
    var lamp: [Int16] = []
    /// Where a point hidden in a wall takes its light from
    var borrow: [Int32] = []
    var lampIds: [UUID] = []
    var count: Int { room.count }

    private struct Face {
        var corners: [Vec3]
        var normal: Vec3
        var area: Double
        var indoor: Bool
        var fine: Bool
    }

    /// `points`: how many points to aim for
    static func build(_ plan: FloorPlanData, design: TradeDesign, map: RoomMap, points: Int) -> LightMesh {
        var d = design
        d.routes = []
        var source = Model3D.project(plan, design: d)
        source.addThresholds(plan)
        var lampIndex: [String: Int] = [:]
        var lampIds: [UUID] = []
        for item in design.items where item.isLamp {
            lampIndex[item.id.uuidString] = lampIds.count
            lampIds.append(item.id)
        }
        var faces: [[Face]] = []
        var surface = 0.0
        for part in source.parts {
            let type = part.info.first { $0.0 == "type" }?.1 ?? ""
            let building = type == "wall" || type == "floor" || type == "ceiling" || type == "column" || type == "stairs"
            let list = Self.faces(of: part, map: map, fine: building)
            for f in list where f.fine && f.indoor { surface += f.area }
            faces.append(list)
        }
        // Points are laid on a grid of squares of this side
        let wanted = max(Double(points) * 0.7, 2000)
        let step = min(max((surface / wanted).squareRoot(), 0.045), 0.25)

        var mesh = LightMesh(model: Model3D(name: source.name))
        mesh.model.materials = source.materials
        mesh.model.info = source.info
        mesh.lampIds = lampIds
        for (k, part) in source.parts.enumerated() {
            var out = Model3D.Part(name: part.name, group: part.group, material: part.material, info: part.info)
            let first = mesh.room.count
            var glow = -1
            if part.material < source.materials.count, source.materials[part.material].name.hasPrefix(ShapeTone.glow.rawValue + "_"),
               let id = part.info.first(where: { $0.0 == "id" })?.1, let index = lampIndex[id] { glow = index }
            for f in faces[k] { mesh.add(f, to: &out, step: step, map: map, lamp: glow) }
            out.info.append(("v0", String(first)))
            if !out.isEmpty { mesh.model.parts.append(out) }
        }
        mesh.lend()
        return mesh
    }

    // MARK: - Faces

    private static func faces(of part: Model3D.Part, map: RoomMap, fine: Bool) -> [Face] {
        let out = outward(part)
        var list: [Face] = []
        var i = 0
        let idx = part.indices
        while i + 2 < idx.count {
            let a = part.positions[idx[i]], b = part.positions[idx[i + 1]], c = part.positions[idx[i + 2]]
            var corners = [a, b, c]
            var used = 3
            // Two triangles making one rectangle
            if i + 5 < idx.count, idx[i + 3] == idx[i], idx[i + 4] == idx[i + 2] {
                let d = part.positions[idx[i + 5]]
                let gap = (a + c) - (b + d)
                if gap.length < 1e-4 { corners = [a, b, c, d]; used = 6 }
            }
            let flip = out[idx[i]]
            i += used
            let u = corners[1] - corners[0], v = corners[2] - corners[0]
            let n = Vec3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
            let size = n.length
            guard size > 1e-10 else { continue }
            let unit = n * (flip / size)
            let area = corners.count == 4 ? size : size / 2
            var mid = Vec3(0, 0, 0)
            for p in corners { mid = mid + p }
            mid = mid * (1 / Double(corners.count))
            let room = map.look(mid.x + unit.x * 0.12, mid.y + unit.y * 0.12, mid.z + unit.z * 0.12, up: unit.z)
            list.append(Face(corners: corners, normal: unit, area: area, indoor: room >= 0, fine: fine))
        }
        return list
    }

    /// For each point of a part, whether its faces turn out (1) or in (-1), told by the volume of the solid it belongs to
    private static func outward(_ part: Model3D.Part) -> [Double] {
        let n = part.positions.count
        var parent = Array(0..<n)
        func root(_ i: Int) -> Int {
            var k = i
            while parent[k] != k {
                parent[k] = parent[parent[k]]
                k = parent[k]
            }
            return k
        }
        var i = 0
        let idx = part.indices
        while i + 2 < idx.count {
            let a = root(idx[i])
            let b = root(idx[i + 1])
            if a != b { parent[b] = a }
            let c = root(idx[i + 2]), a2 = root(idx[i])
            if c != a2 { parent[c] = a2 }
            i += 3
        }
        var volume = Array(repeating: 0.0, count: n)
        var anchor: [Int: Vec3] = [:]
        i = 0
        while i + 2 < idx.count {
            let r = root(idx[i])
            let o = anchor[r] ?? part.positions[idx[i]]
            anchor[r] = o
            let a = part.positions[idx[i]] - o, b = part.positions[idx[i + 1]] - o, c = part.positions[idx[i + 2]] - o
            let cx = b.y * c.z - b.z * c.y, cy = b.z * c.x - b.x * c.z, cz = b.x * c.y - b.y * c.x
            volume[r] += a.x * cx + a.y * cy + a.z * cz
            i += 3
        }
        return (0..<n).map { volume[root($0)] < -1e-12 ? -1 : 1 }
    }

    private mutating func add(_ f: Face, to part: inout Model3D.Part, step: Double, map: RoomMap, lamp: Int) {
        var mid = Vec3(0, 0, 0)
        for p in f.corners { mid = mid + p }
        mid = mid * (1 / Double(f.corners.count))
        var side = f.fine ? step : max(step, 0.12)
        if !f.indoor { side = max(side * 4, 0.35) }
        var points: [Vec3] = []
        var triangles: [Int] = []
        if f.corners.count == 4 {
            let a = f.corners[0], u = f.corners[1] - a, v = f.corners[3] - a
            let small = max(u.length, v.length) < 0.22
            let nu = small ? 1 : min(max(1, Int((u.length / side).rounded(.up))), 400)
            let nv = small ? 1 : min(max(1, Int((v.length / side).rounded(.up))), 400)
            for j in 0...nv {
                for i in 0...nu {
                    points.append(a + u * (Double(i) / Double(nu)) + v * (Double(j) / Double(nv)))
                }
            }
            for j in 0..<nv {
                for i in 0..<nu {
                    let p = j * (nu + 1) + i, q = p + nu + 1
                    // Alternate the diagonal, so no slant shows in the light
                    if (i + j) % 2 == 0 { triangles += [p, p + 1, q + 1, p, q + 1, q] } else { triangles += [p, p + 1, q, p + 1, q + 1, q] }
                }
            }
        } else {
            Self.cut(f.corners, side: max(side, 0.1), &points, &triangles)
        }
        let base = part.positions.count
        part.positions += points
        part.indices += triangles.map { $0 + base }
        let share = Float(f.area / Double(points.count))
        let n = f.normal
        for p in points {
            position.append(Float(p.x)); position.append(Float(p.y)); position.append(Float(p.z))
            normal.append(Float(n.x)); normal.append(Float(n.y)); normal.append(Float(n.z))
            // Off the surface, and in from its edge, where another surface usually meets it
            let toMid = mid - p
            let reach = toMid.length
            let inset = reach > 1e-6 ? toMid * (min(0.03, reach * 0.3) / reach) : Vec3(0, 0, 0)
            let s = p + n * 0.015 + inset
            sample.append(Float(s.x)); sample.append(Float(s.y)); sample.append(Float(s.z))
            let look = p + n * 0.1 + (reach > 1e-6 ? toMid * (min(0.07, reach * 0.5) / reach) : Vec3(0, 0, 0))
            room.append(Int16(map.look(look.x, look.y, look.z, up: n.z)))
            area.append(share)
            self.lamp.append(Int16(lamp))
        }
    }

    /// Cuts a triangle in halves across its longest side until it is small
    private static func cut(_ corners: [Vec3], side: Double, _ points: inout [Vec3], _ triangles: inout [Int]) {
        var found: [Vec3: Int] = [:]
        var list: [Vec3] = []
        func index(_ p: Vec3) -> Int {
            let key = Vec3((p.x * 1000).rounded(), (p.y * 1000).rounded(), (p.z * 1000).rounded())
            if let i = found[key] { return i }
            found[key] = list.count
            list.append(p)
            return list.count - 1
        }
        var out: [Int] = []
        var stack: [(Vec3, Vec3, Vec3)] = [(corners[0], corners[1], corners[2])]
        while let (a, b, c) = stack.popLast() {
            let ab = (b - a).length, bc = (c - b).length, ca = (a - c).length
            let longest = max(ab, bc, ca)
            if longest <= side * 1.5 || stack.count > 4000 {
                out += [index(a), index(b), index(c)]
            } else if longest == ab {
                let m = (a + b) * 0.5
                stack.append((a, m, c)); stack.append((m, b, c))
            } else if longest == bc {
                let m = (b + c) * 0.5
                stack.append((a, b, m)); stack.append((a, m, c))
            } else {
                let m = (c + a) * 0.5
                stack.append((a, b, m)); stack.append((m, b, c))
            }
        }
        points = list
        triangles = out
    }

    /// Points hidden inside a wall take the light of the nearest point of their face that is not
    private mutating func lend() {
        borrow = (0..<room.count).map { Int32($0) }
        var hidden = room.map { $0 == Int16(RoomMap.wall) }
        guard hidden.contains(true) else { return }
        var base = 0
        for part in model.parts {
            let idx = part.indices
            for _ in 0..<12 {
                var found: [(Int, Int32)] = []
                var i = 0
                while i + 2 < idx.count {
                    let t = [base + idx[i], base + idx[i + 1], base + idx[i + 2]]
                    i += 3
                    guard let lit = t.first(where: { !hidden[$0] }) else { continue }
                    for v in t where hidden[v] { found.append((v, borrow[lit])) }
                }
                if found.isEmpty { break }
                for (v, from) in found where hidden[v] {
                    borrow[v] = from
                    hidden[v] = false
                }
            }
            base += part.positions.count
        }
    }
}

extension Model3D {
    /// The floor under doors and passages, which no room's floor covers
    mutating func addThresholds(_ plan: FloorPlanData) {
        let floor = material("Floor", DrawingColor(0.80, 0.78, 0.74))
        for o in plan.openings where o.kind != .window && o.sillHeight < 0.05 {
            guard let w = plan.wall(o.wallId) else { continue }
            let a = w.start + w.direction * (o.centerOffset - o.width / 2)
            let b = a + w.direction * o.width
            let out = w.outward * w.thickness
            var part = Part(name: "Threshold " + o.id, group: "Floors", material: floor, info: [("type", "floor"), ("id", o.id)])
            part.addPrism([a, b, b + out, a + out], z0: -0.05, z1: -0.002)
            add(part)
        }
    }
}
