import Foundation

/// Existing = recorded as found on site (as-built). Proposed = new design, placed with the rules.
enum ItemStatus: String, Codable, CaseIterable, Identifiable {
    case existing, proposed
    var id: String { rawValue }
    var title: String { self == .existing ? tr("Existing", "قائم") : tr("Proposed", "مقترح") }
}

/// One element of any trade (switch, socket, water point, wardrobe, sofa …). All lengths in metres.
/// Wall elements lie on the room-side face of their wall: position.xy is on the wall line, position.z is the centre height.
/// Ceiling elements have position.z at the ceiling; floor elements have position.z = 0 and use size for their box.
struct PlanItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var typeId: String
    var status: ItemStatus = .proposed
    var layer: SystemLayer
    var position: Vec3
    var wallId: String?
    var roomId: String?
    var notes = ""
    /// Elements sharing one plate / box (e.g. a switch beside a socket)
    var groupId: UUID?
    /// Rotation about the vertical axis, degrees (floor and ceiling elements)
    var rotation: Double = 0
    /// Overrides the catalog size (furniture measured by the scan)
    var size: Vec3?
    /// True when the rules moved the element away from where it was tapped
    var autoAdjusted = false
    /// Where the element came from: plan, wall, camera, scan, auto
    var source = "plan"
    /// How a lamp lights (nothing: the usual of its type)
    var light: LightSpec?

    var catalog: CatalogItem { Catalog.item(typeId) }
    var trade: Trade { catalog.trade }
    /// Measured size, else the size set in Settings for this type, else the catalog's
    var resolvedSize: Vec3 { size ?? TradeLook.current.size(typeId) ?? catalog.size }

    init(id: UUID = UUID(), code: String, typeId: String, status: ItemStatus = .proposed, layer: SystemLayer? = nil,
         position: Vec3, wallId: String? = nil, roomId: String? = nil, notes: String = "", groupId: UUID? = nil,
         rotation: Double = 0, size: Vec3? = nil, autoAdjusted: Bool = false, source: String = "plan") {
        self.id = id
        self.code = code
        self.typeId = typeId
        self.status = status
        self.layer = layer ?? Catalog.item(typeId).layer
        self.position = position
        self.wallId = wallId
        self.roomId = roomId
        self.notes = notes
        self.groupId = groupId
        self.rotation = rotation
        self.size = size
        self.autoAdjusted = autoAdjusted
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, code, typeId, status, layer, position, wallId, roomId, notes, groupId, rotation, size, autoAdjusted, source, light
        /// Saved by version 0.4 and earlier (ElectricalPoint)
        case kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        code = try c.decode(String.self, forKey: .code)
        if let type = try c.decodeIfPresent(String.self, forKey: .typeId) {
            typeId = type
        } else {
            typeId = Self.legacyType(try c.decodeIfPresent(String.self, forKey: .kind) ?? "socket")
        }
        status = try c.decodeIfPresent(ItemStatus.self, forKey: .status) ?? .proposed
        layer = try c.decodeIfPresent(SystemLayer.self, forKey: .layer) ?? Catalog.item(typeId).layer
        position = try c.decode(Vec3.self, forKey: .position)
        wallId = try c.decodeIfPresent(String.self, forKey: .wallId)
        roomId = try c.decodeIfPresent(String.self, forKey: .roomId)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        groupId = try c.decodeIfPresent(UUID.self, forKey: .groupId)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        size = try c.decodeIfPresent(Vec3.self, forKey: .size)
        autoAdjusted = try c.decodeIfPresent(Bool.self, forKey: .autoAdjusted) ?? false
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "plan"
        light = try? c.decodeIfPresent(LightSpec.self, forKey: .light)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(code, forKey: .code)
        try c.encode(typeId, forKey: .typeId)
        try c.encode(status, forKey: .status)
        try c.encode(layer, forKey: .layer)
        try c.encode(position, forKey: .position)
        try c.encodeIfPresent(wallId, forKey: .wallId)
        try c.encodeIfPresent(roomId, forKey: .roomId)
        try c.encode(notes, forKey: .notes)
        try c.encodeIfPresent(groupId, forKey: .groupId)
        try c.encode(rotation, forKey: .rotation)
        try c.encodeIfPresent(size, forKey: .size)
        try c.encode(autoAdjusted, forKey: .autoAdjusted)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(light, forKey: .light)
    }

    /// Element kinds of the 0.4 electrical editor → catalog types
    static func legacyType(_ kind: String) -> String {
        switch kind {
        case "socket": return "el.so1"
        case "doubleSocket": return "el.so2"
        case "switchPoint": return "el.sw1"
        case "doubleSwitch": return "el.sw2"
        case "light": return "el.lceil"
        case "spot": return "el.lspot"
        case "panel": return "el.db"
        case "junction": return "el.jb"
        case "network": return "el.data"
        case "collector": return "el.router"
        case "camera": return "el.camera"
        case "smoke": return "el.smoke"
        case "ac": return "el.acsplit"
        default: return "el.so1"
        }
    }
}

