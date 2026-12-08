import Foundation

// Independent of the scan model. All coordinates and lengths are in metres.
enum ElectricalLayer: String, Codable, CaseIterable, Identifiable {
    case power, lighting, data, fire, camera
    var id: String { rawValue }
    var title: String { NSLocalizedString("Electrical.layer.\(rawValue)", comment: "") }
    var isLowVoltage: Bool { self == .data || self == .fire || self == .camera }
}

enum ElectricalKind: String, Codable, CaseIterable, Identifiable {
    case socket, doubleSocket, switchPoint, doubleSwitch, light, spot, panel, junction, network, collector, camera, smoke, ac
    var id: String { rawValue }
    var title: String { NSLocalizedString("Electrical.kind.\(rawValue)", comment: "") }
    var symbol: String {
        switch self {
        case .socket: return "S"
        case .doubleSocket: return "S2"
        case .switchPoint: return "SW"
        case .doubleSwitch: return "SW2"
        case .light: return "L"
        case .spot: return "SP"
        case .panel: return "DB"
        case .junction: return "JB"
        case .network: return "IT"
        case .collector: return "R"
        case .camera: return "C"
        case .smoke: return "SD"
        case .ac: return "AC"
        }
    }
    var defaultLayer: ElectricalLayer {
        switch self {
        case .switchPoint, .doubleSwitch, .light, .spot: return .lighting
        case .network, .collector: return .data
        case .camera: return .camera
        case .smoke: return .fire
        default: return .power
        }
    }
    var wallMounted: Bool {
        switch self { case .light, .spot, .camera, .smoke, .junction: return false; default: return true }
    }
    // Suggested editable placeholders, NOT code requirements.
    func suggestedHeight(ceiling: Double) -> Double {
        switch self {
        case .socket, .doubleSocket, .network: return 0.3
        case .switchPoint, .doubleSwitch: return 1.2
        case .panel, .collector: return 1.5
        case .ac: return 2.2
        default: return ceiling
        }
    }
}

struct ElectricalPoint: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var kind: ElectricalKind
    var layer: ElectricalLayer
    var position: Vec3
    var wallId: String?
    var roomId: String?
    var notes = ""
}

struct ElectricalRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var layer: ElectricalLayer
    var startId: UUID
    var endId: UUID
    var waypoints: [Vec2]
    var elevation: Double
    var diameterMM: Int
    var quantity: Int = 1
    var notes = ""

    func horizontalPath(in design: ElectricalDesign) -> [Vec2] {
        guard let a = design.point(startId), let b = design.point(endId) else { return [] }
        return [a.position.xy] + waypoints + [b.position.xy]
    }
    // Actual modelled path: vertical rise, horizontal polyline, vertical drop.
    func length(in design: ElectricalDesign) -> Double {
        guard let a = design.point(startId), let b = design.point(endId) else { return 0 }
        let path = horizontalPath(in: design)
        let horizontal = zip(path, path.dropFirst()).reduce(0.0) { $0 + ($1.1 - $1.0).length }
        return horizontal + abs(a.position.z - elevation) + abs(b.position.z - elevation)
    }
    func bendCount(in design: ElectricalDesign) -> Int {
        guard let a = design.point(startId), let b = design.point(endId) else { return 0 }
        let vertices = [a.position] + horizontalPath(in: design).map { Vec3($0.x, $0.y, elevation) } + [b.position]
        let vectors = zip(vertices, vertices.dropFirst()).map { $0.1 - $0.0 }.filter { $0.length > 0.000001 }
        return zip(vectors, vectors.dropFirst()).filter { u, v in
            let cosine = (u.x*v.x + u.y*v.y + u.z*v.z) / (u.length*v.length)
            return cosine < cos(5 * Double.pi / 180)
        }.count
    }
}

