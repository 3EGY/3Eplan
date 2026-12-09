import Foundation

/// CAD-style plan symbols for every catalog element, in plan metres: the switch with its lever and ticks, the socket's
/// half circle, the lamp cross, the data triangle, fixtures and furniture drawn to their real size. The app's plan, the
/// PDF and the DXF all draw from here, so they show the same thing.
enum PlanSymbolLibrary {
    /// Where the symbol stands and which way it faces
    struct Placement {
        var origin: Vec2
        /// Toward the room (wall elements) or toward the front (floor and ceiling elements)
        var inward: Vec2
    }

    // MARK: - Placement

    static func placement(of item: PlanItem, in plan: FloorPlanData?) -> Placement {
        let p = item.position.xy
        if item.catalog.mount == .wall, let plan, let id = item.wallId, let wall = plan.wall(id) {
            let room = item.roomId.flatMap { plan.room($0) }
            return Placement(origin: p, inward: SpatialAlign.face(of: wall, in: room).outward * -1)
        }
        let a = item.rotation * .pi / 180
        var inward = Vec2(-sin(a), cos(a))
        if item.catalog.mount == .floor, let plan {
            // The back goes to the nearer wall, whichever way the scan turned it
            let half = item.resolvedSize.y / 2
            if distanceToWalls(p + inward * half, plan) < distanceToWalls(p - inward * half, plan) { inward = inward * -1 }
        }
        return Placement(origin: p, inward: inward)
    }

    private static func distanceToWalls(_ q: Vec2, _ plan: FloorPlanData) -> Double {
        plan.walls.reduce(Double.infinity) { best, w in
            let d = w.end - w.start
            let l2 = d.dot(d)
            let t = l2 > 0 ? min(max((q - w.start).dot(d) / l2, 0), 1) : 0
            return min(best, (q - (w.start + d * t)).length)
        }
    }

    // MARK: - Symbols

    static func shapes(for item: PlanItem, in plan: FloorPlanData?) -> [DrawingShape] {
        let at = placement(of: item, in: plan)
        return shapes(typeId: item.typeId, size: item.resolvedSize, at: at, scale: TradeLook.current.scale(for: item.trade))
    }

    /// A symbol on its own (legends): facing up the page
    static func sample(typeId: String, at p: Vec2) -> [DrawingShape] {
        let cat = Catalog.item(typeId)
        return shapes(typeId: typeId, size: TradeLook.current.size(typeId) ?? cat.size, at: Placement(origin: p, inward: Vec2(0, 1)),
                      scale: TradeLook.current.scale(for: cat.trade))
    }

    /// True when the symbol is drawn to the element's real size (furniture, fixtures, units), not as a sign
    static func isToScale(_ typeId: String) -> Bool {
        let cat = Catalog.item(typeId)
        if cat.mount == .floor { return true }
        return scaledTypes.contains(typeId)
    }

    private static let scaledTypes: Set<String> = [
        "el.lpanel", "el.lstrip", "el.acsplit", "el.acwindow", "el.accassette", "el.fan", "el.exhaust", "el.db", "el.meter",
        "el.router", "el.emergency", "pl.basin", "pl.sink", "pl.heater", "pl.filter",
        "cp.kitwall", "cp.shelf", "cp.cladding", "cp.curtain",
    ]

    static func shapes(typeId: String, size s: Vec3, at place: Placement, scale: Double) -> [DrawingShape] {
        let cat = Catalog.item(typeId)
        let r = TradeLook.symbolRadius * scale
        if isToScale(typeId) {
            var pen = SymbolPen(origin: place.origin, inward: place.inward, unit: 1)
            // Wall units stand in front of the wall: their box runs from the wall (y = 0) into the room
            let y0 = cat.mount == .wall ? max(s.y, 0.06) / 2 : 0
            drawToScale(typeId, cat, &pen, w: max(s.x, 0.08), d: max(s.y, 0.06), cy: y0)
            return pen.shapes
        }
        var pen = SymbolPen(origin: place.origin, inward: place.inward, unit: r)
        drawSign(typeId, cat, &pen)
        return pen.shapes
    }