/// A conduit or pipe run between two elements of the same layer.
struct TradeRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var layer: SystemLayer
    var startId: UUID
    var endId: UUID
    var waypoints: [Vec2]
    var elevation: Double
    var diameterMM: Int
    var quantity: Int = 1
    var notes = ""
    /// What the run joins (switch to light, room to panel …); manual for runs drawn by hand
    var kind: CircuitKind = .manual
    /// Made by auto routing: replaced when it runs again (hand-made runs are kept)
    var isAuto = false
    /// Under the floor instead of through the ceiling slab
    var underFloor = false
    /// Wires or cables in it
    var conductors: [Conductor] = []

    func horizontalPath(in design: TradeDesign) -> [Vec2] {
        guard let a = design.item(startId), let b = design.item(endId) else { return [] }
        return [a.position.xy] + waypoints + [b.position.xy]
    }

    /// Modelled path: vertical rise, horizontal polyline, vertical drop.
    func length(in design: TradeDesign) -> Double {
        guard let a = design.item(startId), let b = design.item(endId) else { return 0 }
        let path = horizontalPath(in: design)
        let horizontal = zip(path, path.dropFirst()).reduce(0.0) { $0 + ($1.1 - $1.0).length }
        return horizontal + abs(a.position.z - elevation) + abs(b.position.z - elevation)
    }

    func bendCount(in design: TradeDesign) -> Int {
        guard let a = design.item(startId), let b = design.item(endId) else { return 0 }
        let vertices = [a.position] + horizontalPath(in: design).map { Vec3($0.x, $0.y, elevation) } + [b.position]
        let vectors = zip(vertices, vertices.dropFirst()).map { $0.1 - $0.0 }.filter { $0.length > 0.000001 }
        return zip(vectors, vectors.dropFirst()).filter { u, v in
            let cosine = (u.x * v.x + u.y * v.y + u.z * v.z) / (u.length * v.length)
            return cosine < cos(5 * Double.pi / 180)
        }.count
    }
}

extension TradeRoute {
    /// Old files have runs without kind and wiring: they read as manual runs through the ceiling
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        code = try c.decode(String.self, forKey: .code)
        layer = try c.decode(SystemLayer.self, forKey: .layer)
        startId = try c.decode(UUID.self, forKey: .startId)
        endId = try c.decode(UUID.self, forKey: .endId)
        waypoints = try c.decodeIfPresent([Vec2].self, forKey: .waypoints) ?? []
        elevation = try c.decodeIfPresent(Double.self, forKey: .elevation) ?? 2.4
        diameterMM = try c.decodeIfPresent(Int.self, forKey: .diameterMM) ?? 20
        quantity = try c.decodeIfPresent(Int.self, forKey: .quantity) ?? 1
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        kind = (try? c.decode(CircuitKind.self, forKey: .kind)) ?? .manual
        isAuto = try c.decodeIfPresent(Bool.self, forKey: .isAuto) ?? false
        underFloor = try c.decodeIfPresent(Bool.self, forKey: .underFloor) ?? false
        conductors = try c.decodeIfPresent([Conductor].self, forKey: .conductors) ?? []
    }

}

/// Finish chosen for each surface of a room (paint, ceramic, gypsum …).
struct RoomFinish: Codable, Equatable, Identifiable {
    var roomId: String
    var walls: String?
    var ceiling: String?
    var floor: String?
    /// Wall tiles often stop below the ceiling (bathrooms, kitchens); nil = full height
    var wallTileHeight: Double?
    var id: String { roomId }

