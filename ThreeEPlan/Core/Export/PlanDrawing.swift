import Foundation

/// RGB 0…1, shared by the PDF writer (true colour) and the DXF writer (layer colour index next to it).
struct DrawingColor: Hashable {
    var r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    /// Mixed with white: amount 1 = the colour itself, 0 = white
    func tint(_ amount: Double) -> DrawingColor {
        DrawingColor(1 - (1 - r) * amount, 1 - (1 - g) * amount, 1 - (1 - b) * amount)
    }
}

/// One CAD layer. The same id is used in the DXF layer table and in the PDF layers panel.
struct DrawingLayer: Hashable, Identifiable {
    /// CAD name (ASCII), e.g. A-WALL, E-POWER-NEW
    let id: String
    let title: String
    /// Group shown in the PDF layers panel: architecture or the trade
    let section: String
    let color: DrawingColor
    /// AutoCAD colour index
    let aci: Int
    /// Hundredths of a millimetre
    let lineWeight: Int
    /// How strongly closed shapes are filled in the PDF (0 = outline only)
    let fill: Double
    /// nil for architecture and the sheet
    let trade: Trade?
}

enum DrawingTextAlign: Equatable { case left, center, right }

/// Geometry in plan metres (Y up). Angles in degrees, counter-clockwise.
enum DrawingShape: Equatable {
    case line(Vec2, Vec2)
    case polyline([Vec2], closed: Bool, filled: Bool)
    case circle(Vec2, radius: Double, filled: Bool)
    case arc(Vec2, radius: Double, start: Double, end: Double)
    case text(String, at: Vec2, height: Double, angle: Double, align: DrawingTextAlign)
}

/// The full drawing: every layer of the architecture and of all trades, plus the stamp.
/// Built once and written as DXF and as layered PDF, so both files carry exactly the same layers.
struct PlanDrawing {
    var layers: [DrawingLayer]
    var shapes: [String: [DrawingShape]] = [:]
    var bounds: (min: Vec2, max: Vec2)
    var stamp: ExportStamp

    func shapes(in layerId: String) -> [DrawingShape] { shapes[layerId] ?? [] }
    var usedLayers: [DrawingLayer] { layers.filter { !shapes(in: $0.id).isEmpty } }
    var shapeCount: Int { shapes.values.reduce(0) { $0 + $1.count } }

    /// Trades that have something on the drawing, in catalog order
    var tradesWithContent: [Trade] {
        Trade.allCases.filter { t in layers.contains { $0.trade == t && !shapes(in: $0.id).isEmpty } }
    }

    mutating func add(_ layerId: String, _ shape: DrawingShape) {
        shapes[layerId, default: []].append(shape)
    }
}

// MARK: - Layers

enum PlanLayers {
    static let floor = "A-FLOOR", wall = "A-WALL", column = "A-COLUMN", door = "A-DOOR", window = "A-WINDOW",
               opening = "A-OPENING", roomText = "A-ROOM-TEXT", dimension = "A-DIM", note = "A-NOTE", north = "A-NORTH",
               finish = "F-FINISH", sheet = "3E-SHEET"

    static var architecture: String { tr("Architecture", "معماري") }

