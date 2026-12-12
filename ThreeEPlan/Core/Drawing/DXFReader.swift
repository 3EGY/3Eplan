import Foundation

/// Reads ASCII DXF files from any AutoCAD version: layers, lines, polylines (with arcs), arcs, circles, ellipses,
/// splines, texts, blocks (inserted with their position, scale and rotation) and dimensions.
enum DXFReader {
    enum ReadError: LocalizedError, Equatable {
        case binary
        case notDXF
        case empty

        var errorDescription: String? {
            switch self {
            case .binary:
                return tr("This is a binary DXF. Save it from AutoCAD as an ASCII DXF and try again.",
                          "هذا ملف DXF ثنائي. احفظه من أوتوكاد بصيغة DXF نصية (ASCII) ثم جرّب مرة أخرى.")
            case .notDXF: return tr("This file is not a DXF drawing", "هذا الملف ليس رسمًا بصيغة DXF")
            case .empty: return tr("The drawing has no lines that can be shown", "لا يحتوي الرسم على خطوط يمكن عرضها")
            }
        }
    }

    struct Group {
        var code: Int
        var value: String
    }

    struct Record {
        var type: String
        var groups: [Group]

        func string(_ code: Int) -> String? { groups.first { $0.code == code }?.value }

        func double(_ code: Int) -> Double? {
            string(code).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }

        func int(_ code: Int) -> Int? {
            string(code).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }

        func point(_ code: Int) -> Vec2 { Vec2(double(code) ?? 0, double(code + 10) ?? 0) }
    }

    struct Block {
        var base: Vec2
        var records: [Record]
    }

    /// Most entities a drawing keeps; beyond this the rest is left out so the phone stays responsive
    static let entityLimit = 300_000

    static func read(_ data: Data, name: String) throws -> CADDrawing {
        if data.starts(with: Data("AutoCAD Binary DXF".utf8)) { throw ReadError.binary }
        return try read(text: decode(data), name: name)
    }