    func finishId(_ surface: SurfaceKind) -> String? {
        switch surface {
        case .walls: return walls
        case .ceiling: return ceiling
        case .floor: return floor
        }
    }

    mutating func set(_ surface: SurfaceKind, _ id: String?) {
        switch surface {
        case .walls: walls = id
        case .ceiling: ceiling = id
        case .floor: floor = id
        }
    }
}

/// Everything placed on the scanned plan, for all trades.
struct TradeDesign: Codable, Equatable {
    var items: [PlanItem] = []
    var routes: [TradeRoute] = []
    var finishes: [RoomFinish] = []
    /// Next element number per trade (E-001, P-001 …)
    var counters: [String: Int] = [:]
    var nextRoute = 1
    var maxRunMeters = 20.0
    var maxBends = 2

    init() {}

    var isEmpty: Bool { items.isEmpty && routes.isEmpty && finishes.isEmpty }
    func item(_ id: UUID) -> PlanItem? { items.first { $0.id == id } }
    func items(for trade: Trade) -> [PlanItem] { items.filter { $0.trade == trade } }
    func items(onWall wallId: String) -> [PlanItem] { items.filter { $0.wallId == wallId } }
    func finish(for roomId: String) -> RoomFinish? { finishes.first { $0.roomId == roomId } }

    func newCode(for trade: Trade) -> String {
        String(format: "%@-%03d", trade.codePrefix, counters[trade.rawValue] ?? 1)
    }

    func newRouteCode(for layer: SystemLayer) -> String {
        String(format: "%@-%03d", layer.trade == .plumbing ? "PR" : "R", nextRoute)
    }

    /// Routes join elements of the same layer; a source (panel, tank, heater) may start any routable layer of its trade.
    func canConnect(_ a: PlanItem, _ b: PlanItem, layer: SystemLayer) -> Bool {
        guard a.id != b.id, layer.isRoutable else { return false }
        return [a, b].allSatisfy { p in
            if p.catalog.isSource, p.trade == layer.trade {
                return layer.trade != .electrical || (!layer.isLowVoltage && !p.layer.isLowVoltage) || p.layer == layer
            }
            return p.layer == layer
        }
    }

    mutating func put(_ p: PlanItem) {
        if let i = items.firstIndex(where: { $0.id == p.id }) {
            items[i] = p
        } else {
            items.append(p)
            counters[p.trade.rawValue] = (counters[p.trade.rawValue] ?? 1) + 1
        }
    }

    mutating func put(_ r: TradeRoute) {
        if let i = routes.firstIndex(where: { $0.id == r.id }) {
            routes[i] = r
        } else {
            routes.append(r)
            nextRoute += 1
        }
    }

    mutating func put(_ f: RoomFinish) {
        if let i = finishes.firstIndex(where: { $0.roomId == f.roomId }) { finishes[i] = f } else { finishes.append(f) }
    }

    mutating func removeItem(_ id: UUID) {
        let group = item(id)?.groupId
        items.removeAll { $0.id == id }
        routes.removeAll { $0.startId == id || $0.endId == id }
        if let group, items.filter({ $0.groupId == group }).count < 2 {
            for i in items.indices where items[i].groupId == group { items[i].groupId = nil }
        }
    }

    var totalPipeMeters: Double { routes.reduce(0) { $0 + $1.length(in: self) * Double($1.quantity) } }

    func pipeMeters(diameter: Int, trade: Trade? = nil) -> Double {
        routes.filter { $0.diameterMM == diameter && (trade == nil || $0.layer.trade == trade) }
            .reduce(0) { $0 + $1.length(in: self) * Double($1.quantity) }
    }

    func pipeMeters(trade: Trade) -> Double {
        routes.filter { $0.layer.trade == trade }.reduce(0) { $0 + $1.length(in: self) * Double($1.quantity) }
    }

    func warning(_ route: TradeRoute) -> Bool {
        route.length(in: self) > maxRunMeters || route.bendCount(in: self) > maxBends
    }

    /// Parses whole millimetres typed with Latin, Arabic-Indic or Persian digits
    static func millimeters(_ input: String) -> Double? {
        let chars = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chars.isEmpty, chars.allSatisfy({ c in c.wholeNumberValue.map { (0...9).contains($0) } ?? false }) else { return nil }
        return Double(chars.compactMap { $0.wholeNumberValue }.map(String.init).joined()).flatMap { $0.isFinite ? $0 : nil }
    }

