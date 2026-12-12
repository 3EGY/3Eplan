import Foundation

/// Works out how the lamps and the daylight fall on every surface of a project: straight light with shadows, by the
/// candela of each lamp, then what walls, floors and ceilings give back. Each lamp is worked out once, for one lumen;
/// turning it on and off, dimming it or changing its colour then only adds numbers up.
///
/// The work is done in steps (`step`), so that the page or the phone stays quick meanwhile.
final class LightBaker {
    let mesh: LightMesh
    /// The mesh is the one `reuse` had
    let sameMesh: Bool
    let plan: FloorPlanData
    /// The elements without their light settings: while these stay, the mesh does too
    private let bare: TradeDesign
    private let points: Int
    private let map: RoomMap
    private let rays: RayScene

    /// Points looking into each room, and those looking into none
    private let roomPoints: [[Int32]]
    private let outsidePoints: [Int32]
    private let patches: [[Patch]]
    private let roomArea: [Double]
    private let desk: [[Vec3]]

    private var sources: [Source] = []
    /// Light of each source at its points and over the rooms' work places, for one lumen
    private var cast: [[Float]] = []
    private var onDesk: [[Int: [Float]]] = []
    private var shade: [Float]
    private var sunCast: [Float] = []
    private var sunGiven: [Float] = []
    private var sunDirection: Vec3?

    private enum Work: Equatable { case shade, source(Int), sun }
    private var queue: [Work] = []
    private var at = 0
    private var done = 0
    private var total = 1
    private var bounce: [Int: Bounce] = [:]

    /// What a room's surfaces give back, one spot of them
    private struct Patch {
        var place: Vec3
        var normal: Vec3
        var area: Double
        var reflect: Double
    }

    private struct Bounce {
        /// Eight numbers for each spot: place, normal, light given back, area
        var spots: [Float] = []
        /// What stays in the room after that, evenly
        var rest: Float = 0
    }

    private struct Source {
        var lamp: UUID?
        /// A window: square metres of sky
        var sky = 0.0
        var points: [Float] = []
        var axis: [Float] = [0, 0, -1]
        var side: [Float] = [1, 0, 0]
        var across: [Float] = [0, -1, 0]
        var table: LightTable
        /// Rooms it reaches; none: outside
        var rooms: [Int] = []
        /// Points of the mesh it may reach
        var reach: [Int32] = []
        var key = 0

        init(table: LightTable) { self.table = table }
    }

    // MARK: - Start

    /// `points`: how many points of the model light is worked out at. What `old` already knows is taken over.
    init(plan: FloorPlanData, design: TradeDesign, photometry: [String: Photometry] = [:], points: Int = 90_000, reuse old: LightBaker? = nil) {
        self.plan = plan
        self.points = points
        let bare = Self.bare(design)
        self.bare = bare
        var kept: LightBaker?
        if let old, old.points == points, old.plan == plan, old.bare == bare { kept = old }
        sameMesh = kept != nil
        if let k = kept {
            mesh = k.mesh
            map = k.map
            rays = k.rays
            roomPoints = k.roomPoints
            outsidePoints = k.outsidePoints
            patches = k.patches
            roomArea = k.roomArea
            desk = k.desk
            shade = k.shade
            sunCast = k.sunCast
            sunGiven = k.sunGiven
            sunDirection = k.queue.contains(.sun) ? nil : k.sunDirection
            if k.queue.contains(.shade) { queue.append(.shade) }
        } else {
            let map = RoomMap(plan)
            self.map = map
            let mesh = LightMesh.build(plan, design: design, map: map, points: points)
            self.mesh = mesh
            rays = RayScene(triangles: Self.solids(plan, design: design))
            var inRoom: [[Int32]] = Array(repeating: [], count: plan.rooms.count)
            var outside: [Int32] = []
            for i in 0..<mesh.count where Int(mesh.borrow[i]) == i {
                let r = Int(mesh.room[i])
                if r >= 0 { inRoom[r].append(Int32(i)) } else if r == RoomMap.outside { outside.append(Int32(i)) }
            }
            roomPoints = inRoom
            outsidePoints = outside
            let spots = plan.rooms.map { Self.patches($0) }
            patches = spots
            roomArea = spots.map { $0.reduce(0.0) { $0 + $1.area } }
            desk = plan.rooms.map { Self.desk($0) }
            shade = Array(repeating: 1, count: mesh.count)
            queue.append(.shade)
        }
        sources = lampSources(design, photometry) + windowSources()
        for (i, s) in sources.enumerated() {
            if let k = kept, let same = k.sources.firstIndex(where: { $0.key == s.key }), !k.queue.contains(.source(same)) {
                cast.append(k.cast[same])
                onDesk.append(k.onDesk[same])
            } else {
                cast.append(Array(repeating: 0, count: s.reach.count))
                onDesk.append([:])
                queue.append(.source(i))
            }
        }
        total = max(queue.reduce(0) { $0 + size($1) }, 1)
    }