    /// UTF-8 (AutoCAD 2007 and later); older files are in the drawing's code page (Arabic or Western)
    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        let head = String(decoding: data.prefix(40_000), as: UTF8.self)
        if head.contains("ANSI_1256") { return singleByte(data, table: cp1256) }
        var scalars = String.UnicodeScalarView()
        for byte in data { scalars.append(Unicode.Scalar(byte)) }
        return String(scalars)
    }

    static func read(text: String, name: String) throws -> CADDrawing {
        let records = parse(text)
        guard records.contains(where: { $0.type == "SECTION" || $0.type == "EOF" }) else { throw ReadError.notDXF }

        var section = ""
        var insunits: Int?
        var layerOrder: [String] = []
        var layerInfo: [String: (aci: Int, visible: Bool)] = [:]
        var blocks: [String: Block] = [:]
        var blockName: String?
        var blockBase = Vec2(0, 0)
        var blockRecords: [Record] = []
        var entities: [Record] = []

        for record in records {
            if record.type == "SECTION" {
                section = record.string(2)?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
                if section == "HEADER" { insunits = headerInt(record, "$INSUNITS") }
                continue
            }
            if record.type == "ENDSEC" {
                section = ""
                continue
            }
            switch section {
            case "TABLES":
                if record.type == "LAYER", let layerName = record.string(2)?.trimmingCharacters(in: .whitespaces) {
                    let color = record.int(62) ?? 7
                    let frozen = (record.int(70) ?? 0) & 1 == 1
                    if layerInfo[layerName] == nil { layerOrder.append(layerName) }
                    layerInfo[layerName] = (abs(color) == 0 ? 7 : abs(color), color >= 0 && !frozen)
                }
            case "BLOCKS":
                if record.type == "BLOCK" {
                    blockName = record.string(2)?.trimmingCharacters(in: .whitespaces).uppercased()
                    blockBase = record.point(10)
                    blockRecords = []
                } else if record.type == "ENDBLK" {
                    if let blockName { blocks[blockName] = Block(base: blockBase, records: blockRecords) }
                    blockName = nil
                } else if blockName != nil {
                    blockRecords.append(record)
                }
            case "ENTITIES":
                entities.append(record)
            default:
                break
            }
        }

        var converter = Converter(blocks: blocks)
        converter.convert(entities, transform: Affine2.identity, parentLayer: nil, depth: 0)
        let out = converter.out
        guard !out.isEmpty else { throw ReadError.empty }

        // Layers: those of the table that are used, in their order, then any used but not declared
        let used = Set(out.map(\.layer))
        var layers: [CADDrawing.Layer] = []
        for layerName in layerOrder where used.contains(layerName) {
            let info = layerInfo[layerName] ?? (7, true)
            layers.append(CADDrawing.Layer(id: layerName, aci: info.aci, visible: info.visible))
        }
        let declared = Set(layers.map(\.id))
        for layerName in used.sorted() where !declared.contains(layerName) {
            layers.append(CADDrawing.Layer(id: layerName, aci: 7, visible: true))
        }

        var drawing = CADDrawing(name: name, source: .dxf, layers: layers, entities: out)
        if let units = insunits, let m = CADDrawing.metres(insunits: units) {
            drawing.setScale(metresPerUnit: m, source: .fileUnits)
        } else if let b = drawing.bounds {
            let size = max(b.max.x - b.min.x, b.max.y - b.min.y)
            drawing.setScale(metresPerUnit: CADDrawing.guessMetresPerUnit(size: size), source: .guessed)
        }
        drawing.updatedAt = drawing.createdAt
        return drawing
    }

    // MARK: - Group codes

    /// Group code / value pairs, gathered into records that each start with a code 0
    static func parse(_ text: String) -> [Record] {
        var lines: [String] = []
        let bytes = Array(text.utf8)
        let separator: UInt8 = bytes.contains(10) ? 10 : 13
        var start = 0
        var i = 0
        while i <= bytes.count {
            if i == bytes.count || bytes[i] == separator {
                var end = i
                if end > start, bytes[end - 1] == 13 { end -= 1 }
                lines.append(String(decoding: bytes[start..<end], as: UTF8.self))
                start = i + 1
            }
            i += 1
        }

        var records: [Record] = []
        var k = 0
        while k + 1 < lines.count {
            guard let code = Int(lines[k].trimmingCharacters(in: .whitespaces)) else {
                k += 1
                continue
            }
            let value = lines[k + 1]
            k += 2
            if code == 0 {
                records.append(Record(type: value.trimmingCharacters(in: .whitespaces), groups: []))
            } else if !records.isEmpty {
                records[records.count - 1].groups.append(Group(code: code, value: value))
            }
        }
        return records
    }

    private static func headerInt(_ record: Record, _ variable: String) -> Int? {
        guard let index = record.groups.firstIndex(where: { $0.code == 9 && $0.value.trimmingCharacters(in: .whitespaces) == variable })
        else { return nil }
        for group in record.groups[(index + 1)...] {
            if group.code == 9 { return nil }
            if group.code == 70 { return Int(group.value.trimmingCharacters(in: .whitespaces)) }
        }
        return nil
    }

    // MARK: - Text

    /// Unicode escapes (\U+0627), AutoCAD symbols (%%c, %%d, %%p) and, in MTEXT, the formatting codes
    static func cleanText(_ value: String, mtext: Bool) -> String {
        let chars = Array(value)
        var out = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "U" || next == "u", i + 6 < chars.count, chars[i + 2] == "+",
                   let code = UInt32(String(chars[(i + 3)...(i + 6)]), radix: 16), let scalar = Unicode.Scalar(code) {
                    out.append(Character(scalar))
                    i += 7
                    continue
                }
                if mtext {
                    switch next {
                    case "P", "X", "~":
                        out.append(" ")
                        i += 2
                        continue
                    case "\\", "{", "}":
                        out.append(next)
                        i += 2
                        continue
                    case "L", "l", "O", "o", "K", "k":
                        i += 2
                        continue
                    case "S":
                        i += 2
                        while i < chars.count, chars[i] != ";" {
                            out.append(chars[i] == "^" || chars[i] == "#" ? "/" : chars[i])
                            i += 1
                        }
                        i += 1
                        continue
                    case "A", "C", "c", "F", "f", "H", "h", "Q", "q", "T", "t", "W", "w", "p":
                        i += 2
                        while i < chars.count, chars[i] != ";" { i += 1 }
                        i += 1
                        continue
                    default:
                        break
                    }
                }
            }
            if mtext, ch == "{" || ch == "}" {
                i += 1
                continue
            }
            out.append(ch)
            i += 1
        }
        let symbols: [(String, String)] = [("%%c", "Ø"), ("%%C", "Ø"), ("%%d", "°"), ("%%D", "°"), ("%%p", "±"), ("%%P", "±"),
                                           ("%%u", ""), ("%%U", ""), ("%%o", ""), ("%%O", ""), ("%%%", "%")]
        for (code, symbol) in symbols { out = out.replacingOccurrences(of: code, with: symbol) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func singleByte(_ data: Data, table: [UInt32]) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in data {
            if byte < 0x80 {
                scalars.append(Unicode.Scalar(byte))
            } else if let scalar = Unicode.Scalar(table[Int(byte) - 0x80]) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Windows Arabic (code page 1256), bytes 0x80…0xFF
    static let cp1256: [UInt32] = [
        0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0679, 0x2039, 0x0152,
        0x0686, 0x0698, 0x0688, 0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x06A9, 0x2122,
        0x0691, 0x203A, 0x0153, 0x200C, 0x200D, 0x06BA, 0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6,
        0x00A7, 0x00A8, 0x00A9, 0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF, 0x00B0, 0x00B1, 0x00B2, 0x00B3,
        0x00B4, 0x00B5, 0x00B6, 0x00B7, 0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F, 0x06C1,
        0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627, 0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D,
        0x062E, 0x062F, 0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7, 0x0637, 0x0638, 0x0639,
        0x063A, 0x0640, 0x0641, 0x0642, 0x0643, 0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7,
        0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF, 0x064B, 0x064C, 0x064D, 0x064E, 0x00F4,
        0x064F, 0x0650, 0x00F7, 0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2,
    ]
}

/// 2D affine transform: x' = a·x + c·y + tx, y' = b·x + d·y + ty
struct Affine2: Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0

    static let identity = Affine2()

    func apply(_ p: Vec2) -> Vec2 {
        let x = a * p.x + c * p.y + tx
        let y = b * p.x + d * p.y + ty
        return Vec2(x, y)
    }

    /// `inner` first, then this one
    func concatenating(_ inner: Affine2) -> Affine2 {
        var r = Affine2()
        r.a = a * inner.a + c * inner.b
        r.b = b * inner.a + d * inner.b
        r.c = a * inner.c + c * inner.d
        r.d = b * inner.c + d * inner.d
        r.tx = a * inner.tx + c * inner.ty + tx
        r.ty = b * inner.tx + d * inner.ty + ty
        return r
    }

    var determinant: Double { a * d - b * c }
    /// Uniform scale of a rotation and scale (no stretch, no mirror)
    var uniformScale: Double { (a * a + b * b).squareRoot() }
    var rotationDegrees: Double { atan2(b, a) * 180 / Double.pi }

    var isSimilarity: Bool {
        let s = uniformScale
        guard s > 0, determinant > 0 else { return false }
        return abs(a - d) < s * 1e-6 && abs(b + c) < s * 1e-6
    }

    /// A block inserted at `p`, scaled, rotated (degrees) about its base point
    static func insert(at p: Vec2, sx: Double, sy: Double, degrees: Double, base: Vec2) -> Affine2 {
        let r = degrees * Double.pi / 180
        let cs = cos(r)
        let sn = sin(r)
        var m = Affine2(a: cs * sx, b: sn * sx, c: -sn * sy, d: cs * sy, tx: 0, ty: 0)
        let shifted = m.apply(base)
        m.tx = p.x - shifted.x
        m.ty = p.y - shifted.y
        return m
    }

    /// Entities drawn with their extrusion pointing down are mirrored in X
    static let flipX = Affine2(a: -1, b: 0, c: 0, d: 1, tx: 0, ty: 0)
}

