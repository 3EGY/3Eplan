import Foundation

/// Draws a symbol in its own frame and gives plan shapes. x runs along the wall (or the element's turn), y into the
/// room (or toward the element's front); `unit` metres per symbol unit. The frame is always counter-clockwise, so arcs
/// keep their direction.
struct SymbolPen {
    var origin: Vec2
    var u: Vec2
    var unit: Double
    var shapes: [DrawingShape] = []

    init(origin: Vec2, along u: Vec2, unit: Double) {
        self.origin = origin
        self.u = u.length > 1e-9 ? u.normalized : Vec2(1, 0)
        self.unit = unit
    }

    /// The frame whose y axis is `inward`
    init(origin: Vec2, inward v: Vec2, unit: Double) {
        let n = v.length > 1e-9 ? v.normalized : Vec2(0, 1)
        self.init(origin: origin, along: Vec2(n.y, -n.x), unit: unit)
    }

    var v: Vec2 { u.perpendicular }
    /// Degrees of the x axis
    var angle: Double { atan2(u.y, u.x) * 180 / .pi }
    /// Text along x, turned so it never reads upside down
    var textAngle: Double {
        var a = angle
        while a > 90.001 { a -= 180 }
        while a <= -90 { a += 180 }
        return a
    }

    func p(_ x: Double, _ y: Double) -> Vec2 { origin + u * (x * unit) + v * (y * unit) }

    mutating func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        shapes.append(.line(p(x1, y1), p(x2, y2)))
    }

    mutating func poly(_ points: [(Double, Double)], closed: Bool = false, filled: Bool = false) {
        guard points.count >= 2 else { return }
        shapes.append(.polyline(points.map { p($0.0, $0.1) }, closed: closed, filled: filled))
    }

    /// Rectangle by its centre
    mutating func rect(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double, filled: Bool = false) {
        poly([(cx - w / 2, cy - h / 2), (cx + w / 2, cy - h / 2), (cx + w / 2, cy + h / 2), (cx - w / 2, cy + h / 2)],
             closed: true, filled: filled)
    }

    mutating func roundRect(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double, r: Double, filled: Bool = false) {
        let r = min(r, w / 2, h / 2)
        guard r > 1e-6 else { rect(cx, cy, w, h, filled: filled); return }
        var pts: [(Double, Double)] = []
        let corners: [(Double, Double, Double)] = [(cx + w / 2 - r, cy - h / 2 + r, -90), (cx + w / 2 - r, cy + h / 2 - r, 0),
                                                   (cx - w / 2 + r, cy + h / 2 - r, 90), (cx - w / 2 + r, cy - h / 2 + r, 180)]
        for (x, y, a0) in corners {
            for k in 0...4 {
                let a = (a0 + Double(k) * 22.5) * .pi / 180
                pts.append((x + r * cos(a), y + r * sin(a)))
            }
        }
        poly(pts, closed: true, filled: filled)
    }

    mutating func circle(_ cx: Double, _ cy: Double, _ r: Double, filled: Bool = false) {
        shapes.append(.circle(p(cx, cy), radius: r * unit, filled: filled))
    }

    mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, filled: Bool = false, from a0: Double = 0, to a1: Double = 360) {
        let n = 28
        let closed = abs(a1 - a0) >= 359.9
        let pts = (0...(closed ? n - 1 : n)).map { k -> (Double, Double) in
            let a = (a0 + (a1 - a0) * Double(k) / Double(n)) * .pi / 180
            return (cx + rx * cos(a), cy + ry * sin(a))
        }
        poly(pts, closed: closed, filled: filled)
    }

    /// Arc counter-clockwise from a1 to a2 (degrees in the symbol's frame)
    mutating func arc(_ cx: Double, _ cy: Double, _ r: Double, from a1: Double, to a2: Double) {
        shapes.append(.arc(p(cx, cy), radius: r * unit, start: a1 + angle, end: a2 + angle))
    }

    /// Filled half disc on the flat side y = cy, bulging toward +y
    mutating func halfDisc(_ cx: Double, _ cy: Double, _ r: Double) {
        ellipse(cx, cy, r, r, filled: true, from: 0, to: 180)
        if case .polyline(let pts, _, _)? = shapes.last { shapes[shapes.count - 1] = .polyline(pts, closed: true, filled: true) }
    }

    mutating func text(_ s: String, _ x: Double, _ y: Double, _ h: Double) {
        shapes.append(.text(s, at: p(x, y), height: h * unit, angle: textAngle, align: .center))
    }

    /// Dashed line (overhead or hidden edges), dash and gap in symbol units
    mutating func dashed(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, dash: Double, gap: Double) {
        let length = ((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1)).squareRoot()
        guard length > 1e-9, dash > 0 else { return }
        let dx = (x2 - x1) / length, dy = (y2 - y1) / length
        var s = 0.0
        while s < length {
            let e = min(s + dash, length)
            line(x1 + dx * s, y1 + dy * s, x1 + dx * e, y1 + dy * e)
            s = e + gap
        }
    }

    mutating func dashedRect(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double, dash: Double, gap: Double) {
        let x0 = cx - w / 2, x1 = cx + w / 2, y0 = cy - h / 2, y1 = cy + h / 2
        dashed(x0, y0, x1, y0, dash: dash, gap: gap)
        dashed(x1, y0, x1, y1, dash: dash, gap: gap)
        dashed(x1, y1, x0, y1, dash: dash, gap: gap)
        dashed(x0, y1, x0, y0, dash: dash, gap: gap)
    }

    /// Lamp cross inside a circle
    mutating func lamp(_ cx: Double, _ cy: Double, _ r: Double) {
        circle(cx, cy, r)
        let k = r * 0.7071
        line(cx - k, cy - k, cx + k, cy + k)
        line(cx - k, cy + k, cx + k, cy - k)
    }
}
