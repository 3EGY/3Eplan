import Foundation

/// How one layer of a drawing becomes 3D: what it is (walls, columns, doors…) and its sizes in metres
struct Layer3D: Codable, Equatable {
    enum Role: String, Codable, CaseIterable, Identifiable {
        case hidden, lines, walls, columns, doors, windows, furniture, slab

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hidden: return tr("Not in 3D", "لا تظهر في 3D")
            case .lines: return tr("Lines on the floor", "خطوط على الأرض")
            case .walls: return tr("Walls", "حوائط")
            case .columns: return tr("Columns", "أعمدة")
            case .doors: return tr("Doors", "أبواب")
            case .windows: return tr("Windows", "شبابيك")
            case .furniture: return tr("Furniture", "أثاث")
            case .slab: return tr("Floor or slab", "أرضية أو بلاطة")
            }
        }

        var icon: String {
            switch self {
            case .hidden: return "eye.slash"
            case .lines: return "line.diagonal"
            case .walls: return "square.stack.3d.up.fill"
            case .columns: return "building.columns"
            case .doors: return "door.left.hand.open"
            case .windows: return "window.vertical.closed"
            case .furniture: return "sofa"
            case .slab: return "square.3.layers.3d.bottom.filled"
            }
        }

        /// Collection name in exported files
        var english: String {
            switch self {
            case .hidden: return "Hidden"
            case .lines: return "Plan lines"
            case .walls: return "Walls"
            case .columns: return "Columns"
            case .doors: return "Doors"
            case .windows: return "Windows"
            case .furniture: return "Furniture"
            case .slab: return "Slabs"
            }
        }

        var color: DrawingColor {
            switch self {
            case .hidden, .lines: return DrawingColor(0.25, 0.25, 0.25)
            case .walls: return DrawingColor(0.92, 0.92, 0.90)
            case .columns: return DrawingColor(0.76, 0.76, 0.80)
            case .doors: return DrawingColor(0.62, 0.43, 0.26)
            case .windows: return DrawingColor(0.55, 0.75, 0.92)
            case .furniture: return DrawingColor(0.35, 0.60, 0.50)
            case .slab: return DrawingColor(0.80, 0.78, 0.74)
            }
        }

        /// Uses height (everything pushed up) and base
        var isExtruded: Bool { self == .walls || self == .columns || self == .doors || self == .windows || self == .furniture }
    }

    var role: Role
    /// Height of what is pushed up (metres)
    var height: Double
    /// Walls, doors and windows: across each line. Lines: their width. Slab: its thickness.
    var thickness: Double
    /// Height of the bottom above the floor (a window's sill); for a slab, the level of its top
    var base: Double
    /// r, g, b (0…1); nil = the role's colour (lines: the layer's own colour)
    var color: [Double]?
    /// Closed shapes and circles become solid blocks instead of walls along their edges
    var solid: Bool
    /// Walls: two parallel lines up to this far apart (metres) are filled as one solid wall; 0 = off
    var pairGap: Double

    init(role: Role, height: Double, thickness: Double, base: Double, color: [Double]? = nil, solid: Bool, pairGap: Double = 0) {
        self.role = role
        self.height = height
        self.thickness = thickness
        self.base = base
        self.color = color
        self.solid = solid
        self.pairGap = pairGap
    }

    private enum CodingKeys: String, CodingKey { case role, height, thickness, base, color, solid, pairGap }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let role = (try? c.decode(Role.self, forKey: .role)) ?? .lines
        let standard = Layer3D.standard(role)
        self.role = role
        height = (try? c.decode(Double.self, forKey: .height)) ?? standard.height
        thickness = (try? c.decode(Double.self, forKey: .thickness)) ?? standard.thickness
        base = (try? c.decode(Double.self, forKey: .base)) ?? standard.base
        color = try? c.decode([Double].self, forKey: .color)
        solid = (try? c.decode(Bool.self, forKey: .solid)) ?? standard.solid
        pairGap = (try? c.decode(Double.self, forKey: .pairGap)) ?? standard.pairGap
    }

    /// Usual sizes for each role
    static func standard(_ role: Role) -> Layer3D {
        switch role {
        case .hidden: return Layer3D(role: role, height: 0, thickness: 0.02, base: 0, solid: false)
        case .lines: return Layer3D(role: role, height: 0, thickness: 0.02, base: 0, solid: false)
        case .walls: return Layer3D(role: role, height: 3.0, thickness: 0.05, base: 0, solid: false, pairGap: 0.45)
        case .columns: return Layer3D(role: role, height: 3.0, thickness: 0.3, base: 0, solid: true)
        case .doors: return Layer3D(role: role, height: 2.1, thickness: 0.05, base: 0, solid: false)
        case .windows: return Layer3D(role: role, height: 1.2, thickness: 0.05, base: 0.9, solid: false)
        case .furniture: return Layer3D(role: role, height: 0.8, thickness: 0.05, base: 0, solid: true)
        case .slab: return Layer3D(role: role, height: 0, thickness: 0.15, base: 0, solid: true)
        }
    }

    /// What a layer most likely holds, from its name (English AutoCAD habits and Arabic names)
    static func guess(_ name: String) -> Role {
        let upper = name.uppercased()
        let tokens: [String] = upper.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        // Long words may sit inside a name (A-WALL-EXT); short ones must be a word of their own (WIN, COL, not DRAWING)
        func has(_ words: [String]) -> Bool {
            words.contains { w in
                if w.count > 3 { return upper.contains(w) }
                return tokens.contains { t in
                    t == w || t == w + "S" || (t.hasPrefix(w) && t.dropFirst(w.count).allSatisfy { $0.isNumber })
                }
            }
        }
        if has(["DIM", "TEXT", "HATCH", "PATT", "ANNO", "AXIS", "GRID", "TITLE", "DEFPOINTS", "VPORT", "VIEWPORT", "SYMB",
                "أبعاد", "ابعاد", "نص", "تهشير", "محاور", "محور"]) { return .hidden }
        if has(["WINDOW", "WIN", "GLAZ", "شباك", "شبابيك", "نافذة", "نوافذ"]) { return .windows }
        if has(["DOOR", "باب", "ابواب", "أبواب"]) { return .doors }
        if has(["COLUMN", "COL", "عمود", "اعمدة", "أعمدة"]) { return .columns }
        if has(["FURN", "اثاث", "أثاث", "فرش"]) { return .furniture }
        if has(["SLAB", "FLOOR", "ROOF", "بلاطة", "سقف", "ارضية", "أرضية"]) { return .slab }
        if has(["WALL", "MUR", "LINES", "جدار", "جدران", "حائط", "حوائط", "حيط"]) { return .walls }
        return .lines
    }

    func displayColor(layerACI: Int) -> DrawingColor {
        if let c = color, c.count >= 3 { return DrawingColor(c[0], c[1], c[2]) }
        return role == .lines ? CADDrawing.color(aci: layerACI) : role.color
    }

    var opacity: Double { role == .windows ? 0.45 : 1 }
}