    /// Whether a project's light can be taken as it is (the runs and the switches do not matter here)
    func suits(_ plan: FloorPlanData, _ design: TradeDesign) -> Bool { plan == self.plan && Self.bare(design) == bare }

    private static func bare(_ design: TradeDesign) -> TradeDesign {
        var out = design
        out.routes = []
        out.counters = [:]
        out.nextRoute = 1
        for i in out.items.indices { out.items[i].light = nil }
        return out
    }

    /// Triangles of what light does not pass: walls, ceilings, doors, furniture (not lamps, glass and small things)
    private static func solids(_ plan: FloorPlanData, design: TradeDesign) -> [Float] {
        var d = design
        d.routes = []
        d.items = design.items.filter { item in
            let s = item.resolvedSize
            return !item.isLamp && max(s.x, max(s.y, s.z)) > 0.28
        }
        let model = Model3D.project(plan, design: d)
        var out: [Float] = []
        for part in model.parts {
            let type = part.info.first { $0.0 == "type" }?.1 ?? ""
            let look = model.materials[part.material]
            guard type == "ceiling" || look.opacity > 0.95 else { continue }
            for i in part.indices {
                let p = part.positions[i]
                out.append(Float(p.x))
                out.append(Float(p.y))
                out.append(Float(p.z))
            }
        }
        return out
    }

    /// The floor, ceiling and walls of a room as a few big spots
    private static func patches(_ room: FloorPlanData.Room) -> [Patch] {
        let poly = room.floorPolygon
        guard poly.count >= 3, room.height > 0.5 else { return [] }
        let floor = Geo.polygonArea(poly)
        let all = 2 * floor + Geo.perimeter(poly) * room.height
        let side = max(0.7, (all / 30).squareRoot())
        var out: [Patch] = []
        // Floor and ceiling: squares inside the outline
        let xs = poly.map(\.x), ys = poly.map(\.y)
        let x0 = xs.min() ?? 0, x1 = xs.max() ?? 0, y0 = ys.min() ?? 0, y1 = ys.max() ?? 0
        let nx = max(1, Int(((x1 - x0) / side).rounded(.up)))
        let ny = max(1, Int(((y1 - y0) / side).rounded(.up)))
        var spots: [Vec2] = []
        for i in 0..<nx {
            for j in 0..<ny {
                let x = x0 + (x1 - x0) * (Double(i) + 0.5) / Double(nx)
                let y = y0 + (y1 - y0) * (Double(j) + 0.5) / Double(ny)
                if Geo.pointInPolygon(Vec2(x, y), poly) { spots.append(Vec2(x, y)) }
            }
        }
        if spots.isEmpty { spots = [Geo.centroid(poly)] }
        let each = floor / Double(spots.count)
        for p in spots {
            out.append(Patch(place: Vec3(p.x, p.y, 0.02), normal: Vec3(0, 0, 1), area: each, reflect: 0.38))
            out.append(Patch(place: Vec3(p.x, p.y, room.height - 0.02), normal: Vec3(0, 0, -1), area: each, reflect: 0.75))
        }
        let ccw = Geo.ensureCCW(poly)
        for i in ccw.indices {
            let a = ccw[i], b = ccw[(i + 1) % ccw.count]
            let length = (b - a).length
            guard length > 0.05 else { continue }
            let inward = (b - a).normalized.perpendicular
            let n = max(1, Int((length / (side * 1.4)).rounded(.up)))
            let area = length * room.height / Double(n) / 2
            for k in 0..<n {
                let p = a + (b - a) * ((Double(k) + 0.5) / Double(n)) + inward * 0.03
                for row in 0..<2 {
                    let z = room.height * (Double(row) + 0.5) / 2
                    out.append(Patch(place: Vec3(p.x, p.y, z), normal: Vec3(inward.x, inward.y, 0), area: area, reflect: 0.65))
                }
            }
        }
        return out
    }

    /// Where a room's light is measured: 80 cm above the floor, away from its walls
    private static func desk(_ room: FloorPlanData.Room) -> [Vec3] {
        let poly = room.floorPolygon
        guard poly.count >= 3 else { return [] }
        let step = min(max((Geo.polygonArea(poly) / 60).squareRoot(), 0.25), 1)
        let xs = poly.map(\.x), ys = poly.map(\.y)
        let x1 = xs.max() ?? 0, y0 = ys.min() ?? 0, y1 = ys.max() ?? 0
        var out: [Vec3] = []
        var x = (xs.min() ?? 0) + step / 2
        while x < x1 {
            var y = y0 + step / 2
            while y < y1 {
                let p = Vec2(x, y)
                if Geo.pointInPolygon(p, poly), Geo.distanceToEdges(p, polygon: poly) > 0.25 { out.append(Vec3(x, y, 0.8)) }
                y += step
            }
            x += step
        }
        if out.isEmpty {
            let c = Geo.centroid(poly)
            out.append(Vec3(c.x, c.y, 0.8))
        }
        return out
    }