    // MARK: Signs (symbol units: 1 = symbol radius)

    private static func drawSign(_ id: String, _ cat: CatalogItem, _ pen: inout SymbolPen) {
        switch id {
        case "el.sw1", "el.sw2", "el.sw3", "el.swdim", "el.swac", "el.swheater", "el.swshutter":
            let gangs = id == "el.sw2" ? 2 : id == "el.sw3" ? 3 : 1
            switchSign(&pen, gangs: gangs, twoWay: false)
            switch id {
            case "el.swdim": pen.line(-0.55, 0.15, 0.25, 0.95); pen.poly([(0.25, 0.95), (0.02, 0.88), (0.18, 0.72)], closed: true, filled: true)
            case "el.swac": pen.text("AC", -0.75, 1.2, 0.45)
            case "el.swheater": pen.text("H", -0.7, 1.2, 0.5)
            case "el.swshutter":
                pen.poly([(-0.85, 1.0), (-0.65, 1.3), (-0.45, 1.0)], closed: true, filled: true)
                pen.poly([(-0.85, 0.85), (-0.65, 0.55), (-0.45, 0.85)], closed: true, filled: true)
            default: break
            }
        case "el.sw2way":
            switchSign(&pen, gangs: 1, twoWay: true)
        case "el.bell":
            pen.circle(0, 0.6, 0.42)
            pen.circle(0, 0.6, 0.16, filled: true)
            pen.line(0, 0, 0, 0.18)

        case "el.so1", "el.so2", "el.so16", "el.soac", "el.soheater", "el.socooker", "el.sousb", "el.sowp":
            socketSign(&pen, double: id == "el.so2", heavy: id == "el.so16" || id == "el.soac" || id == "el.socooker")
            switch id {
            case "el.soac": pen.text("AC", 0, 1.75, 0.42)
            case "el.soheater": pen.text("H", 0, 1.75, 0.5)
            case "el.socooker": pen.text("CK", 0, 1.75, 0.42)
            case "el.sousb": pen.text("USB", 0, 1.75, 0.36)
            case "el.sowp": pen.poly([(-0.3, 1.45), (0.3, 1.45), (0, 1.95)], closed: true); pen.text("IP", 0, 2.25, 0.3)
            default: break
            }

        case "el.lceil":
            pen.lamp(0, 0, 0.75)
        case "el.lspot":
            pen.circle(0, 0, 0.42)
            pen.circle(0, 0, 0.18, filled: true)
        case "el.lchand":
            pen.lamp(0, 0, 0.95)
            pen.circle(0, 0, 0.42)
            for k in 0..<6 {
                let a = Double(k) * .pi / 3
                pen.circle(1.25 * cos(a), 1.25 * sin(a), 0.14, filled: true)
            }
        case "el.lwall":
            pen.line(0, 0, 0, 0.25)
            pen.lamp(0, 0.85, 0.6)
            pen.arc(0, 0.85, 0.6, from: 180, to: 360)
        case "el.lout":
            pen.line(0, 0, 0, 0.25)
            pen.lamp(0, 0.85, 0.55)
            for k in 0..<8 {
                let a = Double(k) * .pi / 4
                pen.line(0.75 * cos(a), 0.85 + 0.75 * sin(a), 1.0 * cos(a), 0.85 + 1.0 * sin(a))
            }

        case "el.data", "el.datahigh", "el.tel", "el.tv", "el.tvhigh":
            pen.line(0, 0, 0, 0.2)
            let filled = id == "el.data" || id == "el.datahigh"
            pen.poly([(-0.65, 0.2), (0.65, 0.2), (0, 1.3)], closed: true, filled: filled)
            switch id {
            case "el.tel": pen.text("T", 0, 0.62, 0.45)
            case "el.tv", "el.tvhigh": pen.text("TV", 0, 0.58, 0.36)
            default: break
            }
            if id.hasSuffix("high") { pen.line(-0.65, 1.55, 0.65, 1.55) }
        case "el.intercom":
            pen.line(0, 0, 0, 0.2)
            pen.rect(0, 0.75, 1.1, 1.1)
            pen.circle(0, 0.75, 0.3)
            pen.circle(0, 0.75, 0.1, filled: true)
        case "el.camera":
            pen.rect(-0.25, 0, 1.2, 0.7)
            pen.poly([(0.35, 0), (0.95, 0.4), (0.95, -0.4)], closed: true, filled: true)
        case "el.jb":
            pen.rect(0, 0, 0.9, 0.9)
            pen.circle(0, 0, 0.25, filled: true)
        case "el.smoke":
            pen.circle(0, 0, 0.75)
            pen.poly([(-0.4, -0.2), (-0.2, 0.1), (0, -0.2), (0.2, 0.1), (0.4, -0.2)])
            pen.text("S", 0, 0.32, 0.38)
        case "el.heat":
            pen.circle(0, 0, 0.75)
            pen.poly([(-0.42, -0.3), (0.42, -0.3), (0, 0.42)], closed: true)
        case "pl.cold", "pl.hot", "pl.bidet", "pl.dishwasher", "pl.washer":
            pen.line(0, 0, 0, 0.3)
            pen.circle(0, 0.62, 0.32, filled: id == "pl.hot")
            pen.text(cat.code, 0, 1.3, 0.42)
        case "pl.mixer":
            pen.line(-0.4, 0, -0.4, 0.3); pen.line(0.4, 0, 0.4, 0.3)
            pen.circle(-0.4, 0.6, 0.3); pen.circle(0.4, 0.6, 0.3, filled: true)
            pen.line(-0.1, 0.6, 0.1, 0.6)
            pen.text("MX", 0, 1.3, 0.4)
        case "pl.valve":
            pen.poly([(-0.6, 0.5), (0.6, 1.1), (0.6, 0.5), (-0.6, 1.1)], closed: true)
            pen.line(0, 0.8, 0, 1.45)
            pen.line(-0.3, 1.45, 0.3, 1.45)
            pen.line(0, 0, 0, 0.5)
        case "pl.drainwall":
            pen.line(0, 0, 0, 0.25)
            pen.circle(0, 0.62, 0.38)
            pen.line(-0.38, 0.62, 0.38, 0.62); pen.line(0, 0.24, 0, 1.0)
        case "pl.shower":
            pen.line(0, 0, 0, 0.5)
            pen.circle(0, 0.8, 0.3, filled: true)
            for k in 0..<5 {
                let a = (30 + Double(k) * 30) * .pi / 180
                pen.dashed(0.4 * cos(a), 0.8 + 0.4 * sin(a), 1.2 * cos(a), 0.8 + 1.2 * sin(a), dash: 0.15, gap: 0.1)
            }

        default:
            // Any other sign: a box with the element's short code
            pen.rect(0, cat.mount == .wall ? 0.6 : 0, 1.2, 1.2)
            pen.text(cat.code, 0, cat.mount == .wall ? 0.6 : 0, 0.4)
        }
    }