extension CADDrawing {
    /// The 3D settings of a layer: the saved ones, or a guess from its name
    func settings3D(_ layer: String) -> Layer3D {
        layers3D?[layer] ?? Layer3D.standard(Layer3D.guess(layer))
    }
}

/// A drawing as 3D: each visible layer is pushed up, filled or laid on the floor according to its settings
enum Drawing3D {
    typealias Segment = (Vec2, Vec2)

    /// Metres per drawing unit: the drawing's own scale, or a guess from its kind and size
    static func scale(_ drawing: CADDrawing) -> (metresPerUnit: Double, guessed: Bool) {
        if let m = drawing.metresPerUnit, m > 0 { return (m, false) }
        if drawing.source == .image || drawing.source == .scan { return (0.01, true) }
        guard let b = drawing.bounds else { return (0.001, true) }
        let diagonal = (b.max - b.min).length
        if diagonal > 2000 { return (0.001, true) }
        if diagonal > 200 { return (0.01, true) }
        return (1, true)
    }

    static func model(_ drawing: CADDrawing) -> Model3D {
        let (mpu, guessed) = scale(drawing)
        let origin = drawing.bounds?.min ?? Vec2(0, 0)
        func m(_ p: Vec2) -> Vec2 { Vec2((p.x - origin.x) * mpu, (p.y - origin.y) * mpu) }

        var byLayer: [String: [CADDrawing.Entity]] = [:]
        for e in drawing.entities where e.kind != .text {
            byLayer[e.layer, default: []].append(e)
        }
        var model = Model3D(name: drawing.name)
        for layer in drawing.layers where layer.visible {
            let s = drawing.settings3D(layer.id)
            guard s.role != .hidden, let entities = byLayer[layer.id], !entities.isEmpty else { continue }
            let mat = model.material("L_" + layer.id, s.displayColor(layerACI: layer.aci), opacity: s.opacity)
            var info: [(String, String)] = [("layer", layer.id), ("role", s.role.rawValue), ("entities", "\(entities.count)")]
            if s.role.isExtruded {
                info += [("height_m", CADDrawing.number(s.height)), ("base_m", CADDrawing.number(s.base)),
                         ("thickness_m", CADDrawing.number(s.thickness))]
            } else if s.role == .slab {
                info += [("top_level_m", CADDrawing.number(s.base)), ("thickness_m", CADDrawing.number(s.thickness))]
            }
            var part = Model3D.Part(name: layer.id, group: s.role.english, material: mat, info: info)
            build(&part, entities, s, m)
            model.add(part)
        }
        model.info = [("drawing", drawing.name), ("units", "metres"),
                      ("metres_per_drawing_unit", CADDrawing.number(mpu) + (guessed ? " (guessed)" : "")),
                      ("origin_in_drawing_units", "\(CADDrawing.number(origin.x)), \(CADDrawing.number(origin.y))")]
        return model
    }