/// Turns DXF records into drawing entities, expanding blocks
private struct Converter {
    let blocks: [String: DXFReader.Block]
    var out: [CADDrawing.Entity] = []

    init(blocks: [String: DXFReader.Block]) {
        self.blocks = blocks
    }

    private var full: Bool { out.count >= DXFReader.entityLimit }

    mutating func convert(_ records: [DXFReader.Record], transform t: Affine2, parentLayer: String?, depth: Int) {
        var i = 0
        while i < records.count, !full {
            let r = records[i]
            i += 1
            var layer = r.string(8)?.trimmingCharacters(in: .whitespaces) ?? "0"
            if layer == "0" || layer.isEmpty, let parentLayer { layer = parentLayer }
            let downward = (r.double(230) ?? 1) < 0
            let ocs = downward ? t.concatenating(Affine2.flipX) : t

            switch r.type {
            case "LINE":
                out.append(.line(t.apply(r.point(10)), t.apply(r.point(11)), layer: layer))
            case "LWPOLYLINE":
                var vertices: [Vec2] = []
                var bulges: [Double] = []
                var x = 0.0
                for g in r.groups {
                    let v = Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0
                    switch g.code {
                    case 10: x = v
                    case 20:
                        vertices.append(Vec2(x, v))
                        bulges.append(0)
                    case 42: if !bulges.isEmpty { bulges[bulges.count - 1] = v }
                    default: break
                    }
                }
                let closed = (r.int(70) ?? 0) & 1 == 1
                addPolyline(vertices, bulges: bulges, closed: closed, transform: ocs, layer: layer)
            case "POLYLINE":
                let flags = r.int(70) ?? 0
                var vertices: [Vec2] = []
                var bulges: [Double] = []
                while i < records.count, records[i].type == "VERTEX" {
                    let v = records[i]
                    if (v.int(70) ?? 0) & 128 == 0 {
                        vertices.append(v.point(10))
                        bulges.append(v.double(42) ?? 0)
                    }
                    i += 1
                }
                if i < records.count, records[i].type == "SEQEND" { i += 1 }
                if flags & (16 | 64) == 0 {
                    addPolyline(vertices, bulges: bulges, closed: flags & 1 == 1, transform: flags & 8 != 0 ? t : ocs, layer: layer)
                }
            case "ARC":
                addArc(center: r.point(10), radius: r.double(40) ?? 0, start: r.double(50) ?? 0, end: r.double(51) ?? 360,
                       circle: false, transform: ocs, layer: layer)
            case "CIRCLE":
                addArc(center: r.point(10), radius: r.double(40) ?? 0, start: 0, end: 360, circle: true, transform: ocs, layer: layer)
            case "ELLIPSE":
                addEllipse(r, transform: t, layer: layer)
            case "SPLINE":
                addSpline(r, transform: t, layer: layer)
            case "LEADER":
                var vertices: [Vec2] = []
                var x = 0.0
                for g in r.groups {
                    if g.code == 10 { x = Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0 }
                    if g.code == 20 { vertices.append(Vec2(x, Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0)) }
                }
                if vertices.count >= 2 { out.append(.polyline(vertices.map { t.apply($0) }, closed: false, layer: layer)) }
            case "SOLID", "TRACE":
                let corners = [r.point(10), r.point(11), r.point(13), r.point(12)].map { ocs.apply($0) }
                out.append(.polyline(corners, closed: true, layer: layer))
            case "TEXT", "ATTRIB":
                if r.type == "ATTRIB", (r.int(70) ?? 0) & 1 == 1 { continue }
                let aligned = (r.int(72) ?? 0) != 0 || (r.int(73) ?? 0) != 0
                let at = aligned && r.double(11) != nil ? r.point(11) : r.point(10)
                addText(DXFReader.cleanText(r.string(1) ?? "", mtext: false), at: at, height: r.double(40) ?? 1,
                        rotation: r.double(50) ?? 0, transform: ocs, layer: layer)
            case "MTEXT":
                var value = ""
                for g in r.groups where g.code == 3 { value += g.value }
                value += r.string(1) ?? ""
                var rotation = (r.double(50) ?? 0) * 180 / Double.pi
                if let dx = r.double(11) { rotation = atan2(r.double(21) ?? 0, dx) * 180 / Double.pi }
                addText(DXFReader.cleanText(value, mtext: true), at: r.point(10), height: r.double(40) ?? 1,
                        rotation: rotation, transform: t, layer: layer)
            case "INSERT":
                guard depth < 8, let name = r.string(2)?.trimmingCharacters(in: .whitespaces).uppercased(),
                      let block = blocks[name] else { continue }
                let columns = max(1, min(r.int(70) ?? 1, 50))
                let rows = max(1, min(r.int(71) ?? 1, 50))
                let columnSpacing = r.double(44) ?? 0
                let rowSpacing = r.double(45) ?? 0
                let rotation = r.double(50) ?? 0
                let rad = rotation * Double.pi / 180
                for row in 0..<rows {
                    for column in 0..<columns {
                        let dx = Double(column) * columnSpacing
                        let dy = Double(row) * rowSpacing
                        let offset = Vec2(dx * cos(rad) - dy * sin(rad), dx * sin(rad) + dy * cos(rad))
                        let local = Affine2.insert(at: r.point(10) + offset, sx: r.double(41) ?? 1, sy: r.double(42) ?? 1,
                                                   degrees: rotation, base: block.base)
                        convert(block.records, transform: ocs.concatenating(local), parentLayer: layer, depth: depth + 1)
                    }
                }
            case "DIMENSION":
                guard depth < 8, let name = r.string(2)?.trimmingCharacters(in: .whitespaces).uppercased(),
                      let block = blocks[name] else { continue }
                convert(block.records, transform: t, parentLayer: layer, depth: depth + 1)
            default:
                break
            }
        }
    }

