import Foundation

/// AutoCAD 2007 DXF (AC1021, UTF-8), Model Space only, in millimetres. Every layer of the drawing is declared,
/// including empty ones, so the layer structure is the same in every export. Structure ported from 3EQTO.
enum DXFExport {
    enum DXFError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self {
            case .invalid(let reason): return tr("Couldn’t create the DXF: ", "تعذّر إنشاء ملف DXF: ") + reason
            }
        }
    }

    /// Plan metres → drawing millimetres
    static let unit = 1000.0

    static func text(_ drawing: PlanDrawing) -> String {
        var w = DXFWriter()
        let stamp = drawing.stamp
        for line in stamp.commentLines { w.pair(999, line) }
        let layers = [PlanLayers.sheetLayer] + drawing.layers
        let lo = drawing.bounds.min * unit, hi = drawing.bounds.max * unit
        let titleBand = 1400.0

        w.header(min: lo - Vec2(200, 200), max: hi + Vec2(200, titleBand + 200))
        w.tables(layers: layers)
        w.blocks()
        w.pair(0, "SECTION")
        w.pair(2, "ENTITIES")

        for layer in drawing.layers {
            for shape in drawing.shapes(in: layer.id) { w.shape(shape, layer: layer.id, scale: unit) }
        }

        // Sheet: frame around the drawing and a title band with the app, the project and the dates
        let sheet = PlanLayers.sheet
        let top = hi.y + titleBand
        w.polyline([lo, Vec2(hi.x, lo.y), Vec2(hi.x, top), Vec2(lo.x, top)], closed: true, layer: sheet)
        w.line(Vec2(lo.x, hi.y), Vec2(hi.x, hi.y), layer: sheet)
        let x = lo.x + 200
        w.text(DrawingText(ExportStamp.appName, at: Vec2(x, top - 380), height: 300, angle: 0, align: .left), layer: sheet)
        w.text(DrawingText(stamp.projectLine, at: Vec2(x, top - 720), height: 180, angle: 0, align: .left), layer: sheet)
        w.text(DrawingText(stamp.createdLine + "   ·   " + stamp.exportLine, at: Vec2(x, top - 1000), height: 130, angle: 0, align: .left), layer: sheet)
        w.text(DrawingText(tr("Units: millimetres · Scale 1:1 · Layers: ", "الوحدات: مليمتر · مقياس 1:1 · عدد الطبقات: ") + "\(layers.count)",
                           at: Vec2(x, top - 1250), height: 110, angle: 0, align: .left), layer: sheet)
        w.text(DrawingText(stamp.line, at: Vec2(hi.x - 200, lo.y + 150), height: 100, angle: 0, align: .right), layer: sheet)

        w.pair(0, "ENDSEC")
        w.objects()
        w.pair(0, "EOF")
        return w.output
    }

    static func data(_ drawing: PlanDrawing) throws -> Data {
        let s = text(drawing)
        try validate(s)
        return Data(s.utf8)
    }

    // MARK: - Checks before writing

    /// Structural checks (pairs, sections, owners, layers, handles) so a broken file is never shared.
    static func validate(_ text: String) throws {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        guard lines.count.isMultiple(of: 2) else { throw DXFError.invalid("odd group code count") }
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i < lines.count {
            guard let code = Int(lines[i].trimmingCharacters(in: .whitespaces)) else { throw DXFError.invalid("bad group code at line \(i + 1)") }
            if (code == 1 || code == 3), lines[i + 1].utf8.count > 2049 { throw DXFError.invalid("string too long") }
            pairs.append((code, lines[i + 1]))
            i += 2
        }
        guard pairs.last?.0 == 0, pairs.last?.1 == "EOF" else { throw DXFError.invalid("missing EOF") }
        let sections = pairs.indices.compactMap { k -> String? in
            pairs[k] == (0, "SECTION") && k + 1 < pairs.count ? pairs[k + 1].1 : nil
        }
        guard sections == ["HEADER", "CLASSES", "TABLES", "BLOCKS", "ENTITIES", "OBJECTS"] else {
            throw DXFError.invalid("section order \(sections)")
        }
        guard pairs.contains(where: { $0 == (1, "AC1021") }) else { throw DXFError.invalid("version") }

        // Declared layers
        var declared = Set<String>()
        var inLayerTable = false, inLayerRecord = false
        for p in pairs {
            if p == (2, "LAYER") { inLayerTable = true }
            if inLayerTable, p == (0, "ENDTAB") { inLayerTable = false }
            if inLayerTable, p.0 == 0 { inLayerRecord = p.1 == "LAYER" }
            if inLayerTable, inLayerRecord, p.0 == 2 { declared.insert(p.1) }
        }

        // Entities: handle, owner, subclass, Model Space and a declared layer
        guard let start = pairs.firstIndex(where: { $0 == (2, "ENTITIES") }),
              let end = pairs[start...].firstIndex(where: { $0 == (0, "ENDSEC") }) else { throw DXFError.invalid("entities") }
        var handles = Set<String>()
        var record: [(Int, String)] = []
        var count = 0
        func finish() throws {
            guard let type = record.first?.1 else { return }
            let has = { (c: Int, v: String) in record.contains { $0 == (c, v) } }
            guard let handle = record.first(where: { $0.0 == 5 })?.1, handles.insert(handle).inserted,
                  has(330, "31"), has(100, "AcDbEntity"), has(410, "Model"),
                  let layer = record.first(where: { $0.0 == 8 })?.1, declared.contains(layer) else {
                throw DXFError.invalid("entity \(type)")
            }
            if type == "LWPOLYLINE" {
                let n = Int(record.first { $0.0 == 90 }?.1 ?? "") ?? 0
                guard n >= 2, record.filter({ $0.0 == 10 }).count == n, record.filter({ $0.0 == 20 }).count == n else {
                    throw DXFError.invalid("polyline")
                }
            }
            count += 1
        }
        for p in pairs[(start + 1)..<end] {
            if p.0 == 0 { try finish(); record = [p] } else { record.append(p) }
        }
        try finish()
        guard count > 0 else { throw DXFError.invalid("empty drawing") }
    }
}

