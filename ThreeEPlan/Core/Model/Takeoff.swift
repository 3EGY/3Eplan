import Foundation

/// One quantity line. Counts split into existing and proposed where that applies.
struct QuantityRow: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String? = nil
    var unit: String
    var existing: Double? = nil
    var proposed: Double? = nil
    var quantity: Double
}

struct QuantitySection: Identifiable, Equatable {
    var id: String
    var title: String
    var rows: [QuantityRow]
}

/// Areas and lengths of one room, measured from the scanned walls.
struct RoomSurfaces: Identifiable, Equatable {
    var id: String
    var name: String
    var height: Double
    var floorArea: Double
    var perimeter: Double
    var wallGross: Double
    var openingArea: Double
    var doorWidth: Double
    var wallNet: Double { max(0, wallGross - openingArea) }
    var ceilingArea: Double { floorArea }
}

enum QuantityUnit {
    static var each: String { tr("ea", "عدد") }
    static var meter: String { tr("m", "م.ط") }
    static var squareMeter: String { tr("m²", "م²") }
    static var liter: String { tr("L", "لتر") }
}

/// Quantity takeoff for every trade, computed from the plan and the placed elements.
enum Takeoff {
    static func surfaces(_ plan: FloorPlanData) -> [RoomSurfaces] {
        plan.rooms.map { room in
            let walls = plan.walls.filter { $0.roomIds.contains(room.id) }
            let gross = walls.reduce(0) { $0 + PlacementEngine.wallLength($1) * $1.height }
            let openings = walls.flatMap { plan.openings(on: $0.id) }
            let openingArea = openings.reduce(0) { $0 + $1.width * $1.height }
            let doorWidth = openings.filter { $0.kind != .window }.reduce(0) { $0 + $1.width }
            var perimeter = walls.reduce(0) { $0 + PlacementEngine.wallLength($1) }
            if perimeter < 0.01 { perimeter = Geo.perimeter(room.floorPolygon) }
            return RoomSurfaces(id: room.id, name: room.name, height: room.height, floorArea: room.area, perimeter: perimeter,
                                wallGross: gross, openingArea: min(openingArea, gross), doorWidth: doorWidth)
        }
    }

    static func sections(for trade: Trade, plan: FloorPlanData, design: TradeDesign, settings: TradeSettings,
                         roomId: String? = nil) -> [QuantitySection] {
        let items = design.items(for: trade).filter { roomId == nil || $0.roomId == roomId }
        switch trade {
        case .electrical, .plumbing:
            var result = itemSections(trade: trade, items: items)
            if roomId == nil, let pipes = pipeSection(trade: trade, design: design) { result.append(pipes) }
            if trade == .electrical, roomId == nil, let wires = wireSection(design: design, slack: settings.wiring.slack) { result.append(wires) }
            return result
        case .carpentry:
            return openingSections(plan: plan, roomId: roomId) + [skirtingSection(plan: plan, settings: settings, roomId: roomId)]
                + itemSections(trade: trade, items: items)
        case .furniture:
            return itemSections(trade: trade, items: items)
        case .finishes:
            return finishSections(plan: plan, design: design, settings: settings, roomId: roomId)
        }
    }

    /// Total number of elements per trade, for the overview badges
    static func count(_ trade: Trade, design: TradeDesign) -> Int { design.items(for: trade).count }

    // MARK: - Elements

    static func itemSections(trade: Trade, items: [PlanItem]) -> [QuantitySection] {
        Catalog.groups(for: trade).compactMap { group in
            let rows: [QuantityRow] = Catalog.items(in: group.id).compactMap { type in
                let list = items.filter { $0.typeId == type.id }
                guard !list.isEmpty else { return nil }
                let existing = Double(list.filter { $0.status == .existing }.count)
                let proposed = Double(list.filter { $0.status == .proposed }.count)
                return QuantityRow(id: type.id, title: type.title, detail: type.code, unit: QuantityUnit.each,
                                   existing: existing, proposed: proposed, quantity: existing + proposed)
            }
            return rows.isEmpty ? nil : QuantitySection(id: group.id, title: group.title, rows: rows)
        } + unknownItems(trade: trade, items: items)
    }