    /// Architecture, then every network of every trade split into existing / proposed, its routes, and the finishes.
    static var all: [DrawingLayer] {
        let a = architecture
        var list = [
            DrawingLayer(id: floor, title: tr("Floors", "الأرضيات"), section: a, color: DrawingColor(0.55, 0.57, 0.60), aci: 8, lineWeight: 13, fill: 0.12, trade: nil),
            DrawingLayer(id: wall, title: tr("Walls", "الحوائط"), section: a, color: DrawingColor(0.15, 0.15, 0.17), aci: 7, lineWeight: 50, fill: 0.85, trade: nil),
            DrawingLayer(id: column, title: tr("Columns", "الأعمدة"), section: a, color: DrawingColor(0.25, 0.25, 0.40), aci: 250, lineWeight: 35, fill: 0.7, trade: nil),
            DrawingLayer(id: door, title: tr("Doors", "الأبواب"), section: a, color: DrawingColor(0.18, 0.55, 0.34), aci: 3, lineWeight: 25, fill: 0, trade: nil),
            DrawingLayer(id: window, title: tr("Windows", "الشبابيك"), section: a, color: DrawingColor(0.10, 0.45, 0.90), aci: 5, lineWeight: 25, fill: 0, trade: nil),
            DrawingLayer(id: opening, title: tr("Openings", "الفتحات"), section: a, color: DrawingColor(0.50, 0.50, 0.50), aci: 9, lineWeight: 18, fill: 0, trade: nil),
            DrawingLayer(id: roomText, title: tr("Room names and areas", "أسماء الغرف والمساحات"), section: a, color: DrawingColor(0.05, 0.05, 0.05), aci: 7, lineWeight: 13, fill: 0, trade: nil),
            DrawingLayer(id: dimension, title: tr("Wall dimensions", "أبعاد الحوائط"), section: a, color: DrawingColor(0.10, 0.35, 0.75), aci: 150, lineWeight: 13, fill: 0, trade: nil),
            DrawingLayer(id: note, title: tr("Notes and measurements", "الملاحظات والقياسات"), section: a, color: DrawingColor(0.95, 0.50, 0.05), aci: 30, lineWeight: 13, fill: 0, trade: nil),
            DrawingLayer(id: north, title: tr("North arrow", "سهم الشمال"), section: a, color: DrawingColor(0.80, 0.10, 0.10), aci: 1, lineWeight: 25, fill: 0.9, trade: nil),
        ]
        for trade in Trade.allCases {
            if trade == .finishes {
                list.append(DrawingLayer(id: finish, title: tr("Room finishes", "تشطيبات الغرف"), section: trade.title,
                                         color: DrawingColor(0.55, 0.30, 0.75), aci: 200, lineWeight: 13, fill: 0, trade: .finishes))
                continue
            }
            for network in networks(of: trade) {
                for status in ItemStatus.allCases {
                    list.append(DrawingLayer(id: itemLayerId(trade: trade, network: network, status: status),
                                             title: networkTitle(trade, network) + " – " + status.title, section: trade.title,
                                             color: status == .existing ? existingColor : color(trade, network),
                                             aci: status == .existing ? 94 : aci(trade, network), lineWeight: 25, fill: 0.12, trade: trade))
                }
                if network.isRoutable {
                    list.append(DrawingLayer(id: routeLayerId(network), title: networkTitle(trade, network) + " – " + tr("routes", "المسارات"),
                                             section: trade.title, color: color(trade, network), aci: aci(trade, network),
                                             lineWeight: 35, fill: 0, trade: trade))
                }
            }
        }
        return list
    }

    /// The title block of the DXF
    static var sheetLayer: DrawingLayer {
        DrawingLayer(id: sheet, title: tr("Sheet and stamp", "اللوحة والختم"), section: tr("Sheet", "اللوحة"),
                     color: DrawingColor(0, 0, 0), aci: 7, lineWeight: 25, fill: 0, trade: nil)
    }

    /// Networks used by the catalog items of a trade, in a fixed order
    static func networks(of trade: Trade) -> [SystemLayer] {
        SystemLayer.routable(for: trade) + [.none]
    }

    static func itemLayerId(trade: Trade, network: SystemLayer, status: ItemStatus) -> String {
        "\(code(trade, network))-\(status == .existing ? "EXIST" : "NEW")"
    }

    static func itemLayerId(_ item: PlanItem) -> String {
        itemLayerId(trade: item.trade, network: item.layer.trade == item.trade ? item.layer : .none, status: item.status)
    }