    // MARK: - Lamps and windows

    static func photometry(_ spec: LightSpec, _ library: [String: Photometry]) -> Photometry {
        if let file = spec.ies, let p = library[file] ?? BuiltInLights.photometry(file) { return p }
        return Photometry.made(beam: spec.beam, field: spec.field, shape: spec.shape)
    }

    /// Where a lamp's light leaves it (its frame: along the wall, into the room, up), and which way it points
    private static func bulb(_ item: PlanItem, spec: LightSpec) -> (places: [Vec3], axis: Vec3) {
        let s = item.resolvedSize
        let down = Vec3(0, 0, -1)
        switch item.typeId {
        case "el.lspot":
            return ([Vec3(0, 0, -0.03)], down)
        case "el.lchand":
            let r = s.x * 0.32
            let ring = (0..<3).map { k -> Vec3 in
                let a = Double(k) * 2 * Double.pi / 3
                return Vec3(r * cos(a), r * sin(a), -s.z * 0.6)
            }
            return (ring, down)
        case "el.lpanel":
            let x = s.x * 0.28, y = s.y * 0.28, z = -s.z - 0.015
            return ([Vec3(x, y, z), Vec3(-x, y, z), Vec3(-x, -y, z), Vec3(x, -y, z)], down)
        case "el.lstrip":
            let n = min(max(Int((s.x / 0.4).rounded()), 2), 8)
            let row = (0..<n).map { k -> Vec3 in
                let t = (Double(k) + 0.5) / Double(n) - 0.5
                return Vec3(s.x * t, 0, -s.z - 0.01)
            }
            return (row, down)
        case "el.lwall":
            let into = spec.shape == .down && spec.ies == nil
            return ([Vec3(0, s.y * 0.62 + 0.04, 0)], into ? Vec3(0, 1, 0) : down)
        case "el.lout":
            return ([Vec3(0, s.y * 0.6 + 0.05, 0)], down)
        default:
            return ([Vec3(0, 0, -0.085)], down)
        }
    }

    private func lampSources(_ design: TradeDesign, _ library: [String: Photometry]) -> [Source] {
        var out: [Source] = []
        for item in design.items where item.isLamp {
            let spec = item.lightSpec
            let frame = ItemShapes.frame(of: item, in: plan)
            let (places, axis) = Self.bulb(item, spec: spec)
            // Tipped toward `turn`, measured from along the wall
            let tilt = spec.tilt * Double.pi / 180, turn = spec.turn * Double.pi / 180
            let other = abs(axis.z) > 0.5 ? Vec3(0, 1, 0) : Vec3(0, 0, 1)
            let way = Vec3(cos(turn), 0, 0) + other * sin(turn)
            let aim = axis * cos(tilt) + way * sin(tilt)
            func world(_ v: Vec3) -> Vec3 {
                let x = frame.u.x * v.x + frame.v.x * v.y
                let y = frame.u.y * v.x + frame.v.y * v.y
                return Vec3(x, y, v.z)
            }
            var s = Source(table: LightTable(Self.photometry(spec, library)))
            s.lamp = item.id
            for p in places {
                let q = frame.point(p)
                s.points += [Float(q.x), Float(q.y), Float(q.z)]
            }
            let a = world(aim)
            // Along the lamp, square to where it points
            var side = world(Vec3(1, 0, 0))
            let lean = side.x * a.x + side.y * a.y + side.z * a.z
            side = side - a * lean
            if side.length < 1e-3 { side = world(other) }
            side = side * (1 / max(side.length, 1e-9))
            let across = Vec3(a.y * side.z - a.z * side.y, a.z * side.x - a.x * side.z, a.x * side.y - a.y * side.x)
            s.axis = [Float(a.x), Float(a.y), Float(a.z)]
            s.side = [Float(side.x), Float(side.y), Float(side.z)]
            s.across = [Float(across.x), Float(across.y), Float(across.z)]
            var home = map.at(Double(s.points[0]), Double(s.points[1]))
            if home < 0, let id = item.roomId, let k = plan.rooms.firstIndex(where: { $0.id == id }) { home = k }
            s.rooms = home >= 0 ? map.together[home] : []
            out.append(finished(s))
        }
        return out
    }