    /// Closed outline of an entity (closed polyline or circle), in drawing units
    static func outline(_ e: CADDrawing.Entity) -> [Vec2]? {
        switch e.kind {
        case .circle:
            var pts = e.arcPoints()
            if pts.count > 3 { pts.removeLast() }
            return pts.count >= 3 ? pts : nil
        case .polyline:
            let v = e.vertices
            guard v.count >= 3 else { return nil }
            if e.closed == true { return v }
            if let f = v.first, let l = v.last, (f - l).length < 1e-9, v.count >= 4 { return Array(v.dropLast()) }
            return nil
        default:
            return nil
        }
    }

    private static func build(_ part: inout Model3D.Part, _ entities: [CADDrawing.Entity], _ s: Layer3D, _ m: (Vec2) -> Vec2) {
        switch s.role {
        case .hidden:
            return
        case .lines:
            for e in entities {
                for (a, b) in e.segments() { part.addStrip(m(a), m(b), width: max(s.thickness, 0.002), z: s.base + 0.002) }
            }
        case .slab:
            for e in entities {
                guard let poly = outline(e) else { continue }
                part.addPrism(poly.map(m), z0: s.base - max(s.thickness, 0.01), z1: s.base)
            }
        case .walls, .columns, .doors, .windows, .furniture:
            let z0 = s.base
            let z1 = s.base + max(s.height, 0.01)
            var segments: [Segment] = []
            for e in entities {
                if let poly = outline(e) {
                    let pts = poly.map(m)
                    if s.solid {
                        part.addPrism(pts, z0: z0, z1: z1)
                    } else {
                        for i in pts.indices { segments.append((pts[i], pts[(i + 1) % pts.count])) }
                    }
                    continue
                }
                // Door swings and window arcs are plan symbols, not things to raise
                if e.kind == .arc && (s.role == .doors || s.role == .windows) { continue }
                for (a, b) in e.segments() { segments.append((m(a), m(b))) }
            }
            let thickness = max(s.thickness, 0.005)
            if s.role == .walls && s.pairGap > 0 {
                let paired = pairWalls(segments, minGap: 0.03, maxGap: s.pairGap, minOverlap: 0.05)
                for w in paired.walls { part.addBeam(w.0, w.1, thickness: w.2, z0: z0, z1: z1) }
                for (a, b) in paired.single { part.addBeam(a, b, thickness: thickness, z0: z0, z1: z1, extend: thickness / 2) }
            } else {
                for (a, b) in segments { part.addBeam(a, b, thickness: thickness, z0: z0, z1: z1, extend: thickness / 2) }
            }
        }
    }

    // MARK: - Double wall lines

