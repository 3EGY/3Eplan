import Foundation

/// Surface of a shape part: decides its colour and, in the app, how it shines (glow gives light, glass lets it through)
enum ShapeTone: String, CaseIterable {
    case body, accent, white, dark, metal, glass, glow, wood, fabric, cushion, ceramic, screen, stone, water

    /// Standard colour; body and accent come from the element and its network
    var standard: DrawingColor {
        switch self {
        case .body, .white: return DrawingColor(0.95, 0.95, 0.94)
        case .accent: return DrawingColor(0.85, 0.45, 0.05)
        case .dark: return DrawingColor(0.13, 0.13, 0.14)
        case .metal: return DrawingColor(0.74, 0.75, 0.77)
        case .glass: return DrawingColor(0.62, 0.76, 0.86)
        case .glow: return DrawingColor(1.0, 0.95, 0.80)
        case .wood: return DrawingColor(0.60, 0.42, 0.27)
        case .fabric: return DrawingColor(0.47, 0.52, 0.60)
        case .cushion: return DrawingColor(0.62, 0.66, 0.73)
        case .ceramic: return DrawingColor(0.97, 0.97, 0.97)
        case .screen: return DrawingColor(0.05, 0.05, 0.07)
        case .stone: return DrawingColor(0.80, 0.78, 0.74)
        case .water: return DrawingColor(0.68, 0.84, 0.93)
        }
    }

    var opacity: Double { self == .glass ? 0.55 : self == .water ? 0.8 : 1 }
}

/// One solid of an element's 3D shape, in the element's frame: x along the wall (or its turn), y toward the room (or its
/// front), z up. Wall elements: z = 0 at their centre height, y = 0 on the wall face. Ceiling elements: z = 0 at the
/// ceiling. Floor elements: z = 0 on the floor.
struct ShapePart: Equatable {
    enum Kind: Equatable {
        case box
        /// Round along this axis: size gives the two widths across and the length along it
        case cylinderX, cylinderY, cylinderZ
    }
    var kind: Kind
    var center: Vec3
    var size: Vec3
    var tone: ShapeTone
    /// Turn about the vertical axis, degrees (fan blades)
    var yaw: Double = 0
}

/// Shapes close to the real thing for every catalog element: plates with rockers and sockets, lights that glow, split
/// units, basins, toilets, beds with pillows, sofas with cushions. Built in plan metres for the 3D model (glTF, OBJ,
/// USDZ), the room viewer and the camera.
enum ItemShapes {
    /// The element's frame on the plan and the height its z = 0 stands at
    struct Frame {
        var origin: Vec2
        var u: Vec2
        var v: Vec2
        var baseZ: Double

        func point(_ p: Vec3) -> Vec3 {
            let q = origin + u * p.x + v * p.y
            return Vec3(q.x, q.y, baseZ + p.z)
        }

        var yaw: Double { atan2(u.y, u.x) }
    }

    static func frame(of item: PlanItem, in plan: FloorPlanData?) -> Frame {
        let place = PlanSymbolLibrary.placement(of: item, in: plan)
        let n = place.inward.length > 1e-9 ? place.inward.normalized : Vec2(0, 1)
        let u = Vec2(n.y, -n.x)
        let base = item.catalog.mount == .floor ? 0 : item.position.z
        return Frame(origin: place.origin, u: u, v: n, baseZ: base)
    }

    static func parts(for item: PlanItem) -> [ShapePart] {
        parts(typeId: item.typeId, size: item.resolvedSize, height: item.catalog.mount == .wall ? item.position.z : 0)
    }