    // MARK: - Decoding of older files

    private enum CodingKeys: String, CodingKey {
        case items, routes, finishes, counters, nextRoute, maxRunMeters, maxBends
        /// 0.4: electrical points and their counter
        case points, nextPoint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([PlanItem].self, forKey: .items)
            ?? c.decodeIfPresent([PlanItem].self, forKey: .points) ?? []
        routes = try c.decodeIfPresent([TradeRoute].self, forKey: .routes) ?? []
        finishes = try c.decodeIfPresent([RoomFinish].self, forKey: .finishes) ?? []
        counters = try c.decodeIfPresent([String: Int].self, forKey: .counters) ?? [:]
        if counters.isEmpty, let legacy = try c.decodeIfPresent(Int.self, forKey: .nextPoint) {
            counters[Trade.electrical.rawValue] = legacy
        }
        nextRoute = try c.decodeIfPresent(Int.self, forKey: .nextRoute) ?? 1
        maxRunMeters = try c.decodeIfPresent(Double.self, forKey: .maxRunMeters) ?? 20
        maxBends = try c.decodeIfPresent(Int.self, forKey: .maxBends) ?? 2
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(routes, forKey: .routes)
        try c.encode(finishes, forKey: .finishes)
        try c.encode(counters, forKey: .counters)
        try c.encode(nextRoute, forKey: .nextRoute)
        try c.encode(maxRunMeters, forKey: .maxRunMeters)
        try c.encode(maxBends, forKey: .maxBends)
    }

    // MARK: - CSV

    /// With a stamp, the first row names the app, the project and the export time.
    func itemCSV(plan: FloorPlanData, stamp: ExportStamp? = nil) -> String {
        var rows = (stamp.map { [$0.csvRow, []] } ?? []) + [[tr("Code", "الكود"), tr("Trade", "التخصص"), tr("Type", "النوع"), tr("Status", "الحالة"),
                     tr("Room", "الغرفة"), tr("Wall", "الحائط"), "X (m)", "Y (m)", tr("Height (m)", "الارتفاع (م)"), tr("Notes", "ملاحظات")]]
        rows += items.map { p in
            [p.code, p.trade.title, p.catalog.title, p.status.title, p.roomId.flatMap { plan.room($0)?.name } ?? "",
             p.wallId ?? "", Self.decimal(p.position.x), Self.decimal(p.position.y), Self.decimal(p.position.z), p.notes]
        }
        return Self.csv(rows)
    }

    func routeCSV(stamp: ExportStamp? = nil) -> String {
        var rows = (stamp.map { [$0.csvRow, []] } ?? []) + [[tr("Code", "الكود"), tr("Layer", "الشبكة"), tr("From", "من"), tr("To", "إلى"), tr("Elevation (m)", "منسوب المسار (م)"),
                     tr("Diameter (mm)", "القطر (مم)"), tr("Quantity", "العدد"), tr("Run length (m)", "طول المسار (م)"),
                     tr("Total (m)", "الإجمالي (م)"), tr("Bends", "تغييرات الاتجاه"), tr("Review", "مراجعة"),
                     tr("Purpose", "الغرض"), tr("Under the floor", "أرضي"), tr("Auto", "تلقائي"), tr("Wires", "الأسلاك"), tr("Notes", "ملاحظات")]]
        for r in routes {
            rows.append([r.code, r.layer.title, item(r.startId)?.code ?? "", item(r.endId)?.code ?? "", Self.decimal(r.elevation),
                         String(r.diameterMM), String(r.quantity), Self.decimal(r.length(in: self)),
                         Self.decimal(r.length(in: self) * Double(r.quantity)), String(r.bendCount(in: self)),
                         warning(r) ? tr("YES", "نعم") : "", r.kind.title, r.underFloor ? tr("YES", "نعم") : "",
                         r.isAuto ? tr("YES", "نعم") : "", r.conductors.map(\.title).joined(separator: " / "), r.notes])
        }
        return Self.csv(rows)
    }

    static func decimal(_ d: Double) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), d) }

    static func csv(_ rows: [[String]]) -> String {
        "\u{FEFF}" + rows.map { row in row.map { value in
            // Prevent spreadsheet formulas from user-entered text.
            let safe = value.first.map { "=+-@\t\r".contains($0) } == true && Double(value) == nil ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