    /// The parts of `span` not inside any of `covered`
    static func subtract(_ span: (Double, Double), _ covered: [(Double, Double)]) -> [(Double, Double)] {
        var pieces: [(Double, Double)] = span.1 > span.0 ? [span] : []
        for c in covered {
            var next: [(Double, Double)] = []
            for p in pieces {
                if c.1 <= p.0 || c.0 >= p.1 {
                    next.append(p)
                    continue
                }
                if c.0 > p.0 { next.append((p.0, c.0)) }
                if c.1 < p.1 { next.append((c.1, p.1)) }
            }
            pieces = next
        }
        return pieces.filter { $0.1 - $0.0 > 1e-6 }
    }

    /// Walls drawn as two parallel lines: where two lines run side by side between `minGap` and `maxGap` apart, the space
    /// between them becomes one solid wall (centre line and thickness). Nearest pairs are filled first and each part of a
    /// line is used once. What is left are single lines.
    static func pairWalls(_ segments: [Segment], minGap: Double, maxGap: Double, minOverlap: Double)
        -> (walls: [(Vec2, Vec2, Double)], single: [Segment]) {
        let n = segments.count
        var lengths: [Double] = []
        var dirs: [Vec2] = []
        lengths.reserveCapacity(n)
        dirs.reserveCapacity(n)
        for s in segments {
            let d = s.1 - s.0
            lengths.append(d.length)
            dirs.append(d.normalized)
        }
        var covered: [[(Double, Double)]] = Array(repeating: [], count: n)
        var walls: [(Vec2, Vec2, Double)] = []

        if n > 1 && n <= 6000 && maxGap > minGap {
            var candidates: [(i: Int, j: Int, gap: Double)] = []
            for i in 0..<(n - 1) where lengths[i] >= minOverlap {
                let ai = segments[i].0
                let ui = dirs[i]
                let normal = ui.perpendicular
                for j in (i + 1)..<n where lengths[j] >= minOverlap {
                    let uj = dirs[j]
                    let sine = abs(ui.x * uj.y - ui.y * uj.x)
                    guard sine < 0.035 else { continue }
                    let mid = (segments[j].0 + segments[j].1) * 0.5
                    let gap = abs((mid - ai).dot(normal))
                    guard gap >= minGap, gap <= maxGap else { continue }
                    let t0 = (segments[j].0 - ai).dot(ui)
                    let t1 = (segments[j].1 - ai).dot(ui)
                    let lo = max(0, min(t0, t1))
                    let hi = min(lengths[i], max(t0, t1))
                    guard hi - lo >= minOverlap else { continue }
                    candidates.append((i, j, gap))
                }
            }
            candidates.sort { $0.gap < $1.gap }
            for c in candidates {
                let ai = segments[c.i].0
                let ui = dirs[c.i]
                let aj = segments[c.j].0
                let uj = dirs[c.j]
                let normal = ui.perpendicular
                let midJ = (segments[c.j].0 + segments[c.j].1) * 0.5
                let side: Double = (midJ - ai).dot(normal) >= 0 ? 1 : -1
                let offset = normal * (side * c.gap / 2)
                let t0 = (segments[c.j].0 - ai).dot(ui)
                let t1 = (segments[c.j].1 - ai).dot(ui)
                let span = (max(0, min(t0, t1)), min(lengths[c.i], max(t0, t1)))
                for piece in subtract(span, covered[c.i]) {
                    let s0 = (ai + ui * piece.0 - aj).dot(uj)
                    let s1 = (ai + ui * piece.1 - aj).dot(uj)
                    let jSpan = (max(0, min(s0, s1)), min(lengths[c.j], max(s0, s1)))
                    for jPiece in subtract(jSpan, covered[c.j]) where jPiece.1 - jPiece.0 >= minOverlap {
                        let r0 = (aj + uj * jPiece.0 - ai).dot(ui)
                        let r1 = (aj + uj * jPiece.1 - ai).dot(ui)
                        let iPiece = (min(r0, r1), max(r0, r1))
                        covered[c.i].append(iPiece)
                        covered[c.j].append(jPiece)
                        walls.append((ai + ui * iPiece.0 + offset, ai + ui * iPiece.1 + offset, c.gap))
                    }
                }
            }
        }

        var single: [Segment] = []
        for i in 0..<n {
            for piece in subtract((0, lengths[i]), covered[i]) where piece.1 - piece.0 > 1e-4 {
                single.append((segments[i].0 + dirs[i] * piece.0, segments[i].0 + dirs[i] * piece.1))
            }
        }
        return (walls, single)
    }
}
