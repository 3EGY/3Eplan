import Foundation

/// Turns the light worked out on the model into the colours the screen shows: each surface's own colour under its light,
/// or the lux map.
struct LightPainter {
    struct Look: Equatable {
        /// Brighter or darker than the eye's own choice
        var gain = 1.0
        /// Lux as colours
        var map = false
    }

    private struct Piece {
        var first: Int
        var count: Int
        var red: Float
        var green: Float
        var blue: Float
        /// Counts when the picture's brightness is chosen
        var weighs: Bool
        var lamp: UUID?
    }

    private let pieces: [Piece]

    init(_ mesh: LightMesh, lamps: Set<UUID>) {
        var out: [Piece] = []
        for part in mesh.model.parts {
            var type = ""
            var id = ""
            var first = 0
            for (key, value) in part.info {
                if key == "type" { type = value }
                if key == "id" { id = value }
                if key == "v0" { first = Int(value) ?? 0 }
            }
            var r: Float = 0.8, g: Float = 0.8, b: Float = 0.8
            if mesh.model.materials.indices.contains(part.material) {
                let c = mesh.model.materials[part.material].color
                r = Float(LightSpec.linear(c.r))
                g = Float(LightSpec.linear(c.g))
                b = Float(LightSpec.linear(c.b))
                // Glass gives little light back: it is what is behind it that shows
                if type != "ceiling", mesh.model.materials[part.material].opacity < 0.99 {
                    r *= 0.3
                    g *= 0.3
                    b *= 0.3
                }
            }
            var lamp: UUID?
            if let uuid = UUID(uuidString: id), lamps.contains(uuid) { lamp = uuid }
            out.append(Piece(first: first, count: part.positions.count, red: r, green: g, blue: b,
                             weighs: type == "wall" || type == "floor", lamp: lamp))
        }
        pieces = out
    }

    // MARK: - Lux map

    private static let ramp: [(lux: Float, color: DrawingColor)] = [
        (0, DrawingColor(0.020, 0.020, 0.078)), (25, DrawingColor(0.106, 0.078, 0.400)), (75, DrawingColor(0.043, 0.373, 0.816)),
        (150, DrawingColor(0, 0.702, 0.643)), (300, DrawingColor(0.247, 0.788, 0.290)), (500, DrawingColor(0.949, 0.878, 0.094)),
        (750, DrawingColor(0.961, 0.541, 0.122)), (1200, DrawingColor(0.878, 0.118, 0.118)), (2500, DrawingColor(1, 1, 1)),
    ]

    /// The colours of the lux map, for its legend
    static var legend: [(lux: Int, color: DrawingColor)] { ramp.dropLast().map { (lux: Int($0.lux), color: $0.color) } }

    // MARK: - Colours

    /// Colours of every part, three 32-bit numbers (linear red, green and blue) for each of its points. `lit`: lamps that
    /// shine and their colour.
    func paint(_ lux: [Float], look: Look, lit: [UUID: (Float, Float, Float)]) -> [Data] {
        let k = look.map ? 1 : exposure(lux) * Float(look.gain)
        var out: [Data] = []
        out.reserveCapacity(pieces.count)
        lux.withUnsafeBufferPointer { l in
            for p in pieces {
                var colors = [Float](repeating: 0, count: p.count * 3)
                if (p.first + p.count) * 3 <= l.count {
                    if look.map {
                        mapped(p, l, &colors)
                    } else {
                        let shine = p.lamp.flatMap { lit[$0] } ?? (0, 0, 0)
                        filmed(p, l, k, shine, &colors)
                    }
                }
                out.append(colors.withUnsafeBufferPointer { Data(buffer: $0) })
            }
        }
        return out
    }

    /// The eye opens in the dark, but not all the way: a dim place looks dim, and an unlit one dark
    private func exposure(_ lux: [Float]) -> Float {
        var sum: Float = 0, weight: Float = 0
        for p in pieces where p.weighs {
            var i = p.first
            let end = min(p.first + p.count, lux.count / 3)
            while i < end {
                let y = min(Self.luminance(lux[i * 3], lux[i * 3 + 1], lux[i * 3 + 2]), 2500)
                sum += y * y
                weight += y
                i += 31
            }
        }
        let usual = weight > 0 ? sum / weight : 100
        return 1 / (150 * powf(max(usual, 30) / 150, 0.75))
    }

    private static func luminance(_ r: Float, _ g: Float, _ b: Float) -> Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    private func filmed(_ p: Piece, _ lux: UnsafeBufferPointer<Float>, _ k: Float, _ shine: (Float, Float, Float), _ out: inout [Float]) {
        for i in 0..<p.count {
            let v = (p.first + i) * 3
            let r = (lux[v] * k + shine.0) * p.red
            let g = (lux[v + 1] * k + shine.1) * p.green
            let b = (lux[v + 2] * k + shine.2) * p.blue
            // Film: bright places keep their shape instead of burning out
            let x: Float = Self.curve(0.59719 * r + 0.35458 * g + 0.04823 * b)
            let y: Float = Self.curve(0.07600 * r + 0.90834 * g + 0.01566 * b)
            let z: Float = Self.curve(0.02840 * r + 0.13383 * g + 0.83777 * b)
            let a: Float = 1.60475 * x - 0.53108 * y - 0.07367 * z
            let c: Float = 1.10813 * y - 0.10208 * x - 0.00605 * z
            let d: Float = 1.07602 * z - 0.00327 * x - 0.07276 * y
            out[i * 3] = min(max(a, 0), 1)
            out[i * 3 + 1] = min(max(c, 0), 1)
            out[i * 3 + 2] = min(max(d, 0), 1)
        }
    }