    /// Windows in outer walls let the sky into their room
    private func windowSources() -> [Source] {
        var out: [Source] = []
        let angles = (0...36).map { Double($0) * 5 }
        let row = angles.map { max(0, cos($0 * Double.pi / 180)) }
        let table = LightTable(Photometry(gamma: angles, planes: [0], candela: [row]))
        for o in plan.openings where o.kind == .window {
            guard let w = plan.wall(o.wallId) else { continue }
            let mid = w.start + w.direction * o.centerOffset
            let inside = map.at(mid - w.outward * 0.2)
            let beyond = map.at(mid + w.outward * (w.thickness + 0.25))
            guard inside >= 0, beyond == RoomMap.outside else { continue }
            var s = Source(table: table)
            s.sky = o.width * o.height
            for (x, z) in [(-0.25, 0.25), (0.25, 0.25), (-0.25, 0.75), (0.25, 0.75)] {
                let p = mid + w.direction * (o.width * x) - w.outward * 0.06
                s.points += [Float(p.x), Float(p.y), Float(o.sillHeight + o.height * z)]
            }
            s.axis = [Float(-w.outward.x), Float(-w.outward.y), 0]
            s.rooms = map.together[inside]
            out.append(finished(s))
        }
        return out
    }

    private func finished(_ source: Source) -> Source {
        var s = source
        if s.rooms.isEmpty {
            s.reach = outsidePoints
        } else if s.rooms.count == 1 {
            s.reach = roomPoints[s.rooms[0]]
        } else {
            s.reach = s.rooms.flatMap { roomPoints[$0] }
        }
        var h = Hasher()
        h.combine(s.points)
        h.combine(s.axis)
        h.combine(s.side)
        h.combine(s.table.values)
        h.combine(s.rooms)
        h.combine(s.sky)
        s.key = h.finalize()
        return s
    }

    // MARK: - Work

    /// Where the sun stands now; its light is worked out when it has moved
    func setSun(_ direction: Vec3?) {
        if let a = direction, let b = sunDirection, (a - b).length < 0.01 { return }
        if direction == nil, sunDirection == nil { return }
        if queue.first == .sun { at = 0 }
        queue.removeAll { $0 == .sun }
        sunDirection = direction
        guard direction != nil else {
            sunCast = []
            return
        }
        queue.append(.sun)
        total = max(done + queue.reduce(0) { $0 + size($1) }, 1)
    }

    private func size(_ work: Work) -> Int {
        switch work {
        case .shade, .sun: return mesh.count
        case .source(let i): return sources[i].reach.count
        }
    }

    var isDone: Bool { queue.isEmpty }
    var progress: Double { queue.isEmpty ? 1 : min(Double(done) / Double(max(total, 1)), 0.99) }

    /// Works for about this long; 1 when all is worked out
    @discardableResult
    func step(seconds: Double) -> Double {
        let start = Date()
        while let work = queue.first {
            let before = at
            let end = min(at + 400, size(work))
            switch work {
            case .shade: workShade(before, end)
            case .source(let i): workSource(i, before, end)
            case .sun: workSun(before, end)
            }
            done += end - before
            at = end
            if at >= size(work) {
                if case .source(let i) = work { finish(i) }
                if work == .sun { finishSun() }
                if work == .shade { finishShade() }
                queue.removeFirst()
                at = 0
            }
            if Date().timeIntervalSince(start) >= seconds { break }
        }
        if queue.isEmpty {
            done = 0
            total = 1
        }
        return progress
    }

    func finishAll() {
        while !queue.isEmpty { step(seconds: 60) }
    }

    /// Corners and places under furniture get less of the light that comes from everywhere
    private func workShade(_ from: Int, _ to: Int) {
        let far: Float = 0.7
        let n = Self.around.count
        guard from < to else { return }
        for i in from..<to where mesh.room[i] >= 0 && Int(mesh.borrow[i]) == i {
            let nx = mesh.normal[i * 3], ny = mesh.normal[i * 3 + 1], nz = mesh.normal[i * 3 + 2]
            // Two directions square to the surface's
            var ux: Float = 1, uy: Float = 0
            if abs(nz) <= 0.8 {
                let flat = max((nx * nx + ny * ny).squareRoot(), 1e-6)
                ux = -ny / flat
                uy = nx / flat
            }
            let uz: Float = abs(nz) <= 0.8 ? 0 : -nx / nz
            let vx: Float = ny * uz - nz * uy
            let vy: Float = nz * ux - nx * uz
            let vz: Float = nx * uy - ny * ux
            // Turned differently at every point, so that no pattern shows
            let turn = Double(i) * 2.39996323
            let cs = Float(cos(turn)), sn = Float(sin(turn))
            let px = mesh.sample[i * 3], py = mesh.sample[i * 3 + 1], pz = mesh.sample[i * 3 + 2]
            var hits = 0
            for d in Self.around {
                let a: Float = d.0 * cs - d.1 * sn
                let b: Float = d.0 * sn + d.1 * cs
                let dx: Float = ux * a + vx * b + nx * d.2
                let dy: Float = uy * a + vy * b + ny * d.2
                let dz: Float = uz * a + vz * b + nz * d.2
                if rays.blocked(px, py, pz, dx, dy, dz, far) { hits += 1 }
            }
            shade[i] = 1 - 0.8 * Float(hits) / Float(n)
        }
    }