    private mutating func addPolyline(_ vertices: [Vec2], bulges: [Double], closed: Bool, transform t: Affine2, layer: String) {
        guard vertices.count >= 2 else { return }
        var points: [Vec2] = [vertices[0]]
        let count = closed ? vertices.count : vertices.count - 1
        for k in 0..<count {
            let a = vertices[k]
            let b = vertices[(k + 1) % vertices.count]
            let bulge = k < bulges.count ? bulges[k] : 0
            if abs(bulge) > 1e-9 {
                points += Self.bulgePoints(a, b, bulge: bulge).dropFirst()
            } else {
                points.append(b)
            }
        }
        if closed, points.count > 2, let first = points.first, let last = points.last, (first - last).length < 1e-9 {
            points.removeLast()
        }
        let mapped = points.map { t.apply($0) }
        if mapped.count == 2, !closed {
            out.append(.line(mapped[0], mapped[1], layer: layer))
        } else {
            out.append(.polyline(mapped, closed: closed, layer: layer))
        }
    }

    /// Points of the arc between a and b; the bulge is tan(¼ of the included angle), positive counter-clockwise
    static func bulgePoints(_ a: Vec2, _ b: Vec2, bulge: Double) -> [Vec2] {
        let chord = b - a
        let c = chord.length
        guard c > 1e-12 else { return [a, b] }
        let unit = chord * (1 / c)
        let left = Vec2(-unit.y, unit.x)
        let offset = c * (1 - bulge * bulge) / (4 * bulge)
        let mid = (a + b) * 0.5
        let center = mid + left * offset
        let radius = (a - center).length
        let start = atan2(a.y - center.y, a.x - center.x)
        let sweep = 4 * atan(bulge)
        let steps = max(2, min(64, Int((abs(sweep) / (Double.pi / 24)).rounded(.up))))
        var out: [Vec2] = []
        for k in 0...steps {
            let angle = start + sweep * Double(k) / Double(steps)
            out.append(Vec2(center.x + radius * cos(angle), center.y + radius * sin(angle)))
        }
        out[out.count - 1] = b
        return out
    }