    private static func unknownItems(trade: Trade, items: [PlanItem]) -> [QuantitySection] {
        let unknown = items.filter { !Catalog.exists($0.typeId) }
        guard !unknown.isEmpty else { return [] }
        return [QuantitySection(id: "\(trade.rawValue).other", title: tr("Other", "أخرى"),
                                rows: [QuantityRow(id: "other", title: tr("Other elements", "عناصر أخرى"), unit: QuantityUnit.each,
                                                   quantity: Double(unknown.count))])]
    }

    static func pipeSection(trade: Trade, design: TradeDesign) -> QuantitySection? {
        let routes = design.routes.filter { $0.layer.trade == trade }
        guard !routes.isEmpty else { return nil }
        var rows: [QuantityRow] = Set(routes.map(\.diameterMM)).sorted().map { d in
            QuantityRow(id: "pipe.\(d)", title: trade == .plumbing ? tr("Pipe \(d) mm", "مواسير \(d) مم") : tr("Conduit \(d) mm", "خراطيم \(d) مم"),
                        unit: QuantityUnit.meter, quantity: design.pipeMeters(diameter: d, trade: trade))
        }
        for layer in SystemLayer.routable(for: trade) {
            let runs = routes.filter { $0.layer == layer }
            guard !runs.isEmpty else { continue }
            rows.append(QuantityRow(id: "layer.\(layer.rawValue)", title: layer.title, detail: tr("\(runs.count) runs", "\(runs.count) مسار"),
                                    unit: QuantityUnit.meter, quantity: runs.reduce(0) { $0 + $1.length(in: design) * Double($1.quantity) }))
        }
        // What the runs join, and how much lies under the floor
        for kind in CircuitKind.allCases {
            let runs = routes.filter { $0.kind == kind }
            guard !runs.isEmpty else { continue }
            rows.append(QuantityRow(id: "kind.\(kind.rawValue)", title: kind.title, detail: tr("\(runs.count) runs", "\(runs.count) مسار"),
                                    unit: QuantityUnit.meter, quantity: runs.reduce(0) { $0 + $1.length(in: design) * Double($1.quantity) }))
        }
        let floorRuns = routes.filter(\.underFloor)
        if !floorRuns.isEmpty {
            rows.append(QuantityRow(id: "underfloor", title: tr("Under the floor", "تمديدات أرضية"), detail: tr("\(floorRuns.count) runs", "\(floorRuns.count) مسار"),
                                    unit: QuantityUnit.meter, quantity: floorRuns.reduce(0) { $0 + $1.length(in: design) * Double($1.quantity) }))
        }
        return QuantitySection(id: "\(trade.rawValue).pipes", title: trade == .plumbing ? tr("Pipes", "المواسير") : tr("Conduits", "الخراطيم والمواسير"), rows: rows)
    }