struct DrawingText {
    var value: String
    var at: Vec2
    var height: Double
    var angle: Double
    var align: DrawingTextAlign
    init(_ value: String, at: Vec2, height: Double, angle: Double, align: DrawingTextAlign) {
        self.value = value; self.at = at; self.height = height; self.angle = angle; self.align = align
    }
}

/// Writes group code / value pairs. Entity handles start high so they never collide with the table handles.
struct DXFWriter {
    private(set) var output = ""
    private var nextHandle = 0x1000

    mutating func pair(_ code: Int, _ value: String) {
        output += "\(code)\n" + value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") + "\n"
    }
    mutating func pair(_ code: Int, _ value: Int) { output += "\(code)\n\(value)\n" }
    mutating func pair(_ code: Int, _ value: Double) {
        output += "\(code)\n" + (value.isFinite ? String(format: "%.3f", value) : "0") + "\n"
    }

    // MARK: Sections

    /// `units`: $INSUNITS, 4 = millimetres, 0 = no units
    mutating func header(min lo: Vec2, max hi: Vec2, units: Int = 4) {
        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1021")
        pair(9, "$HANDSEED"); pair(5, "FFFFFF")
        pair(9, "$DWGCODEPAGE"); pair(3, "ANSI_1252")
        pair(9, "$INSUNITS"); pair(70, units)
        pair(9, "$MEASUREMENT"); pair(70, 1)
        pair(9, "$LUNITS"); pair(70, 2)
        pair(9, "$LUPREC"); pair(70, 0)
        pair(9, "$TILEMODE"); pair(70, 1)
        pair(9, "$CTAB"); pair(1, "Model")
        pair(9, "$EXTMIN"); pair(10, lo.x); pair(20, lo.y); pair(30, 0.0)
        pair(9, "$EXTMAX"); pair(10, hi.x); pair(20, hi.y); pair(30, 0.0)
        pair(0, "ENDSEC")
        pair(0, "SECTION"); pair(2, "CLASSES"); pair(0, "ENDSEC")
    }