    /// Evens out the grain of `workShade` along each surface
    private func finishShade() {
        let n = mesh.count
        func counts(_ i: Int) -> Bool { mesh.room[i] >= 0 && Int(mesh.borrow[i]) == i }
        for _ in 0..<4 {
            var sum = shade
            var weight = [Float](repeating: 1, count: n)
            func join(_ a: Int, _ b: Int) {
                guard counts(a), counts(b) else { return }
                sum[a] += shade[b]
                sum[b] += shade[a]
                weight[a] += 1
                weight[b] += 1
            }
            for part in mesh.model.parts {
                guard let text = part.info.first(where: { $0.0 == "v0" })?.1, let first = Int(text) else { continue }
                var k = 0
                while k + 2 < part.indices.count {
                    let a = first + part.indices[k], b = first + part.indices[k + 1], c = first + part.indices[k + 2]
                    join(a, b)
                    join(b, c)
                    join(c, a)
                    k += 3
                }
            }
            for i in 0..<n { shade[i] = sum[i] / weight[i] }
        }
    }

    /// Directions over half the world, more of them straight ahead
    private static let around: [(Float, Float, Float)] = (0..<12).map { k in
        let r = ((Double(k) + 0.5) / 12).squareRoot()
        let a = Double(k) * 2.39996323
        return (Float(r * cos(a)), Float(r * sin(a)), Float((1 - r * r).squareRoot()))
    }

    private func workSource(_ i: Int, _ from: Int, _ to: Int) {
        let s = sources[i]
        if from == 0 { prepareBounce(s) }
        guard from < to else { return }
        var out = cast[i]
        cast[i] = []
        for k in from..<to {
            let v = Int(s.reach[k])
            let r = Int(mesh.room[v])
            let back = r >= 0 ? bounce[r] : nil
            let p = v * 3
            out[k] = light(s, back, mesh.sample[p], mesh.sample[p + 1], mesh.sample[p + 2],
                           mesh.normal[p], mesh.normal[p + 1], mesh.normal[p + 2], shade[v])
        }
        cast[i] = out
    }

    /// What the surfaces of the rooms give back of this source's light
    private func prepareBounce(_ s: Source) {
        bounce = [:]
        var landed = 0.0
        var onSpots: [Int: [Double]] = [:]
        for r in s.rooms {
            var list: [Double] = []
            list.reserveCapacity(patches[r].count)
            for p in patches[r] {
                // Over all of the spot, not only its middle: a lamp may hang right under it
                let e = direct(s, Float(p.place.x), Float(p.place.y), Float(p.place.z), Float(p.normal.x), Float(p.normal.y), Float(p.normal.z),
                               wide: Float(p.area / Double.pi))
                list.append(Double(e))
                landed += Double(e) * p.area
            }
            onSpots[r] = list
        }
        // No more light lands than the lamp gives
        let share = landed > 1 ? 1 / landed : 1.0
        for r in s.rooms {
            var b = Bounce()
            var given = 0.0, reflect = 0.0, all = 0.0
            let list = onSpots[r] ?? []
            for (i, p) in patches[r].enumerated() {
                let q = [Float(p.place.x), Float(p.place.y), Float(p.place.z), Float(p.normal.x), Float(p.normal.y), Float(p.normal.z)]
                let back = list[i] * share * p.reflect * p.area
                given += back
                reflect += p.reflect * p.area
                all += p.area
                guard back > 1e-7 else { continue }
                b.spots += q
                b.spots.append(Float(back))
                b.spots.append(Float(p.area))
            }
            if all > 0 {
                let mean = reflect / all
                b.rest = Float(given * mean / (1 - mean) / all)
            }
            bounce[r] = b
        }
    }

    private func finish(_ i: Int) {
        let s = sources[i]
        var out: [Int: [Float]] = [:]
        for r in s.rooms {
            out[r] = desk[r].map { p in light(s, bounce[r], Float(p.x), Float(p.y), Float(p.z), 0, 0, 1, 1) }
        }
        onDesk[i] = out
    }