    private mutating func addArc(center: Vec2, radius: Double, start: Double, end: Double, circle: Bool, transform t: Affine2,
                                 layer: String) {
        guard radius > 0 else { return }
        if t.isSimilarity {
            let c = t.apply(center)
            let r = radius * t.uniformScale
            let turn = t.rotationDegrees
            let mapped: CADDrawing.Entity
            if circle {
                mapped = .circle(c, radius: r, layer: layer)
            } else {
                mapped = .arc(c, radius: r, start: start + turn, end: end + turn, layer: layer)
            }
            out.append(mapped)
            return
        }
        let local: CADDrawing.Entity
        if circle {
            local = .circle(center, radius: radius, layer: layer)
        } else {
            local = .arc(center, radius: radius, start: start, end: end, layer: layer)
        }
        let points = local.arcPoints().map { t.apply($0) }
        out.append(.polyline(points, closed: false, layer: layer))
    }

    private mutating func addEllipse(_ r: DXFReader.Record, transform t: Affine2, layer: String) {
        let center = r.point(10)
        let major = r.point(11)
        let ratio = r.double(40) ?? 1
        var start = r.double(41) ?? 0
        var end = r.double(42) ?? 2 * Double.pi
        if end <= start { end += 2 * Double.pi }
        if end - start > 2 * Double.pi { start = 0; end = 2 * Double.pi }
        let minor = Vec2(-major.y * ratio, major.x * ratio)
        let steps = 72
        var points: [Vec2] = []
        for k in 0...steps {
            let p = start + (end - start) * Double(k) / Double(steps)
            let along = major * cos(p)
            let across = minor * sin(p)
            points.append(t.apply(center + along + across))
        }
        out.append(.polyline(points, closed: false, layer: layer))
    }