    /// Wire metres by size and colour, and cable metres by kind: the run length plus the slack left in both boxes,
    /// for every wire in the run
    static func wireSection(design: TradeDesign, slack: Double) -> QuantitySection? {
        var wires: [String: (size: Double, color: WireColor, meters: Double, runs: Int)] = [:]
        var cables: [String: (meters: Double, runs: Int)] = [:]
        for route in design.routes where route.layer.trade == .electrical {
            let each = route.conductorLength(in: design, slack: slack) * Double(route.quantity)
            for c in route.conductors {
                if c.role.isCable {
                    let name = c.cable.isEmpty ? c.role.title : c.cable
                    cables[name, default: (0, 0)].meters += each
                    cables[name]!.runs += 1
                } else {
                    let key = "\(Conductor.size(c.sizeMM2))|\(c.color.rawValue)"
                    wires[key, default: (c.sizeMM2, c.color, 0, 0)].meters += each
                    wires[key]!.runs += 1
                }
            }
        }
        guard !wires.isEmpty || !cables.isEmpty else { return nil }
        var rows = wires.values.sorted { ($0.size, $0.color.rawValue) < ($1.size, $1.color.rawValue) }.map { w in
            QuantityRow(id: "wire.\(Conductor.size(w.size)).\(w.color.rawValue)",
                        title: tr("Wire \(Conductor.size(w.size)) mm² \(w.color.title)", "سلك \(Conductor.size(w.size)) مم² \(w.color.title)"),
                        detail: tr("in \(w.runs) runs", "في \(w.runs) مسار"), unit: QuantityUnit.meter, quantity: w.meters)
        }
        let sizes = Set(wires.values.map(\.size)).sorted()
        for size in sizes where wires.values.filter({ $0.size == size }).count > 1 {
            rows.append(QuantityRow(id: "wiresize.\(Conductor.size(size))", title: tr("All \(Conductor.size(size)) mm² wire", "إجمالي سلك \(Conductor.size(size)) مم²"),
                                    unit: QuantityUnit.meter, quantity: wires.values.filter { $0.size == size }.reduce(0) { $0 + $1.meters }))
        }
        rows += cables.keys.sorted().map { name in
            QuantityRow(id: "cable.\(name)", title: tr("\(name) cable", "كابل \(name)"), detail: tr("in \(cables[name]!.runs) runs", "في \(cables[name]!.runs) مسار"),
                        unit: QuantityUnit.meter, quantity: cables[name]!.meters)
        }
        return QuantitySection(id: "electrical.wires", title: tr("Wires and cables", "الأسلاك والكابلات"), rows: rows)
    }

    // MARK: - Carpentry

    static func openingSections(plan: FloorPlanData, roomId: String?) -> [QuantitySection] {
        let wallIds = Set(plan.walls.filter { roomId == nil || $0.roomIds.contains(roomId!) }.map(\.id))
        let openings = plan.openings.filter { wallIds.contains($0.wallId) }
        func rows(_ kind: FloorPlanData.OpeningKind) -> [QuantityRow] {
            var groups: [String: (title: String, count: Int, area: Double)] = [:]
            for o in openings where o.kind == kind {
                let size = "\(Units.cm(o.width))×\(Units.cm(o.height))"
                let name = styleTitle(o)
                let key = "\(name)|\(size)"
                let old = groups[key] ?? (title: "\(name) \(size)", count: 0, area: 0)
                groups[key] = (old.title, old.count + 1, old.area + o.width * o.height)
            }
            return groups.keys.sorted().map { key in
                let g = groups[key]!
                return QuantityRow(id: "\(kind.rawValue).\(key)", title: g.title, detail: tr("\(Units.area(g.area)) m²", "\(Units.area(g.area)) م²"),
                                   unit: QuantityUnit.each, quantity: Double(g.count))
            }
        }
        return [
            QuantitySection(id: "doors", title: tr("Doors", "الأبواب"), rows: rows(.door) + rows(.opening)),
            QuantitySection(id: "windows", title: tr("Windows", "الشبابيك"), rows: rows(.window)),
        ].filter { !$0.rows.isEmpty }
    }

    static func styleTitle(_ o: FloorPlanData.Opening) -> String {
        switch o.style {
        case .swingDoor: return tr("Swing door", "باب مفصلي")
        case .slidingDoor: return tr("Sliding door", "باب جرار")
        case .foldingDoor: return tr("Folding door", "باب أكورديون")
        case .casementWindow: return tr("Casement window", "شباك مفصلي")
        case .slidingWindow: return tr("Sliding window", "شباك جرار")
        case .fixedWindow: return tr("Fixed window", "شباك ثابت")
        case .awningWindow: return tr("Awning window", "شباك قلاب")
        case nil:
            switch o.kind {
            case .door: return tr("Door", "باب")
            case .window: return tr("Window", "شباك")
            case .opening: return tr("Opening", "فتحة")
            }
        }
    }

    static func skirtingSection(plan: FloorPlanData, settings: TradeSettings, roomId: String?) -> QuantitySection {
        let rows = surfaces(plan).filter { roomId == nil || $0.id == roomId }.map { room in
            let length = max(0, room.perimeter - (settings.carpentry.deductDoorsFromSkirting ? room.doorWidth : 0))
            return QuantityRow(id: "skirting.\(room.id)", title: room.name, detail: tr("height \(Units.cm(settings.carpentry.skirtingHeight)) cm", "ارتفاع \(Units.cm(settings.carpentry.skirtingHeight)) سم"),
                               unit: QuantityUnit.meter, quantity: length)
        }
        return QuantitySection(id: "skirting", title: tr("Skirting (wood / ceramic)", "الوزرة"), rows: rows)
    }