    /// IEC switch: a dot, a lever into the room and one tick per gang; a two-way switch has a lever each side
    private static func switchSign(_ pen: inout SymbolPen, gangs: Int, twoWay: Bool) {
        pen.line(0, 0, 0, 0.3)
        pen.circle(0, 0.55, 0.25, filled: true)
        let levers: [Double] = twoWay ? [1, -1] : [1]
        for side in levers {
            let ex = 0.7 * side, ey = 1.45
            pen.line(0.18 * side, 0.72, ex, ey)
            // Ticks square to the lever, back from its end
            let lx = ex - 0.18 * side, ly = ey - 0.72
            let l = (lx * lx + ly * ly).squareRoot()
            let dx = lx / l, dy = ly / l
            for g in 0..<gangs {
                let t = 0.0 + Double(g) * 0.22
                let cx = ex - dx * t, cy = ey - dy * t
                pen.line(cx, cy, cx + dy * 0.32, cy - dx * 0.32)
            }
        }
    }

    /// IEC socket: half circle facing the room on a short stem, a bar for earth; two stems for a double socket
    private static func socketSign(_ pen: inout SymbolPen, double: Bool, heavy: Bool) {
        if heavy { pen.halfDisc(0, 0.35, 0.6) } else { pen.arc(0, 0.35, 0.6, from: 0, to: 180) }
        pen.line(-0.6, 0.35, 0.6, 0.35)
        pen.line(0, 0, 0, 0.35)
        let stems: [Double] = double ? [-0.22, 0.22] : [0]
        for x in stems { pen.line(x, 0.95, x, 1.35) }
        pen.line(-0.35, 1.35, 0.35, 1.35)
    }

