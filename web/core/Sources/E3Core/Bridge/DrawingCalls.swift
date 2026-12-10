import FoundationEssentials
import WASILibc

// Drawings opened from DXF files and pictures

extension Bridge {
    private struct DrawingOut: Encodable {
        struct Look: Encodable { var id: String; var color: String; var settings: Layer3D }
        var drawing: CADDrawing
        var scaleText: String
        var bounds: [Double]?
        var looks: [Look]
        init(_ d: CADDrawing) {
            drawing = d
            scaleText = d.scaleText
            if let b = d.bounds { bounds = [b.min.x, b.min.y, b.max.x, b.max.y] }
            looks = d.layers.map { Look(id: $0.id, color: CADDrawing.color(aci: $0.aci).hex, settings: d.settings3D($0.id)) }
        }
    }

    private struct ChangedDrawing: Encodable { var drawing: DrawingOut; var chosen: [Int] }
    private struct DrawingIn: Decodable { var drawing: CADDrawing }

    private static func current() throws -> CADDrawing {
        guard let d = Session.drawing else { throw Refusal(tr("No drawing is open", "لا يوجد مخطط مفتوح")) }
        return d
    }

    private static func changed(_ d: CADDrawing, _ chosen: Set<Int> = []) throws -> Answer {
        Session.drawing = d
        return try json(ChangedDrawing(drawing: DrawingOut(d), chosen: chosen.sorted()))
    }

    static func registerDrawings(_ t: inout [String: Handler]) {
        t["drawing.open"] = { data in try changed(decode(DrawingIn.self, data).drawing) }
        t["drawing.readDXF"] = { data in try changed(DXFReader.read(data, name: argument)) }
        t["drawing.lines"] = { data in try changed(linesOfPicture(data)) }
        t["drawing.dxf"] = { _ in
            let d = try current()
            return .bytes(try DrawingDXF.data(d, stamp: DrawingDXF.stamp(for: d)))
        }
        t["drawing.model"] = { _ in .bytes(Drawing3D.model(try current()).glb()) }
        t["drawing.obj"] = { _ in
            let files = Drawing3D.model(try current()).obj(materialFile: argument)
            return try json(["obj": files.obj, "mtl": files.mtl])
        }
        t["drawing.snaps"] = { _ in try json(DrawingEdit.snapPoints(current())) }
        t["drawing.edit"] = { data in try editDrawing(decode(EditIn.self, data)) }
    }

    /// A grey picture: width, height, threshold (-1: automatic), shortest line and 1 to straighten (five 32-bit
    /// numbers), then its pixels
    private static func linesOfPicture(_ data: Data) throws -> CADDrawing {
        let bytes = [UInt8](data)
        guard bytes.count > 20 else { throw Refusal("Bad picture") }
        func number(_ i: Int) -> Int {
            let at = i * 4
            let raw = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
            return Int(Int32(bitPattern: raw))
        }
        let width = number(0), height = number(1)
        guard width > 0, height > 0, bytes.count >= 20 + width * height else { throw Refusal("Bad picture") }
        var options = LineExtractionOptions()
        options.threshold = number(2) >= 0 ? number(2) : nil
        options.minLength = Double(number(3))
        options.straighten = number(4) != 0
        let image = GrayImage(width: width, height: height, pixels: Array(bytes[20..<(20 + width * height)]))
        return LineExtractor.drawing(LineExtractor.extract(image, options: options), name: argument, source: .image)
    }

    // MARK: - Editing: each step changes the open drawing and answers with it

    private struct EditIn: Decodable {
        var op: String
        var chosen: [Int]?
        var x: Double?
        var y: Double?
        var x2: Double?
        var y2: Double?
        var value: Double?
        var layer: String?
        var crossing: Bool?
        var points: [Vec2]?
        var entity: CADDrawing.Entity?
        var entities: [CADDrawing.Entity]?
    }

    private static func editDrawing(_ q: EditIn) throws -> Answer {
        var d = try current()
        let chosen = Set(q.chosen ?? []).filter { d.entities.indices.contains($0) }
        let a = Vec2(q.x ?? 0, q.y ?? 0), b = Vec2(q.x2 ?? 0, q.y2 ?? 0)
        var now = chosen
        switch q.op {
        case "move":
            DrawingEdit.move(chosen, by: a, in: &d)
        case "rotate":
            if let c = DrawingEdit.center(of: chosen, in: d) { DrawingEdit.rotate(chosen, about: c, degrees: q.value ?? 0, in: &d) }
        case "delete":
            DrawingEdit.delete(chosen, in: &d)
            now = []
        case "paste":
            now = DrawingEdit.paste(q.entities ?? DrawingEdit.copy(chosen, in: d), at: q.x == nil ? nil : a, in: &d)
        case "layer":
            DrawingEdit.setLayer(chosen, to: q.layer ?? "0", in: &d)
        case "addLayer":
            _ = DrawingEdit.addLayer(q.layer ?? "", in: &d)
        case "add":
            if let e = q.entity {
                d.entities.append(e)
                now = [d.entities.count - 1]
            }
        case "erase":
            _ = DrawingEdit.erase(along: q.points ?? [], radius: q.value ?? 1, whole: q.crossing ?? false, in: &d)
            now = []
        case "cleanUp":
            now = DrawingEdit.cleanUp(chosen, tolerance: q.value ?? 1, in: &d).made
        case "corner":
            let pair = chosen.sorted()
            if pair.count == 2 { _ = DrawingEdit.corner(pair[0], pair[1], in: &d) }
        case "calibrate":
            d.calibrate(units: (b - a).length, metres: q.value ?? 1)
        case "pick":
            return try json(["index": DrawingEdit.pick(a, radius: q.value ?? 1, in: d)])
        case "select":
            return try json(DrawingEdit.select(from: a, to: b, crossing: q.crossing ?? false, in: d).sorted())
        default:
            throw Refusal("Unknown edit")
        }
        return try changed(d, now)
    }
}