    // MARK: - Finishes

    static func finishSections(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, roomId: String?) -> [QuantitySection] {
        let f = settings.finishes
        let rooms = surfaces(plan).filter { roomId == nil || $0.id == roomId }
        var surfaceRows: [QuantityRow] = []
        var totals: [String: Double] = [:]
        for room in rooms {
            let walls = f.deductOpenings ? room.wallNet : room.wallGross
            surfaceRows.append(QuantityRow(id: "walls.\(room.id)", title: room.name,
                                           detail: tr("walls (net) · gross \(Units.area(room.wallGross)) − openings \(Units.area(room.openingArea))",
                                                      "حوائط صافي · إجمالي \(Units.area(room.wallGross)) − فتحات \(Units.area(room.openingArea))"),
                                           unit: QuantityUnit.squareMeter, quantity: walls))
            surfaceRows.append(QuantityRow(id: "ceiling.\(room.id)", title: room.name, detail: tr("ceiling", "سقف"),
                                           unit: QuantityUnit.squareMeter, quantity: room.ceilingArea))
            surfaceRows.append(QuantityRow(id: "floor.\(room.id)", title: room.name, detail: tr("floor", "أرضية"),
                                           unit: QuantityUnit.squareMeter, quantity: room.floorArea))
            guard let finish = design.finish(for: room.id) else { continue }
            if let id = finish.walls {
                var area = walls
                if id == "fin.walltile", let h = finish.wallTileHeight { area = tiledWallArea(plan: plan, roomId: room.id, height: h, deduct: f.deductOpenings) }
                totals[id, default: 0] += area
            }
            if let id = finish.ceiling { totals[id, default: 0] += room.ceilingArea }
            if let id = finish.floor { totals[id, default: 0] += room.floorArea }
        }
        var result = [QuantitySection(id: "surfaces", title: tr("Measured surfaces", "المساحات المقاسة"), rows: surfaceRows)]
        let finishRows: [QuantityRow] = Catalog.finishes.compactMap { type in
            guard let area = totals[type.id], area > 0 else { return nil }
            let withWaste = area * (1 + f.wastePercent / 100)
            var detail = type.surface.title + " · " + tr("incl. \(Int(f.wastePercent))% waste", "شامل هالك \(Int(f.wastePercent))%")
            if isPaint(type.id), f.coverage > 0 {
                let liters = area * Double(f.coats) / f.coverage * (1 + f.wastePercent / 100)
                detail += " · " + tr("\(f.coats) coats ≈ \(Units.meters(liters, digits: 1)) L", "\(f.coats) وجه ≈ \(Units.meters(liters, digits: 1)) لتر")
            }
            return QuantityRow(id: type.id, title: type.title, detail: detail, unit: QuantityUnit.squareMeter, quantity: withWaste)
        }
        if !finishRows.isEmpty {
            result.insert(QuantitySection(id: "finishes", title: tr("Finishes", "بنود التشطيب"), rows: finishRows), at: 0)
        }
        return result
    }

    static func isPaint(_ id: String) -> Bool { ["fin.plastic", "fin.oil", "fin.decor", "fin.ceilpaint"].contains(id) }

    /// Wall area below a tiling height, less the parts of openings below that height
    static func tiledWallArea(plan: FloorPlanData, roomId: String, height: Double, deduct: Bool) -> Double {
        plan.walls.filter { $0.roomIds.contains(roomId) }.reduce(0) { total, wall in
            let h = min(height, wall.height)
            var area = PlacementEngine.wallLength(wall) * h
            if deduct {
                for o in plan.openings(on: wall.id) {
                    let overlap = max(0, min(o.sillHeight + o.height, h) - max(o.sillHeight, 0))
                    area -= o.width * overlap
                }
            }
            return total + max(0, area)
        }
    }
}