    /// `height`: a wall element's centre above the floor (pedestals and legs reach down to it)
    static func parts(typeId id: String, size s: Vec3, height: Double = 1) -> [ShapePart] {
        var b = Builder()
        let w = max(s.x, 0.02), d = max(s.y, 0.01), h = max(s.z, 0.01)
        let cat = Catalog.item(id)
        switch id {
        // MARK: Switches and sockets: a plate on the wall and what is on it
        case "el.sw1", "el.sw2", "el.sw3", "el.sw2way", "el.swdim", "el.swac", "el.swheater", "el.swshutter", "el.bell":
            b.plate(w, h)
            if id == "el.swdim" {
                b.cyl(.cylinderY, 0, 0.016, 0, 0.045, 0.045, 0.014, .white)
                b.box(0, 0.024, 0.012, 0.004, 0.003, 0.012, .dark)
            } else if id == "el.bell" {
                b.cyl(.cylinderY, 0, 0.014, 0, 0.03, 0.03, 0.01, .accent)
            } else {
                let gangs = id == "el.sw2" ? 2 : id == "el.sw3" ? 3 : 1
                let gw = (w - 0.022) / Double(gangs)
                for g in 0..<gangs {
                    let x = -w / 2 + 0.011 + gw * (Double(g) + 0.5)
                    b.box(x, 0.016, 0, gw - 0.005, 0.008, h * 0.62, .white)
                    b.box(x, 0.0205, h * 0.22, 0.008, 0.001, 0.004, id == "el.swac" || id == "el.swheater" ? .accent : .dark)
                }
            }
        case "el.so1", "el.so2", "el.so16", "el.soac", "el.soheater", "el.socooker", "el.sousb", "el.sowp":
            b.plate(w, h)
            let outlets: [Double] = id == "el.so2" ? [-w / 4 + 0.005, w / 4 - 0.005] : [0]
            for x in outlets {
                b.cyl(.cylinderY, x, 0.0135, 0, 0.046, 0.046, 0.003, .white)
                b.cyl(.cylinderY, x - 0.0095, 0.0152, 0, 0.0055, 0.0055, 0.001, .dark)
                b.cyl(.cylinderY, x + 0.0095, 0.0152, 0, 0.0055, 0.0055, 0.001, .dark)
                if ["el.so16", "el.soac", "el.socooker", "el.soheater"].contains(id) {
                    b.cyl(.cylinderY, x, 0.0128, 0, 0.052, 0.052, 0.002, .accent)
                }
            }
            if id == "el.sousb" {
                b.box(-0.008, 0.0152, -0.022, 0.009, 0.001, 0.004, .dark)
                b.box(0.008, 0.0152, -0.022, 0.009, 0.001, 0.004, .dark)
            }
            if id == "el.sowp" { b.box(0, 0.03, 0, w * 0.92, 0.02, h * 0.9, .glass) }

        // MARK: Low current
        case "el.data", "el.datahigh", "el.tel":
            b.plate(w, h)
            b.box(0, 0.0145, 0, 0.018, 0.004, 0.016, .dark)
        case "el.tv", "el.tvhigh":
            b.plate(w, h)
            b.cyl(.cylinderY, 0, 0.018, 0, 0.014, 0.014, 0.01, .metal)
        case "el.intercom":
            b.box(0, 0.012, 0, w, 0.024, h, .body)
            b.cyl(.cylinderY, 0, 0.0245, h * 0.18, w * 0.5, w * 0.5, 0.002, .dark)
            b.box(0, 0.026, -h * 0.25, w * 0.3, 0.004, w * 0.2, .accent)
        case "el.router":
            b.box(0, d / 2, 0, w, d, h, .body)
            b.box(0, d + 0.001, h * 0.25, w * 0.8, 0.002, h * 0.12, .dark)
            b.cyl(.cylinderZ, -w * 0.35, d * 0.25, h / 2 + 0.08, 0.012, 0.012, 0.16, .dark)
            b.cyl(.cylinderZ, w * 0.35, d * 0.25, h / 2 + 0.08, 0.012, 0.012, 0.16, .dark)

        // MARK: Lighting
        case "el.lceil":
            b.cyl(.cylinderZ, 0, 0, -0.03, w * 2.5, w * 2.5, 0.06, .white)
            b.cyl(.cylinderZ, 0, 0, -0.061, w * 2.3, w * 2.3, 0.003, .glow)
        case "el.lspot":
            b.cyl(.cylinderZ, 0, 0, -0.005, w, w, 0.01, .metal)
            b.cyl(.cylinderZ, 0, 0, -0.011, w * 0.65, w * 0.65, 0.003, .glow)
        case "el.lchand":
            b.cyl(.cylinderZ, 0, 0, -0.02, 0.12, 0.12, 0.04, .metal)
            b.cyl(.cylinderZ, 0, 0, -h * 0.35, 0.02, 0.02, h * 0.6, .metal)
            b.cyl(.cylinderZ, 0, 0, -h * 0.68, w * 0.18, w * 0.18, 0.08, .metal)
            for k in 0..<6 {
                let a = Double(k) * .pi / 3
                let rx = w * 0.4 * cos(a), ry = w * 0.4 * sin(a)
                b.box(rx / 2, ry / 2, -h * 0.68, w * 0.4, 0.012, 0.012, .metal, yaw: a * 180 / .pi)
                b.cyl(.cylinderZ, rx, ry, -h * 0.62, 0.03, 0.03, 0.04, .metal)
                b.cyl(.cylinderZ, rx, ry, -h * 0.55, 0.055, 0.055, 0.1, .glow)
            }
        case "el.lpanel":
            b.box(0, 0, -h / 2, w, d, h, .white)
            b.box(0, 0, -h - 0.0015, w - 0.03, d - 0.03, 0.003, .glow)
        case "el.lstrip":
            b.box(0, 0, -h / 2, w, max(d, 0.012), h, .glow)
        case "el.lwall":
            b.cyl(.cylinderY, 0, 0.006, 0, 0.1, 0.1, 0.012, .metal)
            b.box(0, d * 0.3, 0, 0.02, d * 0.5, 0.02, .metal)
            b.cyl(.cylinderZ, 0, d * 0.62, 0, w, w * 0.8, h * 0.7, .glow)
        case "el.lout":
            b.box(0, d * 0.25, 0, w * 0.7, d * 0.5, h * 0.3, .dark)
            b.box(0, d * 0.6, 0, w * 0.6, d * 0.7, h * 0.8, .glass)
            b.cyl(.cylinderZ, 0, d * 0.6, 0, w * 0.3, w * 0.3, h * 0.4, .glow)
        case "el.emergency":
            b.box(0, d / 2, 0, w, d, h, .white)
            b.box(0, d + 0.001, 0, w * 0.8, 0.002, h * 0.5, .glow)
            b.box(w * 0.42, d + 0.002, 0, 0.012, 0.002, 0.012, .accent)
        case "el.camera":
            b.cyl(.cylinderZ, 0, 0, -0.012, 0.13, 0.13, 0.024, .white)
            b.cyl(.cylinderZ, 0, 0, -0.05, 0.095, 0.095, 0.055, .screen)
        case "el.smoke", "el.heat":
            b.cyl(.cylinderZ, 0, 0, -0.018, w * 0.85, w * 0.85, 0.036, .white)
            b.cyl(.cylinderZ, 0, 0, -0.037, w * 0.45, w * 0.45, 0.004, id == "el.smoke" ? .white : .accent)
            b.cyl(.cylinderZ, w * 0.25, 0, -0.037, 0.008, 0.008, 0.004, .accent)

        // MARK: Air
        case "el.acsplit":
            b.box(0, d / 2, 0, w, d, h, .body)
            b.box(0, d * 0.75, -h * 0.38, w * 0.86, d * 0.5, h * 0.16, .dark)
            b.box(0, d + 0.001, -h * 0.25, w * 0.84, 0.006, h * 0.05, .white)
            b.box(w * 0.33, d + 0.002, h * 0.15, 0.05, 0.002, 0.015, .screen)
        case "el.acwindow":
            b.box(0, 0, 0, w, d, h, .body)
            b.box(0, d / 2 + 0.001, 0, w * 0.88, 0.004, h * 0.78, .dark)
            for k in 0..<6 { b.box(0, d / 2 + 0.004, -h * 0.3 + Double(k) * h * 0.12, w * 0.86, 0.004, 0.01, .white) }
        case "el.accassette":
            b.box(0, 0, -h * 0.6 / 2, w * 0.9, d * 0.9, h * 0.6, .body)
            b.box(0, 0, -h * 0.6 - 0.008, w, d, 0.016, .white)
            b.box(0, 0, -h * 0.6 - 0.017, w * 0.45, d * 0.45, 0.002, .dark)
            for (x, y, sx, sy) in [(0.0, 0.36, 0.5, 0.06), (0, -0.36, 0.5, 0.06), (0.36, 0, 0.06, 0.5), (-0.36, 0, 0.06, 0.5)] {
                b.box(x * w, y * d, -h * 0.6 - 0.017, sx * w, sy * d, 0.002, .dark)
            }
        case "el.fan":
            b.cyl(.cylinderZ, 0, 0, -0.02, 0.08, 0.08, 0.04, .white)
            b.cyl(.cylinderZ, 0, 0, -0.14, 0.022, 0.022, 0.2, .metal)
            b.cyl(.cylinderZ, 0, 0, -0.29, 0.17, 0.17, 0.11, .white)
            let r = min(w, d) / 2
            for k in 0..<3 {
                let a = Double(k) * 120 + 90
                let c = cos(a * .pi / 180), sn = sin(a * .pi / 180)
                b.box(c * r * 0.55, sn * r * 0.55, -0.31, r * 0.85, 0.13, 0.008, .wood, yaw: a)
            }
        case "el.exhaust":
            b.box(0, 0.025, 0, w, 0.05, h, .white)
            b.cyl(.cylinderY, 0, 0.051, 0, w * 0.78, w * 0.78, 0.002, .dark)
            for k in 0..<5 { b.box(0, 0.053, -h * 0.3 + Double(k) * h * 0.15, w * 0.8, 0.003, 0.008, .white) }

        // MARK: Panels and boxes
        case "el.db":
            b.box(0, d / 2, 0, w, d, h, .body)
            b.box(0, d + 0.002, 0, w * 0.92, 0.004, h * 0.92, .white)
            b.box(0, d + 0.005, h * 0.15, w * 0.7, 0.002, h * 0.25, .glass)
            b.box(w * 0.38, d + 0.007, 0, 0.012, 0.006, 0.05, .dark)
        case "el.meter":
            b.box(0, d / 2, 0, w, d, h, .body)
            b.box(0, d + 0.002, h * 0.12, w * 0.6, 0.004, h * 0.32, .glass)
            b.box(0, d + 0.001, h * 0.12, w * 0.4, 0.002, h * 0.12, .screen)
        case "el.jb":
            b.box(0, 0, -h / 2, w, d, h, .white)
            b.box(0, 0, -h - 0.001, w * 0.9, d * 0.9, 0.002, .metal)

        // MARK: Water points and valves
        case "pl.cold", "pl.hot", "pl.bidet", "pl.washer", "pl.dishwasher":
            b.cyl(.cylinderY, 0, 0.003, 0, 0.06, 0.06, 0.006, .white)
            b.cyl(.cylinderY, 0, 0.025, 0, 0.022, 0.022, 0.04, .metal)
            b.cyl(.cylinderY, 0, 0.012, 0, 0.03, 0.03, 0.008, .accent)
            if id == "pl.washer" || id == "pl.dishwasher" {
                b.box(0, 0.045, 0.02, 0.012, 0.012, 0.04, .accent)
            }
        case "pl.mixer":
            b.box(0, 0.004, 0, w, 0.008, h, .metal)
            b.cyl(.cylinderY, -w * 0.3, 0.03, 0, 0.04, 0.04, 0.045, .metal)
            b.cyl(.cylinderY, w * 0.3, 0.03, 0, 0.04, 0.04, 0.045, .metal)
            b.box(0, 0.04, -h * 0.25, 0.025, 0.06, 0.02, .metal)
        case "pl.valve":
            b.cyl(.cylinderX, 0, d / 2, 0, 0.035, 0.035, w, .metal)
            b.cyl(.cylinderZ, 0, d / 2, 0.03, 0.012, 0.012, 0.03, .metal)
            b.box(0, d / 2, 0.048, w * 0.8, 0.018, 0.006, .accent)
        case "pl.drainwall":
            b.cyl(.cylinderY, 0, 0.004, 0, 0.08, 0.08, 0.008, .white)
            b.cyl(.cylinderY, 0, 0.0085, 0, 0.05, 0.05, 0.002, .dark)
        case "pl.floordrain":
            b.box(0, 0, 0.003, max(w, 0.12), max(d, 0.12), 0.006, .metal)
            for k in -2...2 { b.box(Double(k) * w * 0.15, 0, 0.0065, 0.006, d * 0.8, 0.001, .dark) }
        case "pl.manhole":
            b.box(0, 0, h / 2, w, d, h, .stone)
            b.box(0, 0, h + 0.003, w * 0.85, d * 0.85, 0.006, .metal)

        // MARK: Sanitary ware
        case "pl.wc":
            let tank = min(0.2, d * 0.3)
            b.box(0, -d / 2 + tank / 2, h + 0.19, w * 0.92, tank, 0.38, .ceramic)
            b.box(0, -d / 2 + tank / 2, h + 0.39, w * 0.96, tank + 0.01, 0.02, .ceramic)
            b.cyl(.cylinderZ, 0, tank / 2 + 0.02, h * 0.45, w * 0.55, (d - tank) * 0.6, h * 0.9, .ceramic)
            b.cyl(.cylinderZ, 0, tank / 2 + 0.04, h - 0.03, w * 0.95, (d - tank) * 0.95, 0.06, .ceramic)
            b.cyl(.cylinderZ, 0, tank / 2 + 0.04, h + 0.012, w * 0.97, (d - tank) * 0.97, 0.025, .white)
            b.box(w * 0.25, -d / 2 + tank / 2, h + 0.405, 0.04, 0.02, 0.008, .metal)
        case "pl.basin":
            b.box(0, d / 2, 0, w, d, h * 0.75, .ceramic)
            b.cyl(.cylinderZ, 0, d * 0.55, h * 0.375 + 0.002, w * 0.66, d * 0.62, 0.004, .water)
            // Pedestal from the floor to the basin
            b.cyl(.cylinderZ, 0, d * 0.25, -(height + h * 0.375) / 2, 0.16, 0.14, max(height - h * 0.375, 0.1), .ceramic)
            b.cyl(.cylinderZ, 0, d * 0.13, h * 0.375 + 0.06, 0.03, 0.03, 0.12, .metal)
            b.box(0, d * 0.2, h * 0.375 + 0.11, 0.022, 0.1, 0.02, .metal)
        case "pl.sink":
            // The counter and its cabinet, from the floor to the worktop
            b.box(0, (d + 0.1) / 2, (-height + h / 2 - 0.03) / 2, w + 0.2, d + 0.1, max(height + h / 2 - 0.03, 0.2), .body)
            b.box(0, d / 2, h / 2 - 0.015, w, d, 0.03, .metal)
            let bowls = w >= 0.75 ? 2 : 1
            let bw = (w * (bowls == 2 ? 0.6 : 0.7)) / Double(bowls)
            for k in 0..<bowls {
                let bx = bowls == 2 ? (Double(k) - 0.5) * (bw + 0.04) - w * 0.1 : 0
                b.box(bx, d * 0.54, h / 2 + 0.001, bw, d * 0.66, 0.002, .dark)
            }
            b.cyl(.cylinderZ, -w * 0.1, d * 0.1, h / 2 + 0.15, 0.03, 0.03, 0.3, .metal)
            b.box(-w * 0.1, d * 0.25, h / 2 + 0.29, 0.022, 0.28, 0.02, .metal)
        case "pl.shower":
            b.cyl(.cylinderY, 0, 0.15, 0, 0.02, 0.02, 0.3, .metal)
            b.cyl(.cylinderZ, 0, 0.3, -0.03, max(w, 0.15), max(w, 0.15), 0.025, .metal)
            b.cyl(.cylinderZ, 0, 0.3, -0.044, max(w, 0.15) * 0.85, max(w, 0.15) * 0.85, 0.003, .dark)
        case "pl.bathtub":
            b.box(0, 0, h / 2, w, d, h, .ceramic)
            b.box(0, 0, h - 0.015, w - 0.12, d - 0.12, 0.03, .water)
            b.box(-w / 2 + 0.12, 0, h + 0.1, 0.03, 0.03, 0.2, .metal)
        case "pl.showertray":
            b.box(0, 0, h / 2, w, d, h, .ceramic)
            b.cyl(.cylinderZ, 0, 0, h + 0.001, 0.08, 0.08, 0.002, .metal)
        case "pl.heater":
            b.cyl(.cylinderZ, 0, d / 2, 0, min(w, d), min(w, d), h, .body)
            b.cyl(.cylinderZ, 0, d / 2, h * 0.3, min(w, d) * 1.01, min(w, d) * 1.01, 0.02, .accent)
            b.cyl(.cylinderZ, -0.08, d / 2, -h / 2 - 0.08, 0.02, 0.02, 0.16, .metal)
            b.cyl(.cylinderZ, 0.08, d / 2, -h / 2 - 0.08, 0.02, 0.02, 0.16, .metal)
        case "pl.tank":
            b.cyl(.cylinderZ, 0, 0, h / 2, w, d, h, .body)
            b.cyl(.cylinderZ, 0, 0, h + 0.03, w * 0.4, d * 0.4, 0.06, .dark)
        case "pl.filter":
            b.box(0, 0.01, h * 0.42, w, 0.02, 0.05, .white)
            for k in -1...1 { b.cyl(.cylinderZ, Double(k) * w * 0.3, d * 0.55, -0.02, w * 0.26, w * 0.26, h * 0.8, .glass) }

        // MARK: Carpentry
        case "cp.wardrobe", "fu.storage":
            b.box(0, 0, h / 2 + 0.04, w, d, h - 0.08, .body)
            b.box(0, 0, 0.04, w - 0.04, d - 0.04, 0.08, .dark)
            let doors = max(1, Int((w / 0.5).rounded()))
            for k in 1..<doors { b.box(-w / 2 + w * Double(k) / Double(doors), d / 2 + 0.001, h / 2 + 0.04, 0.004, 0.002, h - 0.12, .dark) }
            for k in 0..<doors {
                let x = -w / 2 + w * (Double(k) + (k % 2 == 0 ? 0.85 : 0.15)) / Double(doors)
                b.box(x, d / 2 + 0.012, h * 0.5, 0.012, 0.02, min(0.25, h * 0.15), .metal)
            }
        case "cp.kitbase":
            b.box(0, -0.02, h / 2 + 0.05, w, d - 0.04, h - 0.1, .body)
            b.box(0, -0.04, 0.05, w, d - 0.1, 0.1, .dark)
            b.box(0, 0, h - 0.02, w, d + 0.02, 0.04, .stone)
            b.box(0, d / 2 - 0.039, h * 0.68, w * 0.4, 0.02, 0.012, .metal)
        case "cp.kitwall":
            b.box(0, d / 2, 0, w, d, h, .body)
            b.box(0, d + 0.001, 0, 0.004, 0.002, h - 0.02, .dark)
            b.box(-w * 0.12, d + 0.012, -h * 0.38, 0.012, 0.02, 0.1, .metal)
            b.box(w * 0.12, d + 0.012, -h * 0.38, 0.012, 0.02, 0.1, .metal)
        case "cp.vanity":
            b.box(0, 0, (h - 0.04) / 2, w, d, h - 0.04, .body)
            b.box(0, 0, h - 0.02, w + 0.02, d + 0.02, 0.04, .ceramic)
            b.cyl(.cylinderZ, 0, d * 0.05, h + 0.001, w * 0.6, d * 0.55, 0.002, .water)
            b.cyl(.cylinderZ, 0, -d * 0.35, h + 0.08, 0.03, 0.03, 0.16, .metal)
        case "cp.tvunit":
            b.box(0, 0, h / 2, w, d, h, .body)
            for k in 1..<3 { b.box(-w / 2 + w * Double(k) / 3, d / 2 + 0.001, h / 2, 0.004, 0.002, h - 0.04, .dark) }
        case "cp.shelf":
            b.box(0, d / 2, 0, w, d, max(h, 0.02), .body)
        case "cp.cladding":
            b.box(0, d / 2, 0, w, d, h, .body)
            var x = -w / 2 + 0.15
            while x < w / 2 - 0.05 { b.box(x, d + 0.001, 0, 0.006, 0.002, h, .dark); x += 0.15 }
        case "cp.curtain":
            b.box(0, d / 2, 0, w, d, h, .white)
            b.box(0, d * 0.6, -h / 2 - 0.6, w * 0.95, 0.02, 1.2, .fabric)

        // MARK: Furniture
        case "fu.sofa", "fu.armchair":
            let back = min(0.22, d * 0.26), arm = min(0.18, w * 0.12), seatH = min(0.45, h * 0.5)
            b.box(0, 0, seatH / 2 + 0.04, w, d, seatH - 0.08, .body)
            b.box(0, -d / 2 + back / 2, (h + 0.04) / 2, w, back, h - 0.04, .body)
            b.box(-w / 2 + arm / 2, 0, (seatH + 0.2) / 2 + 0.02, arm, d, seatH + 0.2 - 0.04, .body)
            b.box(w / 2 - arm / 2, 0, (seatH + 0.2) / 2 + 0.02, arm, d, seatH + 0.2 - 0.04, .body)
            let seat = w - 2 * arm
            let n = max(1, Int((seat / 0.65).rounded()))
            for k in 0..<n {
                let x = -w / 2 + arm + seat * (Double(k) + 0.5) / Double(n)
                b.box(x, back / 2, seatH + 0.05, seat / Double(n) - 0.01, d - back - 0.02, 0.1, .cushion)
                b.box(x, -d / 2 + back + 0.07, seatH + 0.26, seat / Double(n) - 0.02, 0.14, max(h - seatH - 0.3, 0.15), .cushion)
            }
            for (sx, sy) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                b.box(sx * (w / 2 - 0.06), sy * (d / 2 - 0.06), 0.02, 0.04, 0.04, 0.04, .dark)
            }
        case "fu.coffeetable", "fu.diningtable", "fu.desk":
            b.box(0, 0, h - 0.02, w, d, 0.04, id == "fu.desk" ? .body : .wood)
            for (sx, sy) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                b.box(sx * (w / 2 - 0.05), sy * (d / 2 - 0.05), (h - 0.04) / 2, 0.05, 0.05, h - 0.04, id == "fu.desk" ? .metal : .wood)
            }
            if id == "fu.coffeetable" { b.box(0, 0, h * 0.3, w - 0.1, d - 0.1, 0.02, .wood) }
        case "fu.chair":
            let seatH = min(0.46, h * 0.5)
            b.box(0, 0.02, seatH, w, d - 0.04, 0.04, .body)
            for (sx, sy) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                b.box(sx * (w / 2 - 0.03), sy * (d / 2 - 0.03), (seatH - 0.02) / 2, 0.03, 0.03, seatH - 0.02, .wood)
            }
            b.box(0, -d / 2 + 0.02, (seatH + h) / 2, w, 0.03, h - seatH, .body)
        case "fu.tv":
            b.box(0, 0, h * 0.55, w, 0.04, h * 0.85, .screen)
            b.box(0, 0.021, h * 0.55, w * 0.97, 0.001, h * 0.8, .dark)
            b.box(0, 0, 0.06, w * 0.3, max(d, 0.2), 0.02, .dark)
            b.box(0, 0, 0.11, 0.06, 0.03, 0.1, .dark)
        case "fu.bed", "fu.bedsingle":
            let frameH = min(0.28, h * 0.55)
            b.box(0, 0, frameH / 2, w, d, frameH, .wood)
            b.box(0, 0.02, frameH + 0.1, w - 0.04, d - 0.08, 0.2, .white)
            b.box(0, -d / 2 + 0.04, 0.5, w + 0.04, 0.08, 1.0, .body)
            let pillows = id == "fu.bed" && w > 1.2 ? 2 : 1
            let pw = (w - 0.2) / Double(pillows) - (pillows == 2 ? 0.05 : 0)
            for k in 0..<pillows {
                let px = pillows == 2 ? (k == 0 ? -1.0 : 1.0) * (pw / 2 + 0.025) : 0
                b.box(px, -d / 2 + 0.26, frameH + 0.25, pw, 0.3, 0.12, .white)
            }
            b.box(0, d * 0.12, frameH + 0.215, w - 0.02, d * 0.66, 0.035, .cushion)
        case "fu.nightstand", "fu.dresser":
            b.box(0, 0, h / 2, w, d, h, .wood)
            b.box(0, d / 2 + 0.001, h * 0.7, w - 0.04, 0.002, 0.004, .dark)
            b.box(0, d / 2 + 0.012, h * 0.8, w * 0.2, 0.02, 0.015, .metal)
            if id == "fu.nightstand" {
                b.cyl(.cylinderZ, 0, 0, h + 0.15, 0.03, 0.03, 0.3, .metal)
                b.cyl(.cylinderZ, 0, 0, h + 0.32, 0.22, 0.22, 0.18, .glow)
            } else {
                b.box(0, -d / 2 + 0.02, h + 0.45, w * 0.7, 0.02, 0.8, .glass)
            }
        case "fu.fridge":
            b.box(0, 0, h / 2, w, d, h, .body)
            b.box(0, d / 2 + 0.001, h * 0.68, w, 0.002, 0.008, .dark)
            b.box(-w / 2 + 0.06, d / 2 + 0.02, h * 0.82, 0.02, 0.03, 0.25, .metal)
            b.box(-w / 2 + 0.06, d / 2 + 0.02, h * 0.45, 0.02, 0.03, 0.4, .metal)
        case "fu.oven":
            b.box(0, 0, h / 2, w, d, h, .body)
            b.box(0, d / 2 + 0.001, h * 0.42, w * 0.8, 0.002, h * 0.45, .screen)
            b.box(0, d / 2 + 0.02, h * 0.7, w * 0.6, 0.02, 0.02, .metal)
            for (bx, by) in [(-0.25, -0.22), (0.25, -0.22), (-0.25, 0.22), (0.25, 0.22)] {
                b.cyl(.cylinderZ, bx * w, by * d, h + 0.01, min(w, d) * 0.22, min(w, d) * 0.22, 0.02, .dark)
            }
        case "fu.washer", "fu.dishwasher":
            b.box(0, 0, h / 2, w, d, h, .body)
            b.box(0, d / 2 + 0.001, h - 0.06, w * 0.9, 0.002, 0.08, .screen)
            if id == "fu.washer" {
                b.cyl(.cylinderY, 0, d / 2 + 0.015, h * 0.45, w * 0.6, w * 0.6, 0.03, .metal)
                b.cyl(.cylinderY, 0, d / 2 + 0.032, h * 0.45, w * 0.45, w * 0.45, 0.004, .glass)
            } else {
                b.box(0, d / 2 + 0.02, h * 0.78, w * 0.5, 0.02, 0.02, .metal)
            }
        case "fu.fireplace":
            b.box(0, 0, h / 2, w, d, h, .stone)
            b.box(0, d / 2 + 0.001, h * 0.4, w * 0.6, 0.002, h * 0.5, .screen)
            b.box(0, 0.05, h + 0.03, w + 0.1, d + 0.1, 0.06, .wood)
        case "fu.stairs":
            let steps = max(2, Int(h / 0.17))
            for k in 0..<steps {
                let y = -d / 2 + d * (Double(k) + 0.5) / Double(steps)
                let top = h * Double(k + 1) / Double(steps)
                b.box(0, y, top / 2, w, d / Double(steps), top, .stone)
            }
        default:
            switch cat.mount {
            case .floor: b.box(0, 0, h / 2, w, d, h, .body)
            case .ceiling: b.box(0, 0, -h / 2, w, d, h, .body)
            case .wall: b.box(0, d / 2, 0, w, d, h, .body)
            }
        }
        return b.parts
    }

    /// The colour of a tone on an element: body from Settings (or the element's standard), accent from its network
    static func color(_ tone: ShapeTone, typeId: String, accent: DrawingColor) -> DrawingColor {
        switch tone {
        case .body: return TradeLook.current.bodyColor(typeId) ?? standardBody(typeId)
        case .accent: return accent
        default: return tone.standard
        }
    }

    static func standardBody(_ typeId: String) -> DrawingColor {
        switch typeId {
        case "el.db", "el.meter": return DrawingColor(0.62, 0.64, 0.67)
        case "el.router": return DrawingColor(0.18, 0.19, 0.21)
        case "pl.tank": return DrawingColor(0.20, 0.34, 0.58)
        case "pl.sink": return DrawingColor(0.90, 0.89, 0.86)
        case "cp.kitbase", "cp.kitwall", "cp.vanity": return DrawingColor(0.90, 0.89, 0.86)
        case "cp.wardrobe", "cp.tvunit", "cp.shelf", "cp.cladding", "fu.storage", "fu.desk": return DrawingColor(0.62, 0.45, 0.30)
        case "fu.sofa", "fu.armchair": return DrawingColor(0.42, 0.47, 0.56)
        case "fu.bed", "fu.bedsingle": return DrawingColor(0.50, 0.36, 0.26)
        case "fu.chair": return DrawingColor(0.55, 0.40, 0.28)
        case "fu.fridge", "fu.oven", "fu.washer", "fu.dishwasher": return DrawingColor(0.90, 0.91, 0.92)
        case "fu.other": return DrawingColor(0.70, 0.66, 0.60)
        default: return ShapeTone.body.standard
        }
    }

    /// Builds parts with short calls
    private struct Builder {
        var parts: [ShapePart] = []

        mutating func box(_ x: Double, _ y: Double, _ z: Double, _ sx: Double, _ sy: Double, _ sz: Double, _ tone: ShapeTone, yaw: Double = 0) {
            guard sx > 0, sy > 0, sz > 0 else { return }
            parts.append(ShapePart(kind: .box, center: Vec3(x, y, z), size: Vec3(sx, sy, sz), tone: tone, yaw: yaw))
        }

        /// Cylinder: a, b the widths across, l the length along `axis`
        mutating func cyl(_ axis: ShapePart.Kind, _ x: Double, _ y: Double, _ z: Double, _ a: Double, _ b: Double, _ l: Double, _ tone: ShapeTone) {
            guard a > 0, b > 0, l > 0 else { return }
            let size: Vec3
            switch axis {
            case .cylinderX: size = Vec3(l, a, b)
            case .cylinderY: size = Vec3(a, l, b)
            default: size = Vec3(a, b, l)
            }
            parts.append(ShapePart(kind: axis, center: Vec3(x, y, z), size: size, tone: tone))
        }

        /// A wall plate standing out 1.2 cm
        mutating func plate(_ w: Double, _ h: Double) {
            box(0, 0.006, 0, w, 0.012, h, .white)
        }
    }
}

