import Foundation

/// A plan opened from a DXF, a PDF or an image: lines, polylines, arcs, circles and texts on layers.
/// Coordinates are in drawing units (Y up); `metresPerUnit` turns them into metres once the scale is known
/// (from the DXF units, the printed scale of a PDF, or two points of known distance).
struct CADDrawing: Codable, Equatable, Identifiable {
    enum Source: String, Codable {
        /// AutoCAD DXF
        case dxf
        /// Lines drawn in a PDF
        case pdf
        /// Lines found in the image of a scanned PDF page
        case scan
        /// Lines found in a photo or picture of a plan
        case image
    }

    enum ScaleSource: String, Codable {
        /// The units written in the DXF
        case fileUnits
        /// DXF without units: guessed from the size of the drawing
        case guessed
        /// Printed scale of a PDF (1:100…)
        case paperScale
        /// Two points of known distance
        case calibrated
    }

    struct Layer: Codable, Equatable, Identifiable {
        /// Layer name, as in the file
        var id: String
        /// AutoCAD colour index (7 = black on paper)
        var aci: Int
        var visible: Bool
    }

    enum Kind: String, Codable { case line, polyline, arc, circle, text }

    struct Entity: Codable, Equatable {
        var kind: Kind
        var layer: String
        /// x0, y0, x1, y1… (line: two points, polyline: all its points, text: where it is written)
        var points: [Double]
        var closed: Bool?
        /// Arc and circle: centre x, centre y, radius, start and end angle in degrees, counter-clockwise
        var arc: [Double]?
        var text: String?
        /// Text: height and rotation in degrees
        var size: [Double]?

        static func line(_ a: Vec2, _ b: Vec2, layer: String) -> Entity {
            Entity(kind: .line, layer: layer, points: [a.x, a.y, b.x, b.y])
        }

        static func polyline(_ vertices: [Vec2], closed: Bool, layer: String) -> Entity {
            var flat: [Double] = []
            flat.reserveCapacity(vertices.count * 2)
            for v in vertices {
                flat.append(v.x)
                flat.append(v.y)
            }
            return Entity(kind: .polyline, layer: layer, points: flat, closed: closed ? true : nil)
        }

        static func arc(_ center: Vec2, radius: Double, start: Double, end: Double, layer: String) -> Entity {
            Entity(kind: .arc, layer: layer, points: [], arc: [center.x, center.y, radius, start, end])
        }

        static func circle(_ center: Vec2, radius: Double, layer: String) -> Entity {
            Entity(kind: .circle, layer: layer, points: [], arc: [center.x, center.y, radius, 0, 360])
        }

        static func text(_ value: String, at p: Vec2, height: Double, rotation: Double, layer: String) -> Entity {
            Entity(kind: .text, layer: layer, points: [p.x, p.y], text: value, size: [height, rotation])
        }

        var vertices: [Vec2] {
            var out: [Vec2] = []
            out.reserveCapacity(points.count / 2)
            var i = 0
            while i + 1 < points.count {
                out.append(Vec2(points[i], points[i + 1]))
                i += 2
            }
            return out
        }

        var center: Vec2? { arc.map { Vec2($0[0], $0[1]) } }
        var radius: Double { arc?[2] ?? 0 }
        var textHeight: Double { size?.first ?? 0 }
        var textRotation: Double { (size?.count ?? 0) > 1 ? size![1] : 0 }

        /// Straight pieces: polylines with their closing piece, arcs and circles as short chords
        func segments() -> [(Vec2, Vec2)] {
            switch kind {
            case .line, .polyline:
                let v = vertices
                guard v.count >= 2 else { return [] }
                var out: [(Vec2, Vec2)] = []
                for i in 0..<(v.count - 1) { out.append((v[i], v[i + 1])) }
                if closed == true, v.count > 2 { out.append((v[v.count - 1], v[0])) }
                return out
            case .arc, .circle:
                let pts = arcPoints()
                guard pts.count >= 2 else { return [] }
                var out: [(Vec2, Vec2)] = []
                for i in 0..<(pts.count - 1) { out.append((pts[i], pts[i + 1])) }
                return out
            case .text:
                return []
            }
        }

