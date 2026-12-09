import Foundation

/// How elements look on plans and in 3D, editable in Settings for each trade: the size of the plan symbols, the colour of
/// each network, and the size and main colour of each element type. Plain values (Codable) so the exports and the tests
/// use them too. `current` is what everything draws with; the app keeps it in step with the saved settings.
struct TradeLook: Codable, Equatable {
    /// Plan symbol size per trade (1 = standard, about 20 cm across)
    var symbolScale: [String: Double] = [:]
    /// Colour per network (SystemLayer raw value) or per trade (Trade raw value), as #RRGGBB
    var colors: [String: String] = [:]
    /// Size per element type (catalog id), metres: width, depth, height
    var sizes: [String: Vec3] = [:]
    /// Main 3D colour per element type (catalog id), as #RRGGBB
    var bodyColors: [String: String] = [:]

    static var current = TradeLook()

    /// Standard symbol size: the radius of a wall or ceiling symbol, metres
    static let symbolRadius = 0.1

    func scale(for trade: Trade) -> Double {
        min(max(symbolScale[trade.rawValue] ?? 1, 0.4), 3)
    }

    func size(_ typeId: String) -> Vec3? {
        guard let s = sizes[typeId], s.x > 0, s.y > 0, s.z > 0 else { return nil }
        return s
    }

    func color(_ key: String) -> DrawingColor? { colors[key].flatMap(DrawingColor.init(hex:)) }
    func bodyColor(_ typeId: String) -> DrawingColor? { bodyColors[typeId].flatMap(DrawingColor.init(hex:)) }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbolScale = (try? c.decode([String: Double].self, forKey: .symbolScale)) ?? [:]
        colors = (try? c.decode([String: String].self, forKey: .colors)) ?? [:]
        sizes = (try? c.decode([String: Vec3].self, forKey: .sizes)) ?? [:]
        bodyColors = (try? c.decode([String: String].self, forKey: .bodyColors)) ?? [:]
    }
}

extension DrawingColor {
    /// "#RRGGBB" or "RRGGBB"
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = Int(s, radix: 16) else { return nil }
        self.init(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}
