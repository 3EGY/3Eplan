import Foundation

/// What to do when a proposed switch is placed close to a door.
enum DoorRuleMode: String, Codable, CaseIterable, Identifiable {
    case ask, always, never
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return tr("Ask me", "اسألني")
        case .always: return tr("Snap automatically", "اضبط تلقائيًا")
        case .never: return tr("Keep where tapped", "اتركه مكان الضغط")
        }
    }
}

/// What to do when a proposed socket lands at (or very near) a switch.
enum SocketNearSwitchAction: String, Codable, CaseIterable, Identifiable {
    case ask, shiftRight, shiftLeft, below, keep
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return tr("Ask me", "اسألني")
        case .shiftRight: return tr("Shift right", "إزاحة يمين")
        case .shiftLeft: return tr("Shift left", "إزاحة يسار")
        case .below: return tr("Below the switch", "أسفل المفتاح")
        case .keep: return tr("Keep where tapped", "اتركها مكان الضغط")
        }
    }
}

/// Default values and placement rules, one section per trade. Stored on the device; every value is editable in Settings.
struct TradeSettings: Codable, Equatable {
    struct Electrical: Codable, Equatable {
        var switchHeight = 1.20
        var socketHeight = 0.50
        var wallLightHeight = 1.80
        var lowCurrentLowHeight = 0.50
        var lowCurrentHighHeight = 1.80
        var splitACBelowCeiling = 0.30
        var windowACHeight = 1.60
        /// Distance between the switch and the door edge, on the handle side
        var doorOffset = 0.20
        /// A switch tapped closer than this to a door triggers the door rule
        var doorRuleRange = 0.60
        var doorRule: DoorRuleMode = .ask
        /// A socket tapped within this distance of a switch triggers the socket rule
        var socketNearSwitchRange = 0.25
        var socketNearSwitch: SocketNearSwitchAction = .ask
        /// Centre-to-centre distance when shifting a socket beside a switch
        var socketShift = 0.15
        /// Height used when the socket goes below the switch
        var socketBelowHeight = 0.50
        /// Refuse positions inside doors and windows
        var avoidOpenings = true
        /// Proposed elements of the same family closer than this share one plate
        var mergeDistance = 0.12
    }

    struct Plumbing: Codable, Equatable {
        /// Default elevation of new pipe runs above the floor
        var pipeElevation = 0.30
        var defaultPipeDiameter = 25
    }

    struct Finishes: Codable, Equatable {
        var coats = 2
        /// m² covered by one litre per coat
        var coverage = 10.0
        var wastePercent = 10.0
        var deductOpenings = true
        var includeCeilingInPaint = true
    }

    struct Carpentry: Codable, Equatable {
        var skirtingHeight = 0.10
        var deductDoorsFromSkirting = true
    }

    /// Wall sizes the walls of every project can follow (each wall can be unlinked to keep its own)
    struct Building: Codable, Equatable {
        var wallThickness = 0.12
        var wallHeight = 3.0
    }

    var building = Building()
    var electrical = Electrical()
    var plumbing = Plumbing()
    var finishes = Finishes()
    var carpentry = Carpentry()
    /// Per-type default centre heights (metres) that override the catalog value
    var heightOverrides: [String: Double] = [:]
    /// Symbol sizes, network colours, element sizes and colours
    var look = TradeLook()
    /// Conduit sizes, wires and colours, under the floor or not, for each kind of run
    var wiring = WiringSettings()
    /// Route review limits
    var maxRunMeters = 20.0
    var maxBends = 2

    init() {}

    static let standard = TradeSettings()

    /// Decodes settings saved by an older build: unknown keys are ignored and missing keys keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        building = (try? c.decode(Building.self, forKey: .building)) ?? Building()
        electrical = (try? c.decode(Electrical.self, forKey: .electrical)) ?? Electrical()
        plumbing = (try? c.decode(Plumbing.self, forKey: .plumbing)) ?? Plumbing()
        finishes = (try? c.decode(Finishes.self, forKey: .finishes)) ?? Finishes()
        carpentry = (try? c.decode(Carpentry.self, forKey: .carpentry)) ?? Carpentry()
        heightOverrides = (try? c.decode([String: Double].self, forKey: .heightOverrides)) ?? [:]
        look = (try? c.decode(TradeLook.self, forKey: .look)) ?? TradeLook()
        wiring = (try? c.decode(WiringSettings.self, forKey: .wiring)) ?? WiringSettings()
        maxRunMeters = (try? c.decode(Double.self, forKey: .maxRunMeters)) ?? 20
        maxBends = (try? c.decode(Int.self, forKey: .maxBends)) ?? 2
    }

    /// Default centre height above the floor for a wall element on a wall of the given height.
    func defaultHeight(_ item: CatalogItem, wallHeight: Double) -> Double {
        if let custom = heightOverrides[item.id] { return clamp(custom, item, wallHeight) }
        let e = electrical
        let value: Double
        switch item.rule {
        case .switchHeight: value = e.switchHeight
        case .socketHeight: value = e.socketHeight
        case .wallLight: value = e.wallLightHeight
        case .lowCurrentLow: value = e.lowCurrentLowHeight
        case .lowCurrentHigh: value = e.lowCurrentHighHeight
        case .splitAC: value = wallHeight - e.splitACBelowCeiling
        case .windowAC: value = e.windowACHeight
        case .fixed: value = item.height
        case .ceiling: value = wallHeight - item.size.z / 2
        case .floor: value = item.size.z / 2
        }
        return clamp(value, item, wallHeight)
    }

    private func clamp(_ h: Double, _ item: CatalogItem, _ wallHeight: Double) -> Double {
        let half = min(item.size.z / 2, wallHeight / 2)
        return min(max(h, half), max(wallHeight - half, half))
    }
}

extension TradeSettings.Electrical {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: key)) ?? fallback }
        switchHeight = v(.switchHeight, switchHeight)
        socketHeight = v(.socketHeight, socketHeight)
        wallLightHeight = v(.wallLightHeight, wallLightHeight)
        lowCurrentLowHeight = v(.lowCurrentLowHeight, lowCurrentLowHeight)
        lowCurrentHighHeight = v(.lowCurrentHighHeight, lowCurrentHighHeight)
        splitACBelowCeiling = v(.splitACBelowCeiling, splitACBelowCeiling)
        windowACHeight = v(.windowACHeight, windowACHeight)
        doorOffset = v(.doorOffset, doorOffset)
        doorRuleRange = v(.doorRuleRange, doorRuleRange)
        doorRule = v(.doorRule, doorRule)
        socketNearSwitchRange = v(.socketNearSwitchRange, socketNearSwitchRange)
        socketNearSwitch = v(.socketNearSwitch, socketNearSwitch)
        socketShift = v(.socketShift, socketShift)
        socketBelowHeight = v(.socketBelowHeight, socketBelowHeight)
        avoidOpenings = v(.avoidOpenings, avoidOpenings)
        mergeDistance = v(.mergeDistance, mergeDistance)
    }
}

extension TradeSettings.Building {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wallThickness = (try? c.decode(Double.self, forKey: .wallThickness)) ?? wallThickness
        wallHeight = (try? c.decode(Double.self, forKey: .wallHeight)) ?? wallHeight
    }
}