    private func workSun(_ from: Int, _ to: Int) {
        guard let d = sunDirection, from < to else { return }
        if sunCast.count != mesh.count { sunCast = Array(repeating: 0, count: mesh.count) }
        let dx = Float(d.x), dy = Float(d.y), dz = Float(d.z)
        for i in from..<to where Int(mesh.borrow[i]) == i {
            let facing: Float = mesh.normal[i * 3] * dx + mesh.normal[i * 3 + 1] * dy + mesh.normal[i * 3 + 2] * dz
            if facing <= 0.001 || mesh.room[i] == Int16(RoomMap.wall) {
                sunCast[i] = 0
                continue
            }
            let hidden = rays.blocked(mesh.sample[i * 3], mesh.sample[i * 3 + 1], mesh.sample[i * 3 + 2], dx, dy, dz, 80)
            sunCast[i] = hidden ? 0 : facing
        }
    }

    private func finishSun() {
        guard sunCast.count == mesh.count else { return }
        var given: [Float] = []
        for (r, list) in roomPoints.enumerated() {
            var sum: Float = 0
            for v in list { sum += sunCast[Int(v)] * mesh.area[Int(v)] }
            given.append(sum * 0.45 / Float(max(roomArea[r] * 0.42, 1)))
        }
        sunGiven = given
    }

    // MARK: - Light at a point

    /// Lux from one lumen of a source: straight, and back from the room's surfaces
    private func light(_ s: Source, _ bounce: Bounce?, _ px: Float, _ py: Float, _ pz: Float,
                       _ nx: Float, _ ny: Float, _ nz: Float, _ open: Float) -> Float {
        let e = direct(s, px, py, pz, nx, ny, nz)
        guard let bounce else { return e }
        var soft: Float = 0
        bounce.spots.withUnsafeBufferPointer { q in
            var k = 0
            while k < q.count {
                let lx = q[k] - px, ly = q[k + 1] - py, lz = q[k + 2] - pz
                let here: Float = lx * nx + ly * ny + lz * nz
                if here > 0 {
                    let there: Float = -(lx * q[k + 3] + ly * q[k + 4] + lz * q[k + 5])
                    if there > 0 {
                        let d2: Float = lx * lx + ly * ly + lz * lz
                        let under: Float = d2 * (3.14159265 * d2 + q[k + 7]) + 1e-6
                        soft += q[k + 6] * here * there / under
                    }
                }
                k += 8
            }
        }
        return e + soft * (0.5 + 0.5 * open) + bounce.rest * open
    }

    private func direct(_ s: Source, _ px: Float, _ py: Float, _ pz: Float, _ nx: Float, _ ny: Float, _ nz: Float, wide: Float = 0) -> Float {
        var sum: Float = 0
        let n = s.points.count / 3
        let ax = s.axis[0], ay = s.axis[1], az = s.axis[2]
        for k in 0..<n {
            let lx = s.points[k * 3] - px, ly = s.points[k * 3 + 1] - py, lz = s.points[k * 3 + 2] - pz
            let facing: Float = lx * nx + ly * ny + lz * nz
            if facing <= 0 { continue }
            let d2: Float = lx * lx + ly * ly + lz * lz
            if d2 < 0.0001 { continue }
            let d = d2.squareRoot()
            let inv: Float = 1 / d
            // From the lamp to the point
            let wx = -lx * inv, wy = -ly * inv, wz = -lz * inv
            var along: Float = wx * ax + wy * ay + wz * az
            if along > 1 { along = 1 } else if along < -1 { along = -1 }
            let g = Float(acos(Double(along))) * 28.647889
            let g0 = min(Int(g), LightTable.angleCount - 2)
            let gt = g - Float(g0)
            var candela: Float
            if s.table.planeCount == 1 {
                let a = s.table.values[g0], b = s.table.values[g0 + 1]
                candela = a + (b - a) * gt
            } else {
                let x: Float = wx * s.side[0] + wy * s.side[1] + wz * s.side[2]
                let y: Float = wx * s.across[0] + wy * s.across[1] + wz * s.across[2]
                var c = Float(atan2(Double(y), Double(x))) * 5.7295780
                if c < 0 { c += 36 }
                let c0 = min(Int(c), 35)
                let ct = c - Float(c0)
                let r0 = c0 * LightTable.angleCount, r1 = ((c0 + 1) % 36) * LightTable.angleCount
                let a0 = s.table.values[r0 + g0], a1 = s.table.values[r0 + g0 + 1]
                let b0 = s.table.values[r1 + g0], b1 = s.table.values[r1 + g0 + 1]
                let a = a0 + (a1 - a0) * gt, b = b0 + (b1 - b0) * gt
                candela = a + (b - a) * ct
            }
            if candela < 1e-7 { continue }
            let e: Float = candela * facing * inv / max(d2 + wide, 0.0025)
            if e < 2e-8 { continue }
            if d > 0.06, rays.blocked(px, py, pz, lx * inv, ly * inv, lz * inv, d - 0.04) { continue }
            sum += e
        }
        return sum / Float(max(n, 1))
    }

    // MARK: - Results