struct ElectricalDesign: Codable, Equatable {
    var points: [ElectricalPoint] = []
    var routes: [ElectricalRoute] = []
    var nextPoint = 1
    var nextRoute = 1
    var maxRunMeters = 20.0
    var maxBends = 2
    var isEmpty: Bool { points.isEmpty && routes.isEmpty }
    func point(_ id: UUID) -> ElectricalPoint? { points.first { $0.id == id } }
    func newPointCode() -> String { String(format: "E-%03d", nextPoint) }
    func newRouteCode() -> String { String(format: "R-%03d", nextRoute) }
    func canConnect(_ a: ElectricalPoint, _ b: ElectricalPoint, layer: ElectricalLayer) -> Bool {
        guard a.id != b.id else { return false }
        return [a, b].allSatisfy { p in
            if p.kind == .panel { return !layer.isLowVoltage && !p.layer.isLowVoltage }
            return p.layer == layer
        }
    }
    mutating func put(_ p: ElectricalPoint) {
        if let i = points.firstIndex(where: { $0.id == p.id }) { points[i] = p }
        else { points.append(p); nextPoint += 1 }
    }
    mutating func put(_ r: ElectricalRoute) {
        if let i = routes.firstIndex(where: { $0.id == r.id }) { routes[i] = r }
        else { routes.append(r); nextRoute += 1 }
    }
    mutating func removePoint(_ id: UUID) {
        points.removeAll { $0.id == id }
        routes.removeAll { $0.startId == id || $0.endId == id }
    }
    var totalPipeMeters: Double { routes.reduce(0) { $0 + $1.length(in: self) * Double($1.quantity) } }
    func pipeMeters(diameter: Int) -> Double {
        routes.filter { $0.diameterMM == diameter }.reduce(0) { $0 + $1.length(in: self) * Double($1.quantity) }
    }
    func warning(_ route: ElectricalRoute) -> Bool {
        route.length(in: self) > maxRunMeters || route.bendCount(in: self) > maxBends
    }
    static func millimeters(_ input: String) -> Double? {
        let chars = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chars.isEmpty, chars.allSatisfy({ c in c.wholeNumberValue.map { (0...9).contains($0) } ?? false }) else { return nil }
        return Double(chars.compactMap { $0.wholeNumberValue }.map(String.init).joined()).flatMap { $0.isFinite ? $0 : nil }
    }
    func pointCSV() -> String {
        var rows = [["Code", "Type", "Layer", "Room ID", "Wall ID", "X (m)", "Y (m)", "Height (m)", "Notes"].map { NSLocalizedString($0, comment: "") }]
        rows += points.map { p in [p.code, p.kind.title, p.layer.title, p.roomId ?? "", p.wallId ?? "", Self.decimal(p.position.x), Self.decimal(p.position.y), Self.decimal(p.position.z), p.notes] }
        return Self.csv(rows)
    }
    func routeCSV() -> String {
        var rows = [["Code", "Layer", "From", "To", "Elevation (m)", "Diameter (mm)", "Quantity", "Run length (m)", "Total pipe (m)", "Bends", "Review", "Notes"].map { NSLocalizedString($0, comment: "") }]
        for r in routes {
            rows.append([r.code, r.layer.title, point(r.startId)?.code ?? "", point(r.endId)?.code ?? "", Self.decimal(r.elevation), String(r.diameterMM), String(r.quantity), Self.decimal(r.length(in: self)), Self.decimal(r.length(in: self) * Double(r.quantity)), String(r.bendCount(in: self)), warning(r) ? NSLocalizedString("YES", comment: "") : "", r.notes])
        }
        return Self.csv(rows)
    }
    func quantitiesCSV() -> String {
        var rows = [["Item", "Unit", "Quantity"].map { NSLocalizedString($0, comment: "") }]
        for kind in ElectricalKind.allCases {
            let n = points.filter { $0.kind == kind }.count
            if n > 0 { rows.append([kind.title, NSLocalizedString("ea", comment: ""), String(n)]) }
        }
        for diameter in Set(routes.map(\.diameterMM)).sorted() {
            rows.append(["\(diameter) mm", NSLocalizedString("m", comment: ""), Self.decimal(pipeMeters(diameter: diameter))])
        }
        return Self.csv(rows)
    }
    private static func decimal(_ d: Double) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), d) }
    private static func csv(_ rows: [[String]]) -> String {
        "\u{FEFF}" + rows.map { row in row.map { value in
            // Prevent spreadsheet formulas from user-entered text.
            let safe = value.first.map { "=+-@\t\r".contains($0) } == true && Double(value) == nil ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