    static func routeLayerId(_ network: SystemLayer) -> String {
        "\(code(network.trade ?? .electrical, network))-ROUTE"
    }

    private static func code(_ trade: Trade, _ network: SystemLayer) -> String {
        switch network {
        case .power: return "E-POWER"
        case .lighting: return "E-LIGHT"
        case .data: return "E-DATA"
        case .fire: return "E-FIRE"
        case .camera: return "E-CCTV"
        case .coldWater: return "P-COLD"
        case .hotWater: return "P-HOT"
        case .drain: return "P-DRAIN"
        case .none:
            switch trade {
            case .electrical: return "E-GENERAL"
            case .plumbing: return "P-FIXTURE"
            case .finishes: return "F-GENERAL"
            case .carpentry: return "C-JOINERY"
            case .furniture: return "I-FURNITURE"
            }
        }
    }

    private static func networkTitle(_ trade: Trade, _ network: SystemLayer) -> String {
        network == .none ? trade.title : trade.title + " – " + network.title
    }

    static let existingColor = DrawingColor(0.20, 0.55, 0.30)

    private static func color(_ trade: Trade, _ network: SystemLayer) -> DrawingColor {
        switch network {
        case .power: return DrawingColor(0.78, 0.15, 0.14)
        case .lighting: return DrawingColor(0.80, 0.50, 0.02)
        case .data: return DrawingColor(0.10, 0.32, 0.78)
        case .fire: return DrawingColor(0.76, 0.28, 0.04)
        case .camera: return DrawingColor(0.49, 0.22, 0.70)
        case .coldWater: return DrawingColor(0.05, 0.55, 0.85)
        case .hotWater: return DrawingColor(0.85, 0.25, 0.25)
        case .drain: return DrawingColor(0.40, 0.40, 0.40)
        case .none:
            switch trade {
            case .electrical: return DrawingColor(0.85, 0.45, 0.05)
            case .plumbing: return DrawingColor(0.10, 0.45, 0.85)
            case .finishes: return DrawingColor(0.55, 0.30, 0.75)
            case .carpentry: return DrawingColor(0.55, 0.36, 0.20)
            case .furniture: return DrawingColor(0.15, 0.55, 0.45)
            }
        }
    }

    private static func aci(_ trade: Trade, _ network: SystemLayer) -> Int {
        switch network {
        case .power: return 1
        case .lighting: return 40
        case .data: return 5
        case .fire: return 20
        case .camera: return 6
        case .coldWater: return 4
        case .hotWater: return 240
        case .drain: return 8
        case .none:
            switch trade {
            case .electrical: return 30
            case .plumbing: return 150
            case .finishes: return 200
            case .carpentry: return 32
            case .furniture: return 112
            }
        }
    }
}

// MARK: - Building the drawing

extension PlanDrawing {
    static func build(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp) -> PlanDrawing {
        let b = plan.bounds
        var d = PlanDrawing(layers: PlanLayers.all, bounds: (b.min - Vec2(1, 1), b.max + Vec2(1, 1)), stamp: stamp)
        d.addArchitecture(plan)
        d.addTrades(plan, design)
        d.addNorth(plan)
        return d
    }

    /// A north arrow beside the plan's top-right corner, when the compass readings agree well enough
    private mutating func addNorth(_ plan: FloorPlanData) {
        guard let north = plan.north, north.isReliable, let u = north.unit else { return }
        let b = plan.bounds
        let c = Vec2(b.max.x + 0.55, b.max.y - 0.55)
        let side = u.perpendicular
        let tip = c + u * 0.4, tail = c - u * 0.4
        add(PlanLayers.north, .circle(c, radius: 0.45, filled: false))
        add(PlanLayers.north, .polyline([tip, c + side * 0.13, c - side * 0.13], closed: true, filled: true))
        add(PlanLayers.north, .line(c, tail))
        add(PlanLayers.north, .text("N", at: tip + u * 0.22, height: 0.18, angle: 0, align: .center))
    }