    private mutating func addSpline(_ r: DXFReader.Record, transform t: Affine2, layer: String) {
        var control: [Vec2] = []
        var fit: [Vec2] = []
        var knots: [Double] = []
        var x = 0.0
        var fitX = 0.0
        for g in r.groups {
            let v = Double(g.value.trimmingCharacters(in: .whitespaces)) ?? 0
            switch g.code {
            case 10: x = v
            case 20: control.append(Vec2(x, v))
            case 11: fitX = v
            case 21: fit.append(Vec2(fitX, v))
            case 40: knots.append(v)
            default: break
            }
        }
        let degree = r.int(71) ?? 3
        var points = Self.bspline(control, knots: knots, degree: degree)
        if points.isEmpty { points = fit.count >= 2 ? fit : control }
        guard points.count >= 2 else { return }
        out.append(.polyline(points.map { t.apply($0) }, closed: false, layer: layer))
    }

    /// Points along a B-spline (de Boor); empty when the knots do not match the control points
    static func bspline(_ control: [Vec2], knots: [Double], degree p: Int) -> [Vec2] {
        let n = control.count
        guard p >= 1, n > p, knots.count == n + p + 1 else { return [] }
        let low = knots[p]
        let high = knots[n]
        guard high > low else { return [] }
        let samples = min(200, max(16, n * 8))
        var out: [Vec2] = []
        for s in 0...samples {
            var u = low + (high - low) * Double(s) / Double(samples)
            if s == samples { u = high - 1e-9 * (high - low) }
            var k = p
            while k < n - 1, u >= knots[k + 1] { k += 1 }
            var d: [Vec2] = []
            for j in 0...p { d.append(control[j + k - p]) }
            if p >= 1 {
                for level in 1...p {
                    var j = p
                    while j >= level {
                        let i = j + k - p
                        let denominator = knots[i + p - level + 1] - knots[i]
                        let alpha = denominator == 0 ? 0 : (u - knots[i]) / denominator
                        d[j] = d[j - 1] * (1 - alpha) + d[j] * alpha
                        j -= 1
                    }
                }
            }
            out.append(d[p])
        }
        return out
    }

    private mutating func addText(_ value: String, at p: Vec2, height: Double, rotation: Double, transform t: Affine2, layer: String) {
        guard !value.isEmpty else { return }
        let scale = abs(t.determinant).squareRoot()
        out.append(.text(value, at: t.apply(p), height: height * scale, rotation: rotation + t.rotationDegrees, layer: layer))
    }
}
