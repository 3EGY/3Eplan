import Foundation

/// Where a lamp throws its light
enum LightShape: String, Codable, CaseIterable, Identifiable {
    /// Along its axis: a ceiling lamp shines down, a wall lamp into the room
    case down
    /// Both ways along a wall: up and down
    case upDown
    /// All around
    case round

    var id: String { rawValue }
    var title: String {
        switch self {
        case .down: return tr("One way", "اتجاه واحد")
        case .upDown: return tr("Up and down", "لأعلى ولأسفل")
        case .round: return tr("All around", "كل الاتجاهات")
        }
    }
}

/// The light of one lamp: what its maker prints on the box, how it spreads, and which switch works it.
struct LightSpec: Codable, Equatable {
    var watts = 9.0
    var lumens = 800.0
    /// Colour of white light: 2700 warm … 6500 daylight
    var kelvin = 3000.0
    /// Full angle of its beam, degrees: at its edge the light is half as strong
    var beam = 60.0
    /// Full angle it reaches at all (a tenth as strong): close to the beam = a sharp edge, wide = a soft one
    var field = 95.0
    var shape = LightShape.down
    /// How true colours look under it, 0…100
    var cri = 80
    /// Turned down to this share of its light, 0…1
    var level = 1.0
    /// What is left of its light after some use and dust, 0…1
    var maintenance = 1.0
    /// Where it points: tipped away from its axis, and which way, degrees
    var tilt = 0.0
    var turn = 0.0
    /// Coloured light, "#RRGGBB" (nothing: white by its kelvin)
    var color: String?
    /// File of the lighting library it follows
    var ies: String?
    /// The switch that works it, and which of its buttons (nothing: the one its wires come from)
    var switchId: UUID?
    var gang: Int?
    /// Taken off every switch by the user
    var noSwitch: Bool?

    init() {}

    init(watts: Double, lumens: Double, kelvin: Double, beam: Double, field: Double, shape: LightShape = .down) {
        self.watts = watts
        self.lumens = lumens
        self.kelvin = kelvin
        self.beam = beam
        self.field = field
        self.shape = shape
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: key)) ?? fallback }
        watts = v(.watts, watts)
        lumens = v(.lumens, lumens)
        kelvin = v(.kelvin, kelvin)
        beam = v(.beam, beam)
        field = v(.field, field)
        shape = v(.shape, shape)
        cri = v(.cri, cri)
        level = v(.level, level)
        maintenance = v(.maintenance, maintenance)
        tilt = v(.tilt, tilt)
        turn = v(.turn, turn)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        ies = try? c.decodeIfPresent(String.self, forKey: .ies)
        switchId = try? c.decodeIfPresent(UUID.self, forKey: .switchId)
        gang = try? c.decodeIfPresent(Int.self, forKey: .gang)
        noSwitch = try? c.decodeIfPresent(Bool.self, forKey: .noSwitch)
    }

    /// Lumens for each watt
    var efficacy: Double { watts > 0 ? lumens / watts : 0 }

    /// What a lamp of this type usually is
    static func standard(_ typeId: String, size: Vec3 = Vec3(1, 0, 0)) -> LightSpec {
        switch typeId {
        case "el.lspot": return LightSpec(watts: 7, lumens: 600, kelvin: 3000, beam: 38, field: 62)
        case "el.lchand": return LightSpec(watts: 36, lumens: 3200, kelvin: 2700, beam: 360, field: 360, shape: .round)
        case "el.lpanel": return LightSpec(watts: 40, lumens: 4000, kelvin: 4000, beam: 110, field: 160)
        case "el.lstrip":
            let metres = max(size.x, 0.1)
            return LightSpec(watts: (12 * metres).rounded(), lumens: (1000 * metres).rounded(), kelvin: 3000, beam: 120, field: 165)
        case "el.lwall": return LightSpec(watts: 8, lumens: 640, kelvin: 3000, beam: 70, field: 120, shape: .upDown)
        case "el.lout": return LightSpec(watts: 12, lumens: 960, kelvin: 3000, beam: 360, field: 360, shape: .round)
        default: return LightSpec(watts: 18, lumens: 1600, kelvin: 3000, beam: 120, field: 165)
        }
    }

    // MARK: - Colour

    /// Red, green and blue of its light (linear), as bright as white of the same lumens
    var rgb: (r: Double, g: Double, b: Double) {
        if let color, let c = DrawingColor(hex: color) {
            return Self.evened(Self.linear(c.r), Self.linear(c.g), Self.linear(c.b))
        }
        // Seen by an eye used to an evening at home: about 4000 K looks white
        let here = Self.blackBody(kelvin), white = Self.blackBody(4000)
        return Self.evened(here.0 / white.0, here.1 / white.1, here.2 / white.2)
    }

    static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }

    private static func evened(_ r: Double, _ g: Double, _ b: Double) -> (r: Double, g: Double, b: Double) {
        let y = max(0.2126 * r + 0.7152 * g + 0.0722 * b, 0.02)
        return (r / y, g / y, b / y)
    }

    /// Colour of something glowing at this temperature (linear)
    static func blackBody(_ kelvin: Double) -> (Double, Double, Double) {
        let t = min(max(kelvin, 1500), 12000) / 100
        let r: Double = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g: Double = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b: Double = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        func one(_ v: Double) -> Double { max(linear(min(max(v, 0), 255) / 255), 0.004) }
        return (one(r), one(g), one(b))
    }

    /// For a swatch on screen
    var swatch: String {
        if let color { return color }
        let c = Self.blackBody(kelvin)
        func s(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return DrawingColor(s(c.0), s(c.1), s(c.2)).hex
    }

    /// Follows a file of the library: its watts, lumens and angles
    mutating func follow(_ p: Photometry, file: String) {
        ies = file
        lumens = p.lumens.rounded()
        if p.watts > 0 { watts = (p.watts * 10).rounded() / 10 }
        if let k = p.kelvin { kelvin = k }
        if let c = p.cri { cri = c }
        beam = p.beam
        field = p.field
    }
}

