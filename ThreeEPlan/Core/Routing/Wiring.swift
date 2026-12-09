import Foundation

/// Insulation colour of a wire
enum WireColor: String, Codable, CaseIterable, Identifiable {
    case red, black, blue, brown, grey, yellowGreen, white, yellow, orange, green

    var id: String { rawValue }

    var title: String {
        switch self {
        case .red: return tr("Red", "أحمر")
        case .black: return tr("Black", "أسود")
        case .blue: return tr("Blue", "أزرق")
        case .brown: return tr("Brown", "بني")
        case .grey: return tr("Grey", "رمادي")
        case .yellowGreen: return tr("Green/yellow", "أخضر/أصفر")
        case .white: return tr("White", "أبيض")
        case .yellow: return tr("Yellow", "أصفر")
        case .orange: return tr("Orange", "برتقالي")
        case .green: return tr("Green", "أخضر")
        }
    }

    var drawingColor: DrawingColor {
        switch self {
        case .red: return DrawingColor(0.85, 0.12, 0.12)
        case .black: return DrawingColor(0.10, 0.10, 0.10)
        case .blue: return DrawingColor(0.12, 0.35, 0.85)
        case .brown: return DrawingColor(0.50, 0.30, 0.15)
        case .grey: return DrawingColor(0.55, 0.55, 0.55)
        case .yellowGreen: return DrawingColor(0.55, 0.75, 0.10)
        case .white: return DrawingColor(0.92, 0.92, 0.92)
        case .yellow: return DrawingColor(0.95, 0.80, 0.10)
        case .orange: return DrawingColor(0.95, 0.50, 0.10)
        case .green: return DrawingColor(0.10, 0.60, 0.25)
        }
    }
}

/// What a conductor carries
enum ConductorRole: String, Codable, CaseIterable, Identifiable {
    case line, neutral, earth, switched, traveller, data, signal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return tr("Line", "فاز")
        case .neutral: return tr("Neutral", "نيوترال")
        case .earth: return tr("Earth", "أرضي")
        case .switched: return tr("Switched line", "فاز راجع")
        case .traveller: return tr("Traveller", "تحويلة")
        case .data: return tr("Data cable", "كابل شبكة")
        case .signal: return tr("Signal", "إشارة")
        }
    }

    /// A cable (data, signal) rather than a single wire
    var isCable: Bool { self == .data || self == .signal }
}

/// One wire (or cable) in a conduit. Size in mm² for wires; cables are named (Cat6, coax).
struct Conductor: Codable, Equatable, Hashable {
    var role: ConductorRole
    var color: WireColor
    var sizeMM2: Double = 0
    var cable: String = ""

    static func wire(_ role: ConductorRole, _ color: WireColor, _ size: Double) -> Conductor {
        Conductor(role: role, color: color, sizeMM2: size)
    }

    static func cable(_ name: String, _ color: WireColor = .blue) -> Conductor {
        Conductor(role: .data, color: color, cable: name)
    }

    /// "2.5 mm² red" or "Cat6"
    var title: String {
        role.isCable ? (cable.isEmpty ? role.title : cable) : "\(Self.size(sizeMM2)) " + tr("mm²", "مم²") + " " + color.title
    }

    static func size(_ s: Double) -> String {
        s == s.rounded() ? String(Int(s)) : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), s)
    }
}

/// Why a run exists: what it joins. Auto routing makes every kind but manual.
enum CircuitKind: String, Codable, CaseIterable, Identifiable {
    case manual, lighting, lightingChain, switchFeed, sockets, appliance, applianceFeed, homeRun, data, water, drain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return tr("Manual run", "تمديد يدوي")
        case .lighting: return tr("Switch to light", "من المفتاح إلى الإضاءة")
        case .lightingChain: return tr("Light to light", "بين وحدات الإضاءة")
        case .switchFeed: return tr("Room box to switch", "من البواط إلى المفتاح")
        case .sockets: return tr("Room box and between sockets", "من البواط وبين البرايز")
        case .appliance: return tr("AC / heater switch to its unit", "من مفتاح التكييف / السخان إلى الجهاز")
        case .applianceFeed: return tr("AC / heater switch to the panel", "من مفتاح التكييف / السخان إلى الطبلون")
        case .homeRun: return tr("Room box to the panel", "من الغرفة (البواط) إلى الطبلون")
        case .data: return tr("IT outlet to the IT box", "من مخرج الإنترنت إلى صندوق الشبكة")
        case .water: return tr("Water supply", "تغذية المياه")
        case .drain: return tr("Drainage", "الصرف")
        }
    }

    var icon: String {
        switch self {
        case .manual: return "hand.draw"
        case .lighting, .lightingChain: return "lightbulb"
        case .switchFeed: return "lightswitch.on"
        case .sockets: return "powerplug"
        case .appliance, .applianceFeed: return "air.conditioner.horizontal"
        case .homeRun: return "square.grid.3x3"
        case .data: return "network"
        case .water: return "drop"
        case .drain: return "arrow.down.circle"
        }
    }

    /// The trade whose runs it is (manual runs belong to both)
    var trade: Trade? {
        switch self {
        case .manual: return nil
        case .water, .drain: return .plumbing
        default: return .electrical
        }
    }

    static func automatic(for trade: Trade) -> [CircuitKind] { allCases.filter { $0 != .manual && $0.trade == trade } }
    var isPipe: Bool { self == .water || self == .drain }
}