    /// Angle in degrees that keeps text readable (never upside down)
    static func readable(_ a: Vec2, _ b: Vec2) -> Double {
        var angle = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
        if angle > 90.0001 { angle -= 180 }
        if angle <= -90 { angle += 180 }
        return angle
    }

    private static func mm(_ m: Double) -> String { Fmt.mm(m) }

    private mutating func addArchitecture(_ plan: FloorPlanData) {
        // Floors
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            add(PlanLayers.floor, .polyline(room.floorPolygon, closed: true, filled: true))
        }

        // Walls: the wall body (room face → outside), broken at doors, windows and openings
        for w in plan.walls where w.length > 1e-4 {
            let off = w.outward * w.thickness
            var cuts = plan.openings(on: w.id).map { o -> (Double, Double) in
                (max(0, o.centerOffset - o.width / 2), min(w.length, o.centerOffset + o.width / 2))
            }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
            var merged: [(Double, Double)] = []
            for c in cuts {
                if let last = merged.last, c.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, c.1) } else { merged.append(c) }
            }
            cuts = merged
            var t = 0.0
            for (a, e) in cuts + [(w.length, w.length)] {
                if a - t > 1e-4 {
                    let p0 = w.start + w.direction * t, p1 = w.start + w.direction * a
                    add(PlanLayers.wall, .polyline([p0, p1, p1 + off, p0 + off], closed: true, filled: true))
                }
                t = max(t, e)
            }
        }

        // Columns
        for c in plan.columns {
            let u = Vec2(cos(c.yaw), sin(c.yaw)), v = u.perpendicular
            let hw = c.width / 2, hd = c.depth / 2
            add(PlanLayers.column, .polyline([c.center - u * hw - v * hd, c.center + u * hw - v * hd,
                                              c.center + u * hw + v * hd, c.center - u * hw + v * hd], closed: true, filled: true))
        }

        // Doors, windows and openings
        for o in plan.openings {
            guard let w = plan.wall(o.wallId), let (p0, p1) = plan.segment(of: o) else { continue }
            let t = w.thickness
            let layer = o.kind == .door ? PlanLayers.door : o.kind == .window ? PlanLayers.window : PlanLayers.opening
            func along(_ a: Double, _ b: Double, at f: Double) {
                let shift = w.outward * (t * f)
                add(layer, .line(p0 + (p1 - p0) * a + shift, p0 + (p1 - p0) * b + shift))
            }
            // Jambs
            add(layer, .line(p0, p0 + w.outward * t))
            add(layer, .line(p1, p1 + w.outward * t))

            switch (o.kind, o.style) {
            case (.door, .slidingDoor):
                along(0, 0.55, at: 0.3)
                along(0.45, 1, at: 0.7)
            case (.door, .foldingDoor):
                let hingeLeft = (o.hinge ?? .left) == .left
                let left = w.leftDirection
                let center = (p0 + p1) * 0.5
                let halfWidth: Double = o.width * 0.5
                let hingeOffset: Double = hingeLeft ? halfWidth : -halfWidth
                let hingeP: Vec2 = center + left * hingeOffset
                let across: Vec2 = left * (hingeLeft ? -1.0 : 1.0)
                let pts: [Vec2] = (0...4).map { (i: Int) -> Vec2 in
                    let step: Double = halfWidth * Double(i) / 4.0
                    let foldDepth: Double = (i % 2 == 1) ? (o.width * 0.12) : 0.0
                    let alongPoint: Vec2 = hingeP + across * step
                    let depthOffset: Vec2 = w.outward * foldDepth
                    return alongPoint - depthOffset
                }
                add(layer, .polyline(pts, closed: false, filled: false))
            case (.door, _):
                let hingeLeft = (o.hinge ?? .left) == .left
                let outward = o.opensOutward ?? false
                let left = w.leftDirection
                let center = (p0 + p1) * 0.5
                let face = outward ? w.outward * t : Vec2(0, 0)
                let hingeP = center + left * (hingeLeft ? o.width / 2 : -o.width / 2) + face
                let freeP = center - left * (hingeLeft ? o.width / 2 : -o.width / 2) + face
                let swing = outward ? w.outward : w.outward * -1
                let leafEnd = hingeP + swing * o.width
                add(layer, .line(hingeP, leafEnd))
                let a0 = atan2(leafEnd.y - hingeP.y, leafEnd.x - hingeP.x) * 180 / .pi
                let a1 = atan2(freeP.y - hingeP.y, freeP.x - hingeP.x) * 180 / .pi
                var delta = a1 - a0
                while delta > 180 { delta -= 360 }
                while delta < -180 { delta += 360 }
                add(layer, delta >= 0 ? .arc(hingeP, radius: o.width, start: a0, end: a0 + delta)
                                     : .arc(hingeP, radius: o.width, start: a1, end: a1 - delta))
            case (.window, .slidingWindow):
                along(0, 1, at: 0)
                along(0, 1, at: 1)
                along(0, 0.55, at: 0.35)
                along(0.45, 1, at: 0.65)
            case (.window, .fixedWindow):
                along(0, 1, at: 0)
                along(0, 1, at: 1)
                along(0, 1, at: 0.5)
            case (.window, _):
                for f in [0.0, 0.5, 1.0] { along(0, 1, at: f) }
            case (.opening, _):
                along(0, 1, at: 0.5)
            }

            let label = o.kind == .window
                ? "\(o.id) \(Self.mm(o.width))x\(Self.mm(o.height)) " + tr("sill ", "جلسة ") + Self.mm(o.sillHeight)
                : "\(o.id) \(Self.mm(o.width))x\(Self.mm(o.height))"
            add(layer, .text(label, at: (p0 + p1) * 0.5 - w.outward * 0.16, height: 0.08,
                             angle: Self.readable(p0, p1), align: .center))
        }

        // Wall lengths: dimension line outside the wall with extension lines and ticks
        for w in plan.walls where w.length >= 0.05 {
            let n = w.outward
            let face = w.thickness
            let gap = face + 0.3
            let a = w.start + n * gap, b = w.end + n * gap
            add(PlanLayers.dimension, .line(w.start + n * (face + 0.05), a + n * 0.06))
            add(PlanLayers.dimension, .line(w.end + n * (face + 0.05), b + n * 0.06))
            add(PlanLayers.dimension, .line(a, b))
            let tick = (w.direction + n) * (0.05 / 1.4142)
            for p in [a, b] { add(PlanLayers.dimension, .line(p - tick, p + tick)) }
            var label = Self.mm(w.length)
            if let measured = w.measuredLength { label += tr(" (measured ", " (فعلي ") + Self.mm(measured) + ")" }
            if let h = plan.differingWallHeight(w) { label += tr(" H ", " ع ") + Self.mm(h) }
            add(PlanLayers.dimension, .text(label, at: (a + b) * 0.5 + n * 0.09, height: 0.1,
                                            angle: Self.readable(a, b), align: .center))
        }

        // Room names and areas
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            let c = Geo.centroid(room.floorPolygon)
            add(PlanLayers.roomText, .text(room.name, at: c + Vec2(0, 0.16), height: 0.22, angle: 0, align: .center))
            add(PlanLayers.roomText, .text("\(Fmt.area(room.area)) " + tr("m²", "م²") + " · " + tr("H ", "ارتفاع ") + Self.mm(room.height),
                                           at: c - Vec2(0, 0.12), height: 0.11, angle: 0, align: .center))
        }

        // Notes and tape measurements
        for ann in plan.annotations {
            switch ann.kind {
            case .note:
                add(PlanLayers.note, .circle(ann.position.xy, radius: 0.12, filled: true))
                add(PlanLayers.note, .text("\(ann.number)", at: ann.position.xy, height: 0.1, angle: 0, align: .center))
                if !ann.text.isEmpty {
                    add(PlanLayers.note, .text(String(ann.text.prefix(60)), at: ann.position.xy + Vec2(0.18, 0), height: 0.08, angle: 0, align: .left))
                }
            case .measurement:
                guard let end = ann.endPosition else { continue }
                let a = ann.position.xy, b = end.xy
                add(PlanLayers.note, .line(a, b))
                add(PlanLayers.note, .text(Self.mm(ann.distance ?? (b - a).length), at: (a + b) * 0.5 + Vec2(0, 0.08),
                                           height: 0.09, angle: Self.readable(a, b), align: .center))
            }
        }
    }

    private mutating func addTrades(_ plan: FloorPlanData, _ design: TradeDesign) {
        // Routes (conduits and pipes) under the element symbols
        for route in design.routes where route.layer.isRoutable {
            let path = route.horizontalPath(in: design)
            guard path.count >= 2 else { continue }
            let layer = PlanLayers.routeLayerId(route.layer)
            add(layer, .polyline(path, closed: false, filled: false))
            add(layer, .text("\(route.code) Ø\(route.diameterMM)", at: (path[0] + path[1]) * 0.5 + Vec2(0, 0.1),
                             height: 0.08, angle: Self.readable(path[0], path[1]), align: .center))
        }

        for item in design.items {
            let layer = PlanLayers.itemLayerId(item)
            let p = item.position.xy
            if item.catalog.mount == .floor {
                let size = item.resolvedSize
                let a = item.rotation * .pi / 180
                let u = Vec2(cos(a), sin(a)), v = u.perpendicular
                let hw = size.x / 2, hd = size.y / 2
                add(layer, .polyline([p - u * hw - v * hd, p + u * hw - v * hd, p + u * hw + v * hd, p - u * hw + v * hd],
                                     closed: true, filled: true))
                let h = min(0.1, max(0.05, min(size.x, size.y) * 0.25))
                add(layer, .text(item.catalog.code, at: p + v * (h * 0.6), height: h, angle: Self.readable(p, p + u), align: .center))
                add(layer, .text(item.code, at: p - v * (h * 0.7), height: h * 0.8, angle: Self.readable(p, p + u), align: .center))
                continue
            }
            let r = 0.09
            add(layer, .circle(p, radius: r, filled: true))
            if item.status == .existing { add(layer, .circle(p, radius: r * 0.7, filled: false)) }
            if item.catalog.mount == .ceiling {
                let k = r * 0.7071
                add(layer, .line(p + Vec2(-k, -k), p + Vec2(k, k)))
                add(layer, .line(p + Vec2(-k, k), p + Vec2(k, -k)))
            }
            add(layer, .text(item.catalog.code, at: p, height: 0.055, angle: 0, align: .center))
            // Label toward the room: code and mounting height
            let inward = item.wallId.flatMap { plan.wall($0) }.map { $0.outward * -1 } ?? Vec2(0, -1)
            let label = item.catalog.mount == .wall
                ? "\(item.code) · " + tr("h ", "ع ") + Units.cm(item.position.z)
                : item.code
            add(layer, .text(label, at: p + inward * 0.2, height: 0.065, angle: 0, align: .center))
        }

        // Finishes written under the room name
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            guard let f = design.finish(for: room.id) else { continue }
            let c = Geo.centroid(room.floorPolygon)
            for (i, s) in SurfaceKind.allCases.enumerated() {
                guard let id = f.finishId(s), let name = Catalog.finish(id)?.title else { continue }
                add(PlanLayers.finish, .text("\(s.title): \(name)", at: c - Vec2(0, 0.34 + Double(i) * 0.14),
                                             height: 0.09, angle: 0, align: .center))
            }
        }
    }
}