/// Bulbs and tones people know, to pick from
struct LightPreset: Identifiable {
    var id: String
    var title: String
    var value: Double
    var second = 0.0

    /// Watts and lumens of everyday LED lamps
    static var bulbs: [LightPreset] {
        [(5, 450), (7, 600), (9, 806), (12, 1055), (15, 1500), (18, 1800), (24, 2400), (36, 3600), (48, 4800)].map { w, l in
            LightPreset(id: "\(w)w", title: tr("\(w) W · \(l) lm", "\(w) واط · \(l) لومن"), value: Double(w), second: Double(l))
        }
    }

    static var tones: [LightPreset] {
        [LightPreset(id: "2700", title: tr("Warm 2700", "دافئ 2700"), value: 2700),
         LightPreset(id: "3000", title: tr("Warm 3000", "دافئ 3000"), value: 3000),
         LightPreset(id: "4000", title: tr("Neutral 4000", "محايد 4000"), value: 4000),
         LightPreset(id: "5000", title: tr("Cool 5000", "بارد 5000"), value: 5000),
         LightPreset(id: "6500", title: tr("Daylight 6500", "نهاري 6500"), value: 6500)]
    }

    /// Beam and field angles
    static var beams: [LightPreset] {
        [LightPreset(id: "15", title: tr("Narrow 15°", "ضيّق 15°"), value: 15, second: 28),
         LightPreset(id: "24", title: tr("Spot 24°", "سبوت 24°"), value: 24, second: 42),
         LightPreset(id: "38", title: tr("Spot 38°", "سبوت 38°"), value: 38, second: 62),
         LightPreset(id: "60", title: tr("Medium 60°", "متوسط 60°"), value: 60, second: 95),
         LightPreset(id: "90", title: tr("Wide 90°", "واسع 90°"), value: 90, second: 135),
         LightPreset(id: "120", title: tr("Very wide 120°", "واسع جدًا 120°"), value: 120, second: 165)]
    }
}

extension PlanItem {
    /// A lamp that gives light in the lighting scene
    var isLamp: Bool { RoutePlanner.lights.contains(typeId) }
    var isLightSwitch: Bool { RoutePlanner.lightingSwitches.contains(typeId) }
    /// Its own light settings, else the usual ones of its type
    var lightSpec: LightSpec { light ?? LightSpec.standard(typeId, size: resolvedSize) }
    /// Buttons of a light switch
    var gangCount: Int { typeId == "el.sw2" ? 2 : typeId == "el.sw3" ? 3 : 1 }
}

/// Ready-made lamps the library starts with, so it is never empty
enum BuiltInLights {
    struct Entry: Identifiable {
        var id: String
        var en: String
        var ar: String
        var beam: Double
        var field: Double
        var shape: LightShape
        var watts: Double
        var lumens: Double
        var title: String { tr(en, ar) }
    }

    static let all: [Entry] = [
        Entry(id: "std:spot15", en: "Narrow spot 15°", ar: "سبوت ضيّق 15°", beam: 15, field: 28, shape: .down, watts: 7, lumens: 600),
        Entry(id: "std:spot24", en: "Spot 24°", ar: "سبوت 24°", beam: 24, field: 42, shape: .down, watts: 7, lumens: 600),
        Entry(id: "std:spot38", en: "Spot 38°", ar: "سبوت 38°", beam: 38, field: 62, shape: .down, watts: 7, lumens: 600),
        Entry(id: "std:down60", en: "Downlight 60°", ar: "داون لايت 60°", beam: 60, field: 95, shape: .down, watts: 12, lumens: 1050),
        Entry(id: "std:down90", en: "Downlight 90°", ar: "داون لايت 90°", beam: 90, field: 135, shape: .down, watts: 18, lumens: 1700),
        Entry(id: "std:panel", en: "Flat panel 120°", ar: "بانل مسطّح 120°", beam: 120, field: 165, shape: .down, watts: 40, lumens: 4000),
        Entry(id: "std:wall", en: "Wall light, up and down", ar: "أبليك لأعلى ولأسفل", beam: 50, field: 85, shape: .upDown, watts: 8, lumens: 640),
        Entry(id: "std:bulb", en: "Bare bulb", ar: "لمبة مكشوفة", beam: 360, field: 360, shape: .round, watts: 9, lumens: 806),
    ]

    static func entry(_ id: String) -> Entry? { all.first { $0.id == id } }

    static func photometry(_ id: String) -> Photometry? {
        guard let e = entry(id) else { return nil }
        var p = Photometry.made(beam: e.beam, field: e.field, shape: e.shape)
        let scale = e.lumens / max(p.lumens, 1e-9)
        p.candela = p.candela.map { row in row.map { $0 * scale } }
        p.name = e.title
        p.maker = "3Eplan"
        p.watts = e.watts
        return p
    }
}