    private static func curve(_ v: Float) -> Float {
        let top: Float = v * (v + 0.0245786) - 0.000090537
        let under: Float = v * (0.983729 * v + 0.4329510) + 0.238081
        return top / under
    }

    private func mapped(_ p: Piece, _ lux: UnsafeBufferPointer<Float>, _ out: inout [Float]) {
        let steps: [(Float, Float, Float, Float)] = Self.ramp.map { step in
            (step.lux, Float(LightSpec.linear(step.color.r)), Float(LightSpec.linear(step.color.g)), Float(LightSpec.linear(step.color.b)))
        }
        for i in 0..<p.count {
            let v = (p.first + i) * 3
            let y = Self.luminance(lux[v], lux[v + 1], lux[v + 2])
            var s = 1
            while s < steps.count - 1 && steps[s].0 < y { s += 1 }
            let a = steps[s - 1], b = steps[s]
            let t = min(max((y - a.0) / (b.0 - a.0), 0), 1)
            out[i * 3] = a.1 + (b.1 - a.1) * t
            out[i * 3 + 1] = a.2 + (b.2 - a.2) * t
            out[i * 3 + 2] = a.3 + (b.3 - a.3) * t
        }
    }
}

// MARK: -

/// Works the light out away from the main thread, in small pieces, and hands over what it has so far. The newest order
/// always wins: while one slides the time of day, those in between are passed over.
final class LightWorker: @unchecked Sendable {
    struct Order {
        var design: TradeDesign
        var state: LightingState
        var look: LightPainter.Look
    }

    /// The mesh to show, when it is a new one
    var onMesh: (LightMesh) -> Void = { _ in }
    /// Where the lamps are and how they point
    var onBeams: ([LightBaker.Beam]) -> Void = { _ in }
    /// Colours of the mesh's parts, the sky behind it, and how far the work is (1: done)
    var onPicture: ([Data], DrawingColor, Double) -> Void = { _, _, _ in }
    var onProgress: (Double) -> Void = { _ in }
    var onReport: ([LightBaker.RoomLight]) -> Void = { _ in }

    private let queue = DispatchQueue(label: "com.essam.3E.plan.lighting", qos: .userInitiated)
    private let lock = NSLock()
    private var turn = 0
    private var baker: LightBaker?
    private var painter: LightPainter?
    private var meshSent = false
    /// New elements to work with, not taken up yet
    private var waiting: Build?

    private struct Build {
        var plan: FloorPlanData
        var photometry: [String: Photometry]
        var points: Int
    }

    private func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        turn += 1
        return turn
    }

    private func isCurrent(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return mine == turn
    }

    /// The elements changed
    func start(_ plan: FloorPlanData, photometry: [String: Photometry], points: Int, order: Order) {
        lock.lock()
        waiting = Build(plan: plan, photometry: photometry, points: points)
        lock.unlock()
        change(order)
    }

    /// Only the switches, the time or the look changed
    func change(_ order: Order) {
        let mine = next()
        queue.async { [self] in
            guard isCurrent(mine) else { return }
            if let build = takeBuild() { make(build, order) }
            guard let b = baker else { return }
            b.setSun(Self.day(order.state, b.plan).sun)
            run(mine, order)
        }
    }

    private func takeBuild() -> Build? {
        lock.lock()
        defer {
            waiting = nil
            lock.unlock()
        }
        return waiting
    }

    private func make(_ build: Build, _ order: Order) {
        let b = LightBaker(plan: build.plan, design: order.design, photometry: build.photometry, points: build.points, reuse: baker)
        baker = b
        if !b.sameMesh || !meshSent {
            meshSent = true
            let lamps = Set(order.design.items.filter(\.isLamp).map(\.id))
            painter = LightPainter(b.mesh, lamps: lamps)
            let mesh = b.mesh
            DispatchQueue.main.async { self.onMesh(mesh) }
        }
        let beams = b.beams
        DispatchQueue.main.async { self.onBeams(beams) }
    }

    func stop() { _ = next() }

    private static func day(_ state: LightingState, _ plan: FloorPlanData) -> DayLight {
        DayLight.at(hour: state.hour, amount: state.daylight, north: plan.north?.unit)
    }

    private func run(_ mine: Int, _ order: Order) {
        guard let b = baker, let painter else { return }
        let sky = Self.day(order.state, b.plan).background
        let lit = Self.lit(order)
        var last = Date.distantPast
        while isCurrent(mine) {
            let progress = b.step(seconds: 0.05)
            let done = b.isDone
            if done || Date().timeIntervalSince(last) > 0.7 {
                let colors = painter.paint(b.colors(order.state, design: order.design), look: order.look, lit: lit)
                last = Date()
                DispatchQueue.main.async { self.onPicture(colors, sky, done ? 1 : progress) }
            } else {
                DispatchQueue.main.async { self.onProgress(progress) }
            }
            if done {
                let rooms = b.report(order.state, design: order.design)
                DispatchQueue.main.async { self.onReport(rooms) }
                return
            }
        }
    }

    /// The fittings of lamps that are on shine themselves
    private static func lit(_ order: Order) -> [UUID: (Float, Float, Float)] {
        let levels = LightingCircuits.build(order.design).levels(order.state, design: order.design)
        var out: [UUID: (Float, Float, Float)] = [:]
        for (id, level) in levels where level > 0 {
            guard let item = order.design.item(id) else { continue }
            let c = item.lightSpec.rgb
            let k = 0.5 + 1.5 * level
            out[id] = (Float(c.r * k), Float(c.g * k), Float(c.b * k))
        }
        return out
    }
}
