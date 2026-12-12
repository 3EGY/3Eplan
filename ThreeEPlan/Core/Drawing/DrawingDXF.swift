import Foundation

/// A drawing (opened from DXF or PDF, or lines found in a picture) written as AutoCAD 2007 DXF: in millimetres when
/// its scale is known, in its own units otherwise. Layers keep their names and colours; the stamp is in the comments.
enum DrawingDXF {
    static func text(_ drawing: CADDrawing, stamp: ExportStamp) -> String {
        let scale: Double = drawing.metresPerUnit.map { $0 * 1000 } ?? 1
        let units = drawing.metresPerUnit == nil ? 0 : 4
        var w = DXFWriter()
        for line in stamp.commentLines { w.pair(999, line) }

        var seen = Set<String>(["0"])
        var layers: [DrawingLayer] = []
        for layer in drawing.layers {
            let name = layerName(layer.id)
            guard seen.insert(name).inserted else { continue }
            layers.append(DrawingLayer(id: name, title: layer.id, section: "", color: CADDrawing.color(aci: layer.aci),
                                       aci: max(1, min(255, layer.aci)), lineWeight: -3, fill: 0, trade: nil))
        }
        let bounds = drawing.bounds ?? (Vec2(0, 0), Vec2(1, 1))
        w.header(min: bounds.min * scale, max: bounds.max * scale, units: units)
        w.tables(layers: layers)
        w.blocks()
        w.pair(0, "SECTION")
        w.pair(2, "ENTITIES")
        for e in drawing.entities {
            let layer = seen.contains(layerName(e.layer)) ? layerName(e.layer) : "0"
            switch e.kind {
            case .line:
                let v = e.vertices
                if v.count >= 2 { w.line(v[0] * scale, v[1] * scale, layer: layer) }
            case .polyline:
                w.polyline(e.vertices.map { $0 * scale }, closed: e.closed == true, layer: layer)
            case .arc:
                if let c = e.center, let a = e.arc, a.count >= 5 {
                    w.shape(.arc(c, radius: e.radius, start: a[3], end: a[4]), layer: layer, scale: scale)
                }
            case .circle:
                if let c = e.center { w.shape(.circle(c, radius: e.radius, filled: false), layer: layer, scale: scale) }
            case .text:
                if let p = e.vertices.first, let value = e.text {
                    w.text(DrawingText(value, at: p * scale, height: e.textHeight * scale, angle: e.textRotation, align: .left),
                           layer: layer)
                }
            }
        }
        w.pair(0, "ENDSEC")
        w.objects()
        w.pair(0, "EOF")
        return w.output
    }

    static func data(_ drawing: CADDrawing, stamp: ExportStamp) throws -> Data {
        let s = text(drawing, stamp: stamp)
        try DXFExport.validate(s)
        return Data(s.utf8)
    }

    /// Characters AutoCAD refuses in layer names become "_"
    static func layerName(_ name: String) -> String {
        let refused = Set("<>/\\\":;?*|=`,")
        let cleaned = String(name.map { refused.contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "0" : cleaned
    }

    static func stamp(for drawing: CADDrawing, at date: Date = Date()) -> ExportStamp {
        ExportStamp(projectName: drawing.name, projectCreatedAt: drawing.createdAt, exportedAt: date)
    }
}