    mutating func tables(layers: [DrawingLayer]) {
        pair(0, "SECTION"); pair(2, "TABLES")

        pair(0, "TABLE"); pair(2, "LTYPE"); pair(5, "1"); pair(330, "0"); pair(100, "AcDbSymbolTable"); pair(70, 1)
        pair(0, "LTYPE"); pair(5, "2"); pair(330, "1"); pair(100, "AcDbSymbolTableRecord"); pair(100, "AcDbLinetypeTableRecord")
        pair(2, "CONTINUOUS"); pair(70, 0); pair(3, "Solid line"); pair(72, 65); pair(73, 0); pair(40, 0.0)
        pair(0, "ENDTAB")

        pair(0, "TABLE"); pair(2, "LAYER"); pair(5, "10"); pair(330, "0"); pair(100, "AcDbSymbolTable"); pair(70, layers.count + 1)
        let all = [("0", 7, 15)] + layers.map { ($0.id, $0.aci, $0.lineWeight) }
        for (k, layer) in all.enumerated() {
            pair(0, "LAYER"); pair(5, String(0x100 + k, radix: 16).uppercased()); pair(330, "10")
            pair(100, "AcDbSymbolTableRecord"); pair(100, "AcDbLayerTableRecord")
            pair(2, layer.0); pair(70, 0); pair(62, layer.1); pair(6, "CONTINUOUS"); pair(370, layer.2)
        }
        pair(0, "ENDTAB")

        pair(0, "TABLE"); pair(2, "STYLE"); pair(5, "20"); pair(330, "0"); pair(100, "AcDbSymbolTable"); pair(70, 2)
        for (handle, name) in [("21", "STANDARD"), ("22", "3E_ARABIC")] {
            pair(0, "STYLE"); pair(5, handle); pair(330, "20"); pair(100, "AcDbSymbolTableRecord"); pair(100, "AcDbTextStyleTableRecord")
            pair(2, name); pair(70, 0); pair(40, 0.0); pair(41, 1.0); pair(50, 0.0); pair(71, 0); pair(42, 2.5)
            pair(3, "Arial.ttf"); pair(4, "")
        }
        pair(0, "ENDTAB")

        pair(0, "TABLE"); pair(2, "BLOCK_RECORD"); pair(5, "30"); pair(330, "0"); pair(100, "AcDbSymbolTable"); pair(70, 2)
        for (handle, name) in [("31", "*Model_Space"), ("32", "*Paper_Space")] {
            pair(0, "BLOCK_RECORD"); pair(5, handle); pair(330, "30"); pair(100, "AcDbSymbolTableRecord"); pair(100, "AcDbBlockTableRecord")
            pair(2, name); pair(70, 0); pair(280, 1); pair(281, 0)
        }
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")
    }

    mutating func blocks() {
        pair(0, "SECTION"); pair(2, "BLOCKS")
        for (name, owner, begin, end) in [("*Model_Space", "31", "33", "34"), ("*Paper_Space", "32", "35", "36")] {
            pair(0, "BLOCK"); pair(5, begin); pair(330, owner); pair(100, "AcDbEntity"); pair(8, "0"); pair(100, "AcDbBlockBegin")
            pair(2, name); pair(70, 0); pair(10, 0.0); pair(20, 0.0); pair(30, 0.0); pair(3, name); pair(1, "")
            pair(0, "ENDBLK"); pair(5, end); pair(330, owner); pair(100, "AcDbEntity"); pair(8, "0"); pair(100, "AcDbBlockEnd")
        }
        pair(0, "ENDSEC")
    }

    /// The named object dictionary with ACAD_GROUP, expected by AutoCAD when MTEXT is present
    mutating func objects() {
        pair(0, "SECTION"); pair(2, "OBJECTS")
        pair(0, "DICTIONARY"); pair(5, "C"); pair(330, "0"); pair(100, "AcDbDictionary"); pair(281, 1)
        pair(3, "ACAD_GROUP"); pair(350, "D")
        pair(0, "DICTIONARY"); pair(5, "D"); pair(330, "C"); pair(100, "AcDbDictionary"); pair(281, 1)
        pair(0, "ENDSEC")
    }