        /// Points along an arc or a circle, about one every 7.5°
        func arcPoints() -> [Vec2] {
            guard let a = arc, a.count >= 5 else { return [] }
            var start = a[3]
            var end = a[4]
            if kind == .circle {
                start = 0
                end = 360
            }
            var sweep = end - start
            while sweep <= 0 { sweep += 360 }
            if kind == .circle { sweep = 360 }
            let steps = max(4, min(96, Int((sweep / 7.5).rounded(.up))))
            var out: [Vec2] = []
            for k in 0...steps {
                let angle = (start + sweep * Double(k) / Double(steps)) * Double.pi / 180
                out.append(Vec2(a[0] + a[2] * cos(angle), a[1] + a[2] * sin(angle)))
            }
            return out
        }
    }

    var id: UUID
    var name: String
    var source: Source
    /// The file it was opened from, kept in the drawing's folder
    var originalFile: String?
    var createdAt: Date
    var updatedAt: Date
    var metresPerUnit: Double?
    var scaleSource: ScaleSource?
    /// Printed scale of the paper plan (100 for 1:100), when known
    var paperScale: Double?
    var layers: [Layer]
    var entities: [Entity]
    /// e.g. the PDF page it came from
    var detail: String?
    /// Picture under the lines (photo or scanned page): its file in the drawing's folder and where it lies, in drawing
    /// units: x, y (lower left), width, height
    var underlayFile: String?
    var underlayRect: [Double]?
    /// How each layer becomes 3D (by layer name); a layer without an entry is guessed from its name
    var layers3D: [String: Layer3D]?
    /// Stairs of the 3D model (drawing units; heights in metres). nil = found automatically each time.
    var stairs: [Stair]?

    init(id: UUID = UUID(), name: String, source: Source, originalFile: String? = nil, createdAt: Date = Date(),
         metresPerUnit: Double? = nil, scaleSource: ScaleSource? = nil, layers: [Layer], entities: [Entity]) {
        self.id = id
        self.name = name
        self.source = source
        self.originalFile = originalFile
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.metresPerUnit = metresPerUnit
        self.scaleSource = scaleSource
        self.layers = layers
        self.entities = entities
    }

    // MARK: - Measures

    var lineCount: Int { entities.filter { $0.kind != .text }.count }
    var textCount: Int { entities.filter { $0.kind == .text }.count }

    func layer(_ id: String) -> Layer? { layers.first { $0.id == id } }

    var visibleLayerIds: Set<String> { Set(layers.filter(\.visible).map(\.id)) }