    /// Red, green and blue light at every point of the mesh, lux (its luminance is the lux there)
    func colors(_ state: LightingState, design: TradeDesign) -> [Float] {
        let n = mesh.count
        let levels = LightingCircuits.build(design).levels(state, design: design)
        let day = DayLight.at(hour: state.hour, amount: state.daylight, north: plan.north?.unit)
        var out = [Float](repeating: 0, count: n * 3)
        var glow: [(Float, Float, Float)] = Array(repeating: (0, 0, 0), count: mesh.lampIds.count)
        out.withUnsafeMutableBufferPointer { o in
            for (i, s) in sources.enumerated() {
                var r: Float = 0, g: Float = 0, b: Float = 0
                if let id = s.lamp {
                    guard let item = design.item(id), let level = levels[id], level > 0 else { continue }
                    let spec = item.lightSpec
                    let c = spec.rgb
                    let power = spec.lumens * level * min(max(spec.maintenance, 0.1), 1)
                    r = Float(c.r * power)
                    g = Float(c.g * power)
                    b = Float(c.b * power)
                    if let k = mesh.lampIds.firstIndex(of: id) {
                        let shine = 900 + 1600 * min(power / 1500, 1)
                        glow[k] = (Float(c.r * shine), Float(c.g * shine), Float(c.b * shine))
                    }
                } else {
                    let power = day.skyLux * s.sky * 0.6
                    guard power > 0 else { continue }
                    r = Float(day.skyRGB.r * power)
                    g = Float(day.skyRGB.g * power)
                    b = Float(day.skyRGB.b * power)
                }
                let list = s.reach, light = cast[i]
                for k in 0..<min(list.count, light.count) {
                    let v = Int(list[k]) * 3
                    let e = light[k]
                    o[v] += e * r
                    o[v + 1] += e * g
                    o[v + 2] += e * b
                }
            }
            if day.share > 0 {
                let sun: Float = sunCast.count == n && day.sun != nil ? Float(day.sunLux) : 0
                let sr = Float(day.sunRGB.r), sg = Float(day.sunRGB.g), sb = Float(day.sunRGB.b)
                let kr = Float(day.skyRGB.r), kg = Float(day.skyRGB.g), kb = Float(day.skyRGB.b)
                let fill = Float(day.fillLux), sky = Float(day.skyLux)
                for v in 0..<n {
                    let room = Int(mesh.room[v])
                    guard room != RoomMap.wall else { continue }
                    let up = mesh.normal[v * 3 + 2]
                    var soft: Float = fill * (0.75 + 0.25 * up)
                    if room >= 0 { soft *= shade[v] } else { soft += sky * (0.3 + 0.3 * up) }
                    var straight: Float = 0
                    if sun > 0 {
                        straight = sunCast[v] * sun
                        if room >= 0, room < sunGiven.count { straight += sunGiven[room] * sun * shade[v] }
                    }
                    o[v * 3] += soft * kr + straight * sr
                    o[v * 3 + 1] += soft * kg + straight * sg
                    o[v * 3 + 2] += soft * kb + straight * sb
                }
            }
            for v in 0..<n {
                let from = Int(mesh.borrow[v])
                if from != v {
                    o[v * 3] = o[from * 3]
                    o[v * 3 + 1] = o[from * 3 + 1]
                    o[v * 3 + 2] = o[from * 3 + 2]
                }
                let k = Int(mesh.lamp[v])
                if k >= 0 {
                    let g = glow[k]
                    if g.0 + g.1 + g.2 > 0 {
                        o[v * 3] = g.0
                        o[v * 3 + 1] = g.1
                        o[v * 3 + 2] = g.2
                    }
                }
            }
        }
        return out
    }

    /// Where a lamp's light leaves it and which way it points
    struct Beam: Codable, Equatable, Identifiable {
        var id: UUID
        var at: Vec3
        var axis: Vec3
    }

    var beams: [Beam] {
        sources.compactMap { s in
            guard let id = s.lamp, !s.points.isEmpty else { return nil }
            let n = s.points.count / 3
            var at = Vec3(0, 0, 0)
            for k in 0..<n { at = at + Vec3(Double(s.points[k * 3]), Double(s.points[k * 3 + 1]), Double(s.points[k * 3 + 2])) }
            return Beam(id: id, at: at * (1 / Double(n)), axis: Vec3(Double(s.axis[0]), Double(s.axis[1]), Double(s.axis[2])))
        }
    }

    /// A room's light measured 80 cm above its floor
    struct RoomLight: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var area: Double
        var lamps: Int
        /// Lamps that do light (their runs are laid)
        var working: Int
        var watts: Double
        var lumens: Double
        /// Lux with every working lamp fully on
        var average: Double
        var lowest: Double
        var highest: Double
        /// Lux as the switches are now
        var now: Double
        var wanted: Double
        var wattsPerMetre: Double
        /// low, good or high
        var verdict: String