// MARK: - Meshes

extension Model3D.Part {
    /// A cylinder (or elliptic cylinder) along `axis` through `center`; `across` is the direction of the first width
    mutating func addCylinder(center: Vec3, axis: Vec3, across: Vec3, length: Double, widthA: Double, widthB: Double, segments: Int = 18) {
        guard length > 0, widthA > 0, widthB > 0 else { return }
        let n = axis.length > 0 ? axis * (1 / axis.length) : Vec3(0, 0, 1)
        var a = across - n * (across.x * n.x + across.y * n.y + across.z * n.z)
        a = a.length > 1e-9 ? a * (1 / a.length) : (abs(n.z) < 0.9 ? Vec3(0, 0, 1) : Vec3(1, 0, 0))
        let bDir = Vec3(n.y * a.z - n.z * a.y, n.z * a.x - n.x * a.z, n.x * a.y - n.y * a.x)
        let base = positions.count
        let half = n * (length / 2)
        for end in [center - half, center + half] {
            for k in 0..<segments {
                let t = Double(k) / Double(segments) * 2 * .pi
                positions.append(end + a * (cos(t) * widthA / 2) + bDir * (sin(t) * widthB / 2))
            }
        }
        let c0 = positions.count
        positions.append(center - half)
        positions.append(center + half)
        for k in 0..<segments {
            let j = (k + 1) % segments
            indices += [base + k, base + j, base + segments + j, base + k, base + segments + j, base + segments + k]
            indices += [c0, base + j, base + k]
            indices += [c0 + 1, base + segments + k, base + segments + j]
        }
    }