    /// Lower left and upper right corners of everything in the drawing (and the picture under it)
    var bounds: (min: Vec2, max: Vec2)? {
        var lo = Vec2(Double.infinity, Double.infinity)
        var hi = Vec2(-Double.infinity, -Double.infinity)
        func add(_ p: Vec2) {
            guard p.x.isFinite, p.y.isFinite else { return }
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        for e in entities {
            switch e.kind {
            case .line, .polyline, .text:
                for v in e.vertices { add(v) }
            case .arc, .circle:
                for v in e.arcPoints() { add(v) }
            }
        }
        if let r = underlayRect, r.count == 4 {
            add(Vec2(r[0], r[1]))
            add(Vec2(r[0] + r[2], r[1] + r[3]))
        }
        guard lo.x <= hi.x, lo.y <= hi.y else { return nil }
        return (lo, hi)
    }

    /// Ends of lines and polyline corners, arc ends and circle centres: where measuring snaps to
    func snapPoints(visibleOnly: Bool = true) -> [Vec2] {
        let visible = visibleLayerIds
        var out: [Vec2] = []
        for e in entities where !visibleOnly || visible.contains(e.layer) {
            switch e.kind {
            case .line, .polyline:
                out += e.vertices
            case .arc:
                let pts = e.arcPoints()
                if let f = pts.first, let l = pts.last { out += [f, l] }
                if let c = e.center { out.append(c) }
            case .circle:
                if let c = e.center { out.append(c) }
            case .text:
                break
            }
        }
        return out
    }

    /// A length in drawing units, in metres (nil while the scale is not known)
    func metres(_ units: Double) -> Double? { metresPerUnit.map { units * $0 } }

    /// "1:100", "mm", "set the scale"…
    var scaleText: String {
        guard let m = metresPerUnit else { return tr("Scale not set", "المقياس غير محدد") }
        if let paper = paperScale, scaleSource == .paperScale { return "1:" + CADDrawing.number(paper) }
        let unit = CADDrawing.unitName(metresPerUnit: m)
        switch scaleSource {
        case .fileUnits: return tr("Units: ", "الوحدات: ") + unit
        case .guessed: return tr("Units (guessed): ", "الوحدات (تقديرية): ") + unit
        case .calibrated: return tr("Scale set by a known distance", "المقياس مضبوط بمسافة معروفة")
        default: return unit
        }
    }

    static func number(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.2f", v)
    }

    static func unitName(metresPerUnit m: Double) -> String {
        let known: [(Double, String)] = [(0.001, "mm"), (0.01, "cm"), (0.1, "dm"), (1, "m"), (0.0254, "inch"), (0.3048, "ft")]
        for (value, name) in known where abs(m - value) < value * 1e-6 { return name }
        return String(format: "%.4g m", m)
    }

    // MARK: - Scale

    /// DXF $INSUNITS → metres per drawing unit
    static func metres(insunits: Int) -> Double? {
        switch insunits {
        case 1: return 0.0254
        case 2: return 0.3048
        case 4: return 0.001
        case 5: return 0.01
        case 6: return 1
        case 7: return 1000
        case 10: return 0.9144
        case 14: return 0.1
        default: return nil
        }
    }

    /// A DXF without units: architectural drawings are usually in millimetres, sometimes centimetres or metres
    static func guessMetresPerUnit(size: Double) -> Double {
        if size > 2000 { return 0.001 }
        if size > 200 { return 0.01 }
        return 1
    }

    /// One PDF point (1/72 inch on paper) in metres, for a plan printed at 1:scale
    static func pdfMetresPerPoint(paperScale: Double) -> Double { 0.0254 / 72 * paperScale }

    mutating func setScale(metresPerUnit m: Double, source: ScaleSource, paperScale: Double? = nil) {
        metresPerUnit = m
        scaleSource = source
        self.paperScale = paperScale
        updatedAt = Date()
    }

    /// Two points `units` apart in the drawing are `metres` apart in reality
    mutating func calibrate(units: Double, metres: Double) {
        guard units > 0, metres > 0 else { return }
        setScale(metresPerUnit: metres / units, source: .calibrated)
    }

    // MARK: - Measuring

    static func length(_ points: [Vec2]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<points.count { total += (points[i] - points[i - 1]).length }
        return total
    }

    /// Area enclosed by the points (shoelace), in square drawing units
    static func area(_ points: [Vec2]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<points.count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// The nearest snap point within `radius` (drawing units)
    static func snap(_ p: Vec2, to candidates: [Vec2], radius: Double) -> Vec2? {
        var best: Vec2?
        var bestDistance = radius
        for c in candidates {
            let d = (c - p).length
            if d <= bestDistance {
                bestDistance = d
                best = c
            }
        }
        return best
    }

    /// AutoCAD colour index → RGB 0…1 on white paper (7 and white become black)
    static func color(aci: Int) -> DrawingColor {
        switch aci {
        case 1: return DrawingColor(0.85, 0.10, 0.10)
        case 2: return DrawingColor(0.75, 0.62, 0.00)
        case 3: return DrawingColor(0.05, 0.60, 0.15)
        case 4: return DrawingColor(0.00, 0.58, 0.65)
        case 5: return DrawingColor(0.10, 0.25, 0.85)
        case 6: return DrawingColor(0.75, 0.10, 0.70)
        case 8: return DrawingColor(0.45, 0.45, 0.45)
        case 9: return DrawingColor(0.65, 0.65, 0.65)
        case 250...255:
            let level = Double(aci - 250) / 5 * 0.7
            return DrawingColor(level, level, level)
        case 10...249:
            let hue = Double((aci - 10) / 10) * 15 / 360
            let shade = (aci % 10) / 2
            let brightness = [0.80, 0.65, 0.50, 0.40, 0.30][min(shade, 4)]
            return hsv(hue, 0.85, brightness)
        default:
            return DrawingColor(0, 0, 0)
        }
    }

    private static func hsv(_ h: Double, _ s: Double, _ v: Double) -> DrawingColor {
        let i = Int(h * 6) % 6
        let f = h * 6 - Double(Int(h * 6))
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return DrawingColor(v, t, p)
        case 1: return DrawingColor(q, v, p)
        case 2: return DrawingColor(p, v, t)
        case 3: return DrawingColor(p, q, v)
        case 4: return DrawingColor(t, p, v)
        default: return DrawingColor(v, p, q)
        }
    }
}