        var verdictTitle: String {
            switch verdict {
            case "low": return tr("Not enough light", "إضاءة غير كافية")
            case "high": return tr("More than needed", "أكثر من المطلوب")
            default: return tr("Good", "مناسبة")
            }
        }
    }

    func report(_ state: LightingState, design: TradeDesign) -> [RoomLight] {
        let circuits = LightingCircuits.build(design)
        let levels = circuits.levels(state, design: design)
        var full = LightingState()
        full.needsRuns = state.needsRuns
        let top = circuits.levels(full, design: design)
        var out: [RoomLight] = []
        for (r, room) in plan.rooms.enumerated() {
            var all = [Float](repeating: 0, count: desk[r].count)
            var now = all
            var lumens = 0.0, watts = 0.0
            var lamps = 0, working = 0
            for (i, s) in sources.enumerated() {
                guard let id = s.lamp, let item = design.item(id) else { continue }
                let spec = item.lightSpec
                let most = top[id] ?? 0
                if item.roomId == room.id || (item.roomId == nil && s.rooms.first == r) {
                    lamps += 1
                    watts += spec.watts
                    if most > 0 {
                        working += 1
                        lumens += spec.lumens * most
                    }
                }
                guard let e = onDesk[i][r], e.count == all.count else { continue }
                let power = spec.lumens * min(max(spec.maintenance, 0.1), 1)
                let a = Float(power * most), b = Float(power * (levels[id] ?? 0))
                for k in e.indices {
                    all[k] += e[k] * a
                    now[k] += e[k] * b
                }
            }
            let average = Self.mean(all)
            let wanted = Self.wanted(room)
            let verdict = average < wanted * 0.75 ? "low" : average > wanted * 2.5 ? "high" : "good"
            out.append(RoomLight(id: room.id, name: room.name, area: room.area, lamps: lamps, working: working, watts: watts, lumens: lumens,
                                 average: average, lowest: Double(all.min() ?? 0), highest: Double(all.max() ?? 0), now: Self.mean(now),
                                 wanted: wanted, wattsPerMetre: room.area > 0 ? watts / room.area : 0, verdict: verdict))
        }
        return out
    }

    private static func mean(_ list: [Float]) -> Double {
        list.isEmpty ? 0 : Double(list.reduce(0, +)) / Double(list.count)
    }

    /// Lux usually wanted in a room, by its use or else its name
    static func wanted(_ room: FloorPlanData.Room) -> Double {
        let text = (String(describing: room.category) + " " + room.name).lowercased()
        func has(_ words: String...) -> Bool {
            words.contains { word in text.contains(word) }
        }
        if has("kitchen", "مطبخ") { return 300 }
        if has("office", "study", "مكتب", "دراسة") { return 400 }
        if has("bath", "toilet", "wc", "حمام", "دورة") { return 200 }
        if has("corridor", "hall", "entrance", "stair", "ممر", "طرقة", "مدخل", "سلم", "درج") { return 100 }
        if has("bed", "نوم") { return 150 }
        if has("store", "storage", "مخزن", "garage", "جراج") { return 100 }
        if has("dining", "سفرة", "طعام") { return 200 }
        return 150
    }
}

// MARK: - For the viewer file

extension LightBaker {
    /// What a page needs to light the model itself, as `colors` does: each source's points and its lux there for one lumen
    struct Baked {
        struct Source {
            /// nil: the sky through a window
            var lamp: UUID?
            var sky: Double
            /// Points in rising order, and the lux at each for one lumen
            var points: [Int32]
            var cast: [Float]
        }
        var sources: [Source]
        var shade: [Float]
    }

    var baked: Baked {
        var out: [Baked.Source] = []
        for (i, s) in sources.enumerated() {
            let light = i < cast.count ? cast[i] : []
            let n = min(s.reach.count, light.count)
            var pairs: [(Int32, Float)] = []
            pairs.reserveCapacity(n)
            for k in 0..<n where light[k] != 0 { pairs.append((s.reach[k], light[k])) }
            pairs.sort { $0.0 < $1.0 }
            out.append(Baked.Source(lamp: s.lamp, sky: s.sky, points: pairs.map { $0.0 }, cast: pairs.map { $0.1 }))
        }
        return Baked(sources: out, shade: shade.count == mesh.count ? shade : Array(repeating: 1, count: mesh.count))
    }

    /// The sun's light as it stands now (`setSun`), once worked out: on each point it reaches, and given to each room
    var bakedSun: (cast: [Float], given: [Float])? {
        guard sunDirection != nil, sunCast.count == mesh.count, queue.isEmpty else { return nil }
        return (sunCast, sunGiven)
    }
}
