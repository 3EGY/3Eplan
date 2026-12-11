import Foundation

/// The layered drawing as SVG, for the viewer file: one group per layer that has something on it, carrying the layer's
/// CAD id, so a page can show and hide layers. Plan metres, with Y turned down as SVG has it.
extension PlanDrawing {
    func svg() -> String {
        let x0 = bounds.min.x, y0 = -bounds.max.y
        let w = max(bounds.max.x - bounds.min.x, 0.1), h = max(bounds.max.y - bounds.min.y, 0.1)
        var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(Self.n(x0)) \(Self.n(y0)) \(Self.n(w)) \(Self.n(h))\""
            + " stroke-linecap=\"round\" stroke-linejoin=\"round\">"
        for layer in usedLayers {
            let ink = layer.color.hex
            let width = max(0.75, Double(layer.lineWeight) / 22)
            s += "<g data-layer=\"\(Self.escape(layer.id))\" stroke=\"\(ink)\" stroke-width=\"\(Self.n(width))\" fill=\"none\">"
            let fill = layer.color.tint(layer.fill).hex
            for shape in shapes(in: layer.id) {
                s += Self.element(shape, ink: ink, fill: layer.fill > 0 ? fill : nil)
            }
            s += "</g>"
        }
        return s + "</svg>"
    }

    private static func element(_ shape: DrawingShape, ink: String, fill: String?) -> String {
        func pt(_ p: Vec2) -> String { n(p.x) + "," + n(-p.y) }
        switch shape {
        case let .line(a, b):
            return "<path d=\"M\(pt(a))L\(pt(b))\"/>"
        case let .polyline(points, closed, filled):
            guard let first = points.first else { return "" }
            let d = "M" + pt(first) + points.dropFirst().map { "L" + pt($0) }.joined() + (closed ? "Z" : "")
            let paint = filled && closed ? fill.map { " fill=\"\($0)\"" } ?? "" : ""
            return "<path d=\"\(d)\"\(paint)/>"
        case let .circle(c, radius, filled):
            let paint = filled ? " fill=\"\(fill ?? "#FFFFFF")\"" : ""
            return "<circle cx=\"\(n(c.x))\" cy=\"\(n(-c.y))\" r=\"\(n(radius))\"\(paint)/>"
        case let .arc(c, radius, start, end):
            let steps = max(8, Int(abs(end - start) / 6))
            let pts = (0...steps).map { i -> Vec2 in
                let a = (start + (end - start) * Double(i) / Double(steps)) * .pi / 180
                return c + Vec2(cos(a), sin(a)) * radius
            }
            return "<path d=\"M" + pt(pts[0]) + pts.dropFirst().map { "L" + pt($0) }.joined() + "\"/>"
        case let .text(value, at, height, angle, align):
            guard !value.isEmpty else { return "" }
            let anchor = align == .left ? "start" : align == .center ? "middle" : "end"
            let turn = abs(angle) > 0.01 ? " transform=\"rotate(\(n(-angle)) \(n(at.x)) \(n(-at.y)))\"" : ""
            return "<text x=\"\(n(at.x))\" y=\"\(n(-at.y))\" font-size=\"\(n(height))\" text-anchor=\"\(anchor)\" fill=\"\(ink)\" stroke=\"none\"\(turn)>"
                + escape(value) + "</text>"
        }
    }

    /// Millimetres are enough
    static func n(_ v: Double) -> String {
        guard v.isFinite, abs(v) < 1e12 else { return "0" }
        let m = Int((v * 1000).rounded())
        if m == 0 { return "0" }
        let whole = abs(m) / 1000, part = abs(m) % 1000
        var s = (m < 0 ? "-" : "") + String(whole)
        if part > 0 {
            var digits = String(part)
            while digits.count < 3 { digits = "0" + digits }
            while digits.hasSuffix("0") { digits.removeLast() }
            s += "." + digits
        }
        return s
    }

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }
}