/// Defaults for runs, one entry per circuit kind: conduit size, conductors, under the floor or through the ceiling,
/// and whether auto routing makes it. Shared by all projects (Settings).
struct WiringSettings: Codable, Equatable {
    var conduitMM: [String: Int] = [:]
    var conductors: [String: [Conductor]] = [:]
    var underFloor: [String: Bool] = [:]
    var disabled: [String: Bool] = [:]
    /// Wire left in each box at both ends of a run (metres)
    var slack = 0.3
    /// Where conduits run in the slab: this far below the ceiling (metres)
    var ceilingDrop = 0.0

    init() {}

    func conduit(_ kind: CircuitKind) -> Int { conduitMM[kind.rawValue] ?? Self.standardConduit(kind) }
    func conductors(_ kind: CircuitKind) -> [Conductor] { conductors[kind.rawValue] ?? Self.standardConductors(kind) }
    func isUnderFloor(_ kind: CircuitKind) -> Bool { kind == .drain || (underFloor[kind.rawValue] ?? false) }
    func makes(_ kind: CircuitKind) -> Bool { kind != .manual && !(disabled[kind.rawValue] ?? false) }

    static func standardConduit(_ kind: CircuitKind) -> Int {
        switch kind {
        case .lighting, .lightingChain, .switchFeed: return 16
        case .sockets, .data, .manual, .water: return 20
        case .appliance, .applianceFeed, .homeRun: return 25
        case .drain: return 50
        }
    }

    /// Usual wiring: lights 2 × 1.5 mm², sockets 3 × 2.5 mm², AC and heater 3 × 4 mm², the room to the panel its lighting
    /// and socket circuits, an IT outlet one Cat6 cable
    static func standardConductors(_ kind: CircuitKind) -> [Conductor] {
        switch kind {
        case .lighting, .lightingChain:
            return [.wire(.switched, .red, 1.5), .wire(.neutral, .black, 1.5)]
        case .switchFeed:
            return [.wire(.line, .red, 1.5), .wire(.neutral, .black, 1.5)]
        case .sockets:
            return [.wire(.line, .red, 2.5), .wire(.neutral, .black, 2.5), .wire(.earth, .yellowGreen, 2.5)]
        case .appliance, .applianceFeed:
            return [.wire(.line, .red, 4), .wire(.neutral, .black, 4), .wire(.earth, .yellowGreen, 4)]
        case .homeRun:
            return [.wire(.line, .red, 2.5), .wire(.neutral, .black, 2.5), .wire(.earth, .yellowGreen, 2.5),
                    .wire(.line, .red, 1.5), .wire(.neutral, .black, 1.5)]
        case .data:
            return [.cable("Cat6")]
        case .manual:
            return [.wire(.line, .red, 2.5), .wire(.neutral, .black, 2.5)]
        case .water, .drain:
            return []
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conduitMM = (try? c.decode([String: Int].self, forKey: .conduitMM)) ?? [:]
        conductors = (try? c.decode([String: [Conductor]].self, forKey: .conductors)) ?? [:]
        underFloor = (try? c.decode([String: Bool].self, forKey: .underFloor)) ?? [:]
        disabled = (try? c.decode([String: Bool].self, forKey: .disabled)) ?? [:]
        slack = (try? c.decode(Double.self, forKey: .slack)) ?? 0.3
        ceilingDrop = (try? c.decode(Double.self, forKey: .ceilingDrop)) ?? 0
    }
}

// MARK: - Runs carry their wiring

extension TradeRoute {
    /// Wire (or cable) length of one conductor: the run and the slack left in the boxes at both ends
    func conductorLength(in design: TradeDesign, slack: Double) -> Double {
        length(in: design) + 2 * slack
    }

    /// "3 × 2.5 mm²" style summary of the conductors
    var conductorSummary: String {
        guard !conductors.isEmpty else { return "" }
        var groups: [(String, Int)] = []
        for c in conductors {
            let key = c.role.isCable ? (c.cable.isEmpty ? c.role.title : c.cable) : Conductor.size(c.sizeMM2) + tr(" mm²", " مم²")
            if let i = groups.firstIndex(where: { $0.0 == key }) { groups[i].1 += 1 } else { groups.append((key, 1)) }
        }
        return groups.map { "\($0.1)×\($0.0)" }.joined(separator: " + ")
    }
}