    // MARK: To scale (metres)

    private static func drawToScale(_ id: String, _ cat: CatalogItem, _ pen: inout SymbolPen, w: Double, d: Double, cy: Double) {
        let x0 = -w / 2, x1 = w / 2, y0 = cy - d / 2, y1 = cy + d / 2
        let label = max(0.05, min(0.12, min(w, d) * 0.28))
        switch id {
        // Electrical
        case "el.lpanel":
            pen.rect(0, cy, w, d)
            pen.rect(0, cy, w - 0.06, d - 0.06)
            pen.line(x0 + 0.03, y0 + 0.03, x1 - 0.03, y1 - 0.03); pen.line(x0 + 0.03, y1 - 0.03, x1 - 0.03, y0 + 0.03)
        case "el.lstrip":
            pen.rect(0, cy, w, max(d, 0.03))
            var x = x0 + 0.05
            while x < x1 - 0.02 { pen.circle(x, cy, 0.012, filled: true); x += 0.1 }
        case "el.acsplit":
            pen.roundRect(0, cy, w, d, r: 0.04)
            pen.line(x0 + 0.05, y1 - 0.05, x1 - 0.05, y1 - 0.05)
            for k in [-1.0, 0, 1] {
                let x = k * w * 0.28
                pen.line(x, y1 + 0.03, x, y1 + 0.22)
                pen.poly([(x - 0.03, y1 + 0.17), (x, y1 + 0.23), (x + 0.03, y1 + 0.17)])
            }
            pen.text("AC", 0, cy, label)
        case "el.acwindow":
            pen.rect(0, cy, w, d)
            pen.line(x0, y0, x1, y1); pen.line(x0, y1, x1, y0)
            pen.text("ACW", 0, y1 + label, label)
        case "el.accassette":
            pen.rect(0, cy, w, d)
            pen.rect(0, cy, w * 0.72, d * 0.72)
            pen.rect(0, cy, w * 0.3, d * 0.3)
            for (sx, sy) in [(0.0, 1.0), (0, -1), (1, 0), (-1, 0)] {
                if sx == 0 { pen.line(-w * 0.25, cy + sy * d * 0.43, w * 0.25, cy + sy * d * 0.43) }
                else { pen.line(sx * w * 0.43, cy - d * 0.25, sx * w * 0.43, cy + d * 0.25) }
            }
        case "el.fan":
            let radius = min(w, d) / 2
            pen.circle(0, cy, max(0.06, radius * 0.12))
            for k in 0..<3 {
                let a = (90 + Double(k) * 120) * .pi / 180
                let c = cos(a), sn = sin(a), px = -sn, py = c
                let b = radius * 0.13
                pen.poly([(radius * 0.15 * c + px * b * 0.6, cy + radius * 0.15 * sn + py * b * 0.6),
                          (radius * c + px * b, cy + radius * sn + py * b),
                          (radius * c - px * b, cy + radius * sn - py * b),
                          (radius * 0.15 * c - px * b * 0.6, cy + radius * 0.15 * sn - py * b * 0.6)], closed: true)
            }
            pen.circle(0, cy, radius)
        case "el.exhaust":
            pen.rect(0, cy, w, d)
            pen.circle(0, cy, min(w, d) * 0.4)
            for k in 0..<3 {
                let a = Double(k) * 2 * .pi / 3
                pen.line(0, cy, min(w, d) * 0.35 * cos(a), cy + min(w, d) * 0.35 * sin(a))
            }
        case "el.db":
            pen.rect(0, cy, w, max(d, 0.12))
            let dd = max(d, 0.12)
            pen.poly([(x0, cy - dd / 2), (x1, cy - dd / 2), (x0, cy + dd / 2)], closed: true, filled: true)
            pen.text("DB", w * 0.22, cy + dd * 0.12, label)
        case "el.meter":
            pen.rect(0, cy, w, max(d, 0.12))
            pen.circle(0, cy, min(w, max(d, 0.12)) * 0.32)
            pen.text("kWh", 0, cy, label * 0.7)
        case "el.router":
            pen.rect(0, cy, w, max(d, 0.1))
            for k in 1..<4 { pen.line(x0 + w * Double(k) / 4, cy - max(d, 0.1) / 2, x0 + w * Double(k) / 4, cy + max(d, 0.1) / 2) }
            pen.text("IT", 0, cy + max(d, 0.1) / 2 + label * 0.8, label)
        case "el.emergency":
            pen.rect(0, cy, w, max(d, 0.08))
            pen.line(x0, y0, x1, y1); pen.line(x0, y1, x1, y0)
            pen.circle(x1 - 0.04, cy, 0.025, filled: true)

        // Plumbing
        case "pl.floordrain":
            let a = max(w, 0.2)
            pen.rect(0, cy, a, a)
            pen.circle(0, cy, a * 0.32)
            pen.line(-a * 0.32, cy, a * 0.32, cy); pen.line(0, cy - a * 0.32, 0, cy + a * 0.32)
        case "pl.manhole":
            pen.rect(0, cy, w, d)
            pen.rect(0, cy, w - 0.1, d - 0.1)
            pen.line(x0 + 0.05, y0 + 0.05, x1 - 0.05, y1 - 0.05); pen.line(x0 + 0.05, y1 - 0.05, x1 - 0.05, y0 + 0.05)
        case "pl.wc":
            let tank = min(0.2, d * 0.3)
            pen.roundRect(0, y0 + tank / 2, w, tank, r: 0.03)
            pen.ellipse(0, y0 + tank + (d - tank) * 0.45, w * 0.42, (d - tank) * 0.45)
            pen.ellipse(0, y0 + tank + (d - tank) * 0.45, w * 0.28, (d - tank) * 0.32)
        case "pl.basin", "cp.vanity":
            pen.roundRect(0, cy, w, d, r: 0.04)
            pen.ellipse(0, cy + d * 0.05, w * 0.34, d * 0.3)
            pen.circle(0, y0 + d * 0.12, 0.02, filled: true)
            if id == "cp.vanity" { pen.line(x0, y1 - 0.04, x1, y1 - 0.04) }
        case "pl.sink":
            pen.rect(0, cy, w, d)
            let bowls = w >= 0.75 ? 2 : 1
            let bw = (w * (bowls == 2 ? 0.6 : 0.7)) / Double(bowls)
            for k in 0..<bowls {
                let bx = bowls == 2 ? (Double(k) - 0.5) * (bw + 0.04) - w * 0.1 : 0
                pen.roundRect(bx, cy + d * 0.04, bw, d * 0.66, r: 0.04)
                pen.circle(bx, cy + d * 0.04, 0.018)
            }
            pen.circle(-w * 0.1, y0 + d * 0.1, 0.02, filled: true)
            if bowls == 2 { for k in 0..<4 { let x = x1 - 0.05 - Double(k) * 0.035; pen.line(x, cy - d * 0.25, x, cy + d * 0.25) } }
        case "pl.bathtub":
            pen.rect(0, cy, w, d)
            pen.roundRect(0, cy, w - 0.12, d - 0.12, r: min(w, d) * 0.22)
            pen.circle(x0 + 0.18, cy, 0.025)
        case "pl.showertray":
            pen.rect(0, cy, w, d)
            pen.line(x0, y0, x1, y1); pen.line(x0, y1, x1, y0)
            pen.circle(0, cy, 0.04)
        case "pl.heater", "pl.tank":
            let radius = min(w, d) / 2
            pen.circle(0, cy, radius)
            pen.circle(0, cy, radius * 0.82)
            pen.text(id == "pl.heater" ? "WH" : "T", 0, cy, min(0.14, radius * 0.6))
        case "pl.filter":
            pen.rect(0, cy, w, d)
            for k in -1...1 { pen.circle(Double(k) * w * 0.3, cy, min(w / 7, d * 0.35)) }
        // Carpentry
        case "cp.wardrobe":
            pen.rect(0, cy, w, d)
            pen.dashed(x0 + 0.04, cy, x1 - 0.04, cy, dash: 0.08, gap: 0.04)
            var x = x0 + 0.12
            while x < x1 - 0.08 { pen.line(x - 0.05, cy - d * 0.28, x + 0.05, cy + d * 0.28); x += 0.18 }
            pen.line(x0, y1 - 0.025, x1, y1 - 0.025)
        case "cp.kitbase":
            pen.rect(0, cy, w, d)
            pen.line(x0, y1 - 0.04, x1, y1 - 0.04)
            pen.line(x0, y0, x1, y1 - 0.04)
        case "cp.kitwall":
            pen.dashedRect(0, cy, w, d, dash: 0.06, gap: 0.04)
            pen.dashed(x0, y0, x1, y1, dash: 0.06, gap: 0.04)
            pen.dashed(x0, y1, x1, y0, dash: 0.06, gap: 0.04)
        case "cp.tvunit":
            pen.rect(0, cy, w, d)
            for k in 1..<3 { let x = x0 + w * Double(k) / 3; pen.line(x, y0, x, y1) }
            pen.line(x0, y1 - 0.03, x1, y1 - 0.03)
        case "cp.shelf":
            pen.dashedRect(0, cy, w, max(d, 0.06), dash: 0.06, gap: 0.04)
        case "cp.cladding":
            pen.rect(0, cy, w, max(d, 0.04))
            var x = x0
            let dd = max(d, 0.04)
            while x < x1 { pen.line(x, cy - dd / 2, min(x + dd, x1), cy + dd / 2); x += 0.08 }
        case "cp.curtain":
            pen.dashedRect(0, cy, w, d, dash: 0.06, gap: 0.04)
            var pts: [(Double, Double)] = []
            var x = x0 + 0.03, k = 0
            while x <= x1 - 0.03 { pts.append((x, cy + (k % 2 == 0 ? -d * 0.2 : d * 0.2))); x += 0.06; k += 1 }
            pen.poly(pts)

        // Furniture
        case "fu.sofa", "fu.armchair":
            let back = min(0.22, d * 0.26), arm = min(0.18, w * 0.12)
            pen.roundRect(0, cy, w, d, r: 0.05)
            pen.line(x0, y0 + back, x1, y0 + back)
            pen.line(x0 + arm, y0 + back, x0 + arm, y1); pen.line(x1 - arm, y0 + back, x1 - arm, y1)
            let seat = w - 2 * arm
            let n = max(1, Int((seat / 0.65).rounded()))
            for k in 1..<n { let x = x0 + arm + seat * Double(k) / Double(n); pen.line(x, y0 + back, x, y1 - 0.02) }
        case "fu.coffeetable":
            pen.roundRect(0, cy, w, d, r: 0.03)
            pen.roundRect(0, cy, w - 0.08, d - 0.08, r: 0.02)
        case "fu.tv":
            pen.rect(0, cy, w, max(d, 0.05))
            pen.rect(0, cy + max(d, 0.05) / 2 + 0.06, w * 0.35, 0.1)
        case "fu.bed", "fu.bedsingle":
            pen.rect(0, cy, w, d)
            pen.rect(0, y0 + 0.04, w, 0.08, filled: true)
            let pillows = id == "fu.bed" && w > 1.2 ? 2 : 1
            let pw = (w - 0.2) / Double(pillows) - (pillows == 2 ? 0.05 : 0)
            for k in 0..<pillows {
                let px = pillows == 2 ? (k == 0 ? -1.0 : 1.0) * (pw / 2 + 0.025) : 0
                pen.roundRect(px, y0 + 0.24, pw, 0.26, r: 0.06)
            }
            let fold = y0 + d * 0.38
            pen.line(x0, fold, x1, fold)
            pen.poly([(x1, fold), (x1 - min(0.35, w * 0.3), fold + min(0.35, w * 0.3)), (x1, fold + min(0.35, w * 0.3))])
        case "fu.nightstand":
            pen.rect(0, cy, w, d)
            pen.circle(0, cy, min(w, d) * 0.28)
            pen.circle(0, cy, min(w, d) * 0.1)
        case "fu.dresser":
            pen.rect(0, cy, w, d)
            pen.rect(0, y0 + 0.03, w * 0.7, 0.04, filled: true)
            pen.circle(0, y1 + 0.25, 0.18)
        case "fu.diningtable", "fu.desk":
            pen.rect(0, cy, w, d)
            if id == "fu.desk" {
                pen.roundRect(0, y1 + 0.28, 0.45, 0.42, r: 0.05)
                pen.line(-0.22, y1 + 0.47, 0.22, y1 + 0.47)
            } else {
                // Chairs along both long sides
                let n = max(1, Int(w / 0.6))
                for k in 0..<n {
                    let x = x0 + w * (Double(k) + 0.5) / Double(n)
                    pen.roundRect(x, y0 - 0.22, 0.42, 0.4, r: 0.04)
                    pen.roundRect(x, y1 + 0.22, 0.42, 0.4, r: 0.04)
                }
            }
        case "fu.chair":
            pen.roundRect(0, cy, w, d, r: 0.04)
            pen.rect(0, y0 + 0.04, w, 0.08, filled: true)
        case "fu.storage":
            pen.rect(0, cy, w, d)
            pen.line(x0, y0, x1, y1); pen.line(x0, y1, x1, y0)
        case "fu.fridge":
            pen.rect(0, cy, w, d)
            pen.line(x0, y1 - 0.05, x1, y1 - 0.05)
            pen.text("REF", 0, cy, label)
        case "fu.oven":
            pen.rect(0, cy, w, d)
            for (bx, by) in [(-0.25, -0.22), (0.25, -0.22), (-0.25, 0.22), (0.25, 0.22)] {
                pen.circle(bx * w, cy + by * d, min(w, d) * 0.15)
            }
        case "fu.washer":
            pen.rect(0, cy, w, d)
            pen.circle(0, cy, min(w, d) * 0.36)
            pen.circle(0, cy, min(w, d) * 0.26)
        case "fu.dishwasher":
            pen.rect(0, cy, w, d)
            pen.line(x0, y1 - 0.05, x1, y1 - 0.05)
            pen.text("DW", 0, cy, label)
        case "fu.fireplace":
            pen.rect(0, cy, w, d)
            pen.rect(0, cy + d * 0.12, w * 0.6, d * 0.5)
            var x = -w * 0.3
            while x < w * 0.3 { pen.line(x, cy - d * 0.13, min(x + 0.1, w * 0.3), cy + d * 0.37); x += 0.08 }
        case "fu.stairs":
            pen.rect(0, cy, w, d)
            let steps = max(2, Int(d / 0.28))
            for k in 1..<steps { let y = y0 + d * Double(k) / Double(steps); pen.line(x0, y, x1, y) }
            pen.line(0, y0 + 0.1, 0, y1 - 0.15)
            pen.poly([(-0.08, y1 - 0.3), (0, y1 - 0.12), (0.08, y1 - 0.3)])
            pen.text("UP", w * 0.22, y0 + 0.2, label * 0.9)
        default:
            pen.rect(0, cy, w, d)
            pen.line(x0, y0, x1, y1); pen.line(x0, y1, x1, y0)
            pen.text(cat.code, 0, cy, label)
        }
    }
}