    // MARK: Entities

    private mutating func entity(_ type: String, layer: String, subclass: String) {
        pair(0, type)
        pair(5, String(nextHandle, radix: 16).uppercased())
        nextHandle += 1
        pair(330, "31"); pair(100, "AcDbEntity"); pair(8, layer); pair(410, "Model"); pair(370, -1)
        pair(100, subclass)
    }

    mutating func shape(_ shape: DrawingShape, layer: String, scale s: Double) {
        switch shape {
        case let .line(a, b):
            line(a * s, b * s, layer: layer)
        case let .polyline(points, closed, _):
            polyline(points.map { $0 * s }, closed: closed, layer: layer)
        case let .circle(c, radius, _):
            entity("CIRCLE", layer: layer, subclass: "AcDbCircle")
            pair(10, c.x * s); pair(20, c.y * s); pair(30, 0.0); pair(40, radius * s)
        case let .arc(c, radius, start, end):
            entity("ARC", layer: layer, subclass: "AcDbCircle")
            pair(10, c.x * s); pair(20, c.y * s); pair(30, 0.0); pair(40, radius * s)
            pair(100, "AcDbArc"); pair(50, start); pair(51, end)
        case let .text(value, at, height, angle, align):
            text(DrawingText(value, at: at * s, height: height * s, angle: angle, align: align), layer: layer)
        }
    }

    mutating func line(_ a: Vec2, _ b: Vec2, layer: String) {
        entity("LINE", layer: layer, subclass: "AcDbLine")
        pair(10, a.x); pair(20, a.y); pair(30, 0.0)
        pair(11, b.x); pair(21, b.y); pair(31, 0.0)
    }

    mutating func polyline(_ points: [Vec2], closed: Bool, layer: String) {
        guard points.count >= 2 else { return }
        entity("LWPOLYLINE", layer: layer, subclass: "AcDbPolyline")
        pair(90, points.count); pair(70, closed ? 1 : 0)
        for p in points { pair(10, p.x); pair(20, p.y) }
    }

    /// ASCII text as TEXT; Arabic and other non-ASCII text as UTF-8 MTEXT
    mutating func text(_ t: DrawingText, layer: String) {
        guard !t.value.isEmpty else { return }
        let h = t.align == .left ? 0 : t.align == .center ? 1 : 2
        if t.value.unicodeScalars.allSatisfy(\.isASCII) {
            entity("TEXT", layer: layer, subclass: "AcDbText")
            pair(10, t.at.x); pair(20, t.at.y); pair(30, 0.0)
            pair(40, t.height); pair(1, t.value); pair(50, t.angle); pair(41, 1.0); pair(7, "STANDARD")
            pair(71, 0); pair(72, h)
            pair(11, t.at.x); pair(21, t.at.y); pair(31, 0.0)
            pair(100, "AcDbText"); pair(73, 2)
            return
        }
        entity("MTEXT", layer: layer, subclass: "AcDbMText")
        pair(10, t.at.x); pair(20, t.at.y); pair(30, 0.0)
        pair(40, t.height)
        pair(41, max(t.height * Double(max(t.value.count, 2)), t.height * 2))
        pair(71, [4, 5, 6][h])
        pair(72, 1)
        let chunks = Self.chunks(t.value, maxBytes: 240)
        for c in chunks.dropLast() { pair(3, c) }
        pair(1, chunks.last ?? "")
        pair(7, "3E_ARABIC")
        pair(50, t.angle * .pi / 180)
        pair(73, 1); pair(44, 1.0)
    }

    static func chunks(_ value: String, maxBytes: Int) -> [String] {
        var result: [String] = [], current = "", bytes = 0
        for ch in value {
            let n = String(ch).utf8.count
            if !current.isEmpty, bytes + n > maxBytes { result.append(current); current = ""; bytes = 0 }
            current.append(ch); bytes += n
        }
        if !current.isEmpty || result.isEmpty { result.append(current) }
        return result
    }
}