    /// One shape part placed on the plan
    mutating func add(_ part: ShapePart, in frame: ItemShapes.Frame) {
        let center = frame.point(part.center)
        let u3 = Vec3(frame.u.x, frame.u.y, 0), v3 = Vec3(frame.v.x, frame.v.y, 0), up = Vec3(0, 0, 1)
        switch part.kind {
        case .box:
            addBox(center: center, size: part.size, yaw: frame.yaw + part.yaw * .pi / 180)
        case .cylinderX:
            addCylinder(center: center, axis: u3, across: v3, length: part.size.x, widthA: part.size.y, widthB: part.size.z)
        case .cylinderY:
            addCylinder(center: center, axis: v3, across: u3, length: part.size.y, widthA: part.size.x, widthB: part.size.z)
        case .cylinderZ:
            addCylinder(center: center, axis: up, across: u3, length: part.size.z, widthA: part.size.x, widthB: part.size.y)
        }
    }
}

extension ItemShapes {
    /// The element's shape as meshes on the plan (z up), one per tone
    static func meshes(for item: PlanItem, in plan: FloorPlanData?) -> [(tone: ShapeTone, part: Model3D.Part)] {
        let frame = frame(of: item, in: plan)
        var byTone: [ShapeTone: Model3D.Part] = [:]
        var order: [ShapeTone] = []
        for p in parts(for: item) {
            if byTone[p.tone] == nil {
                byTone[p.tone] = Model3D.Part(name: "", group: "", material: 0)
                order.append(p.tone)
            }
            byTone[p.tone]?.add(p, in: frame)
        }
        return order.compactMap { t in byTone[t].map { (t, $0) } }
    }
}
