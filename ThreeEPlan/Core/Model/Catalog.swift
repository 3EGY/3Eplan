import Foundation

/// The five trades. Each trade has nested groups and items (Trade → Group → Item).
enum Trade: String, Codable, CaseIterable, Identifiable {
    case electrical, plumbing, finishes, carpentry, furniture

    var id: String { rawValue }

    var title: String {
        switch self {
        case .electrical: return tr("Electrical", "كهرباء")
        case .plumbing: return tr("Plumbing", "سباكة")
        case .finishes: return tr("Paint & finishes", "دهانات وتشطيبات")
        case .carpentry: return tr("Carpentry", "نجارة")
        case .furniture: return tr("Furnishing", "فرش")
        }
    }

    var icon: String {
        switch self {
        case .electrical: return "bolt.fill"
        case .plumbing: return "drop.fill"
        case .finishes: return "paintbrush.fill"
        case .carpentry: return "hammer.fill"
        case .furniture: return "sofa.fill"
        }
    }

    /// Prefix of the element codes: E-001, P-001 …
    var codePrefix: String {
        switch self {
        case .electrical: return "E"
        case .plumbing: return "P"
        case .finishes: return "F"
        case .carpentry: return "C"
        case .furniture: return "U"
        }
    }

    /// Trades whose elements are placed as points (finishes are applied to room surfaces instead).
    var placesItems: Bool { self != .finishes }
}

/// Network a point belongs to; routes (conduits / pipes) only join points of the same layer.
enum SystemLayer: String, Codable, CaseIterable, Identifiable {
    case power, lighting, data, fire, camera, coldWater, hotWater, drain, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .power: return tr("Power", "قوى")
        case .lighting: return tr("Lighting", "إنارة")
        case .data: return tr("Data & low current", "تيار خفيف")
        case .fire: return tr("Fire alarm", "إنذار حريق")
        case .camera: return tr("CCTV", "كاميرات")
        case .coldWater: return tr("Cold water", "مياه باردة")
        case .hotWater: return tr("Hot water", "مياه ساخنة")
        case .drain: return tr("Drainage", "صرف")
        case .none: return tr("General", "عام")
        }
    }

    var isLowVoltage: Bool { self == .data || self == .fire || self == .camera }

    var trade: Trade? {
        switch self {
        case .power, .lighting, .data, .fire, .camera: return .electrical
        case .coldWater, .hotWater, .drain: return .plumbing
        case .none: return nil
        }
    }

    var isRoutable: Bool { self != .none }

    static func routable(for trade: Trade) -> [SystemLayer] {
        allCases.filter { $0.trade == trade }
    }
}

enum MountKind: String, Codable {
    case wall, ceiling, floor
}

/// How the default height of a wall element is chosen (values live in TradeSettings).
enum HeightRule: String, Codable {
    case switchHeight, socketHeight, wallLight, lowCurrentLow, lowCurrentHigh, splitAC, windowAC, fixed, ceiling, floor
}

/// Behaviour family used by the placement rules.
enum ItemFamily: String, Codable {
    /// Follows the door rule (fixed distance from the door edge on the handle side)
    case switchFamily
    /// Follows the socket-near-switch rule (shift beside, or drop below the switch)
    case socketFamily
    case other
}

struct CatalogGroup: Identifiable, Hashable {
    let id: String
    let trade: Trade
    let en: String
    let ar: String
    let icon: String
    var title: String { tr(en, ar) }
}

struct CatalogItem: Identifiable, Hashable {
    let id: String
    let group: String
    let en: String
    let ar: String
    /// Short symbol drawn on plans, e.g. SW2
    let code: String
    let icon: String
    let mount: MountKind
    let rule: HeightRule
    /// Centre height above the floor when rule == .fixed (metres)
    let height: Double
    let layer: SystemLayer
    let family: ItemFamily
    /// Box size in metres: x = width, y = depth, z = height
    let size: Vec3
    /// A distribution point that may start routes of its trade (panel, tank, heater)
    let isSource: Bool

    var title: String { tr(en, ar) }

    var trade: Trade {
        switch id.prefix(3) {
        case "pl.": return .plumbing
        case "cp.": return .carpentry
        case "fu.": return .furniture
        default: return .electrical
        }
    }
}

enum SurfaceKind: String, Codable, CaseIterable, Identifiable {
    case walls, ceiling, floor
    var id: String { rawValue }
    var title: String {
        switch self {
        case .walls: return tr("Walls", "الحوائط")
        case .ceiling: return tr("Ceiling", "السقف")
        case .floor: return tr("Floor", "الأرضية")
        }
    }
}

struct FinishType: Identifiable, Hashable {
    let id: String
    let surface: SurfaceKind
    let en: String
    let ar: String
    var title: String { tr(en, ar) }
}

enum Catalog {
    static let groups: [CatalogGroup] = [
        CatalogGroup(id: "el.switches", trade: .electrical, en: "Switches", ar: "مفاتيح", icon: "lightswitch.on"),
        CatalogGroup(id: "el.sockets", trade: .electrical, en: "Sockets", ar: "برايز", icon: "powerplug"),
        CatalogGroup(id: "el.lighting", trade: .electrical, en: "Lighting", ar: "إنارة", icon: "lightbulb"),
        CatalogGroup(id: "el.low", trade: .electrical, en: "Low current", ar: "تيار خفيف", icon: "network"),
        CatalogGroup(id: "el.ac", trade: .electrical, en: "AC & fans", ar: "تكييف ومراوح", icon: "air.conditioner.horizontal"),
        CatalogGroup(id: "el.panels", trade: .electrical, en: "Panels & boxes", ar: "لوحات وعلب", icon: "square.grid.3x3"),
        CatalogGroup(id: "el.safety", trade: .electrical, en: "Safety", ar: "أمان وحريق", icon: "smoke"),
        CatalogGroup(id: "pl.supply", trade: .plumbing, en: "Water points", ar: "نقاط تغذية", icon: "drop"),
        CatalogGroup(id: "pl.drain", trade: .plumbing, en: "Drainage", ar: "صرف", icon: "arrow.down.circle"),
        CatalogGroup(id: "pl.fixtures", trade: .plumbing, en: "Sanitary ware", ar: "أدوات صحية", icon: "shower"),
        CatalogGroup(id: "pl.equipment", trade: .plumbing, en: "Equipment", ar: "أجهزة", icon: "heater.vertical"),
        CatalogGroup(id: "cp.cabinets", trade: .carpentry, en: "Cabinets & kitchens", ar: "دواليب ومطابخ", icon: "cabinet"),
        CatalogGroup(id: "cp.trim", trade: .carpentry, en: "Shelves & cladding", ar: "أرفف وتكسيات", icon: "rectangle.split.3x1"),
        CatalogGroup(id: "fu.living", trade: .furniture, en: "Living", ar: "معيشة", icon: "sofa"),
        CatalogGroup(id: "fu.bedroom", trade: .furniture, en: "Bedroom", ar: "نوم", icon: "bed.double"),
        CatalogGroup(id: "fu.dining", trade: .furniture, en: "Dining & office", ar: "سفرة ومكتب", icon: "table.furniture"),
        CatalogGroup(id: "fu.appliances", trade: .furniture, en: "Appliances", ar: "أجهزة منزلية", icon: "refrigerator"),
        CatalogGroup(id: "fu.other", trade: .furniture, en: "Other", ar: "أخرى", icon: "shippingbox"),
    ]

    static let items: [CatalogItem] = electrical + plumbing + carpentry + furniture

    static let finishes: [FinishType] = [
        FinishType(id: "fin.plastic", surface: .walls, en: "Plastic (emulsion) paint", ar: "دهان بلاستيك"),
        FinishType(id: "fin.oil", surface: .walls, en: "Oil paint", ar: "دهان زيت"),
        FinishType(id: "fin.decor", surface: .walls, en: "Decorative / velvet paint", ar: "دهان ديكوري / قطيفة"),
        FinishType(id: "fin.wallpaper", surface: .walls, en: "Wallpaper", ar: "ورق حائط"),
        FinishType(id: "fin.walltile", surface: .walls, en: "Wall ceramic", ar: "سيراميك حوائط"),
        FinishType(id: "fin.ceilpaint", surface: .ceiling, en: "Ceiling paint", ar: "دهان سقف"),
        FinishType(id: "fin.gypsum", surface: .ceiling, en: "Gypsum board ceiling", ar: "سقف جبس بورد"),
        FinishType(id: "fin.floortile", surface: .floor, en: "Ceramic / porcelain", ar: "سيراميك / بورسلين"),
        FinishType(id: "fin.parquet", surface: .floor, en: "Parquet / HDF", ar: "باركيه"),
        FinishType(id: "fin.marble", surface: .floor, en: "Marble", ar: "رخام"),
    ]

    private static let index: [String: CatalogItem] = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    static func item(_ id: String) -> CatalogItem {
        index[id] ?? CatalogItem(id: id, group: "fu.other", en: "Element", ar: "عنصر", code: "?", icon: "questionmark.square",
                                 mount: .wall, rule: .fixed, height: 1.0, layer: .none, family: .other,
                                 size: Vec3(0.1, 0.05, 0.1), isSource: false)
    }

    static func exists(_ id: String) -> Bool { index[id] != nil }

    static func groups(for trade: Trade) -> [CatalogGroup] { groups.filter { $0.trade == trade } }
    static func items(in group: String) -> [CatalogItem] { items.filter { $0.group == group } }
    static func items(for trade: Trade) -> [CatalogItem] { items.filter { $0.trade == trade } }
    static func group(_ id: String) -> CatalogGroup? { groups.first { $0.id == id } }
    static func finish(_ id: String) -> FinishType? { finishes.first { $0.id == id } }
    static func finishes(for surface: SurfaceKind) -> [FinishType] { finishes.filter { $0.surface == surface } }

    /// Catalog type for an object recognised by RoomPlan (category key from RoomPlanAdapter.objectKey).
    static func typeId(forScanned key: String, inBathroom: Bool) -> String {
        switch key {
        case "bed": return "fu.bed"
        case "sofa": return "fu.sofa"
        case "chair": return "fu.chair"
        case "table": return "fu.diningtable"
        case "storage": return "fu.storage"
        case "television": return "fu.tv"
        case "refrigerator": return "fu.fridge"
        case "oven", "stove": return "fu.oven"
        case "washerDryer": return "fu.washer"
        case "dishwasher": return "fu.dishwasher"
        case "fireplace": return "fu.fireplace"
        case "stairs": return "fu.stairs"
        case "toilet": return "pl.wc"
        case "bathtub": return "pl.bathtub"
        case "sink": return inBathroom ? "pl.basin" : "pl.sink"
        default: return "fu.other"
        }
    }

    // MARK: - Definitions

    private static func wall(_ id: String, _ group: String, _ en: String, _ ar: String, _ code: String, _ icon: String,
                             rule: HeightRule = .fixed, h: Double = 1.2, layer: SystemLayer, family: ItemFamily = .other,
                             size: Vec3 = Vec3(0.08, 0.02, 0.08), source: Bool = false) -> CatalogItem {
        CatalogItem(id: id, group: group, en: en, ar: ar, code: code, icon: icon, mount: .wall, rule: rule, height: h,
                    layer: layer, family: family, size: size, isSource: source)
    }

    private static func ceiling(_ id: String, _ group: String, _ en: String, _ ar: String, _ code: String, _ icon: String,
                                layer: SystemLayer, size: Vec3 = Vec3(0.12, 0.12, 0.04)) -> CatalogItem {
        CatalogItem(id: id, group: group, en: en, ar: ar, code: code, icon: icon, mount: .ceiling, rule: .ceiling, height: 0,
                    layer: layer, family: .other, size: size, isSource: false)
    }

    private static func floor(_ id: String, _ group: String, _ en: String, _ ar: String, _ code: String, _ icon: String,
                              layer: SystemLayer = .none, size: Vec3, source: Bool = false) -> CatalogItem {
        CatalogItem(id: id, group: group, en: en, ar: ar, code: code, icon: icon, mount: .floor, rule: .floor, height: 0,
                    layer: layer, family: .other, size: size, isSource: source)
    }

    private static let electrical: [CatalogItem] = [
        wall("el.sw1", "el.switches", "Single switch", "مفتاح مفرد", "SW1", "lightswitch.on", rule: .switchHeight, layer: .lighting, family: .switchFamily),
        wall("el.sw2", "el.switches", "Double switch", "مفتاح مزدوج", "SW2", "switch.2", rule: .switchHeight, layer: .lighting, family: .switchFamily, size: Vec3(0.12, 0.02, 0.08)),
        wall("el.sw3", "el.switches", "Triple switch", "مفتاح ثلاثي", "SW3", "slider.horizontal.3", rule: .switchHeight, layer: .lighting, family: .switchFamily, size: Vec3(0.15, 0.02, 0.08)),
        wall("el.sw2way", "el.switches", "Two-way switch", "مفتاح سلم (تحويلة)", "2W", "arrow.left.arrow.right", rule: .switchHeight, layer: .lighting, family: .switchFamily),
        wall("el.swdim", "el.switches", "Dimmer", "مفتاح ديمر", "DIM", "dial.low", rule: .switchHeight, layer: .lighting, family: .switchFamily),
        wall("el.swac", "el.switches", "AC switch", "مفتاح تكييف", "SAC", "snowflake", rule: .switchHeight, layer: .power, family: .switchFamily),
        wall("el.swheater", "el.switches", "Heater switch", "مفتاح سخان", "SWH", "water.waves", rule: .switchHeight, layer: .power, family: .switchFamily),
        wall("el.swshutter", "el.switches", "Shutter switch", "مفتاح شتر", "SSH", "rectangle.split.1x2", rule: .switchHeight, layer: .power, family: .switchFamily),
        wall("el.bell", "el.switches", "Bell push", "زر جرس", "BEL", "bell", rule: .switchHeight, layer: .lighting, family: .switchFamily),

        wall("el.so1", "el.sockets", "Single socket", "بريزة مفردة", "S", "powerplug", rule: .socketHeight, layer: .power, family: .socketFamily),
        wall("el.so2", "el.sockets", "Double socket", "بريزة مزدوجة", "S2", "powerplug.fill", rule: .socketHeight, layer: .power, family: .socketFamily, size: Vec3(0.15, 0.02, 0.08)),
        wall("el.so16", "el.sockets", "16 A power socket", "بريزة قوى 16 أمبير", "S16", "bolt", rule: .socketHeight, layer: .power, family: .socketFamily),
        wall("el.soac", "el.sockets", "AC socket", "بريزة تكييف", "SAC", "snowflake", rule: .fixed, h: 2.2, layer: .power, family: .socketFamily),
        wall("el.soheater", "el.sockets", "Heater socket", "بريزة سخان", "SH", "flame", rule: .fixed, h: 1.8, layer: .power, family: .socketFamily),
        wall("el.socooker", "el.sockets", "Cooker outlet", "مخرج بوتاجاز / فرن", "CK", "flame.fill", rule: .socketHeight, layer: .power, family: .socketFamily),
        wall("el.sousb", "el.sockets", "USB socket", "بريزة USB", "USB", "cable.connector", rule: .socketHeight, layer: .power, family: .socketFamily),
        wall("el.sowp", "el.sockets", "Waterproof socket", "بريزة مقاومة للماء", "SWP", "drop.triangle", rule: .socketHeight, layer: .power, family: .socketFamily),

        ceiling("el.lceil", "el.lighting", "Ceiling light", "إضاءة سقف", "L", "lamp.ceiling", layer: .lighting),
        ceiling("el.lspot", "el.lighting", "Spotlight", "سبوت لايت", "SP", "light.recessed", layer: .lighting, size: Vec3(0.08, 0.08, 0.03)),
        ceiling("el.lchand", "el.lighting", "Chandelier", "نجفة", "CH", "lamp.ceiling.inverse", layer: .lighting, size: Vec3(0.6, 0.6, 0.5)),
        ceiling("el.lpanel", "el.lighting", "LED panel", "بانل LED", "PNL", "rectangle.inset.filled", layer: .lighting, size: Vec3(0.6, 0.6, 0.03)),
        ceiling("el.lstrip", "el.lighting", "LED strip (per run)", "شريط LED", "LS", "light.strip.2", layer: .lighting, size: Vec3(1.0, 0.03, 0.02)),
        wall("el.lwall", "el.lighting", "Wall light", "أبليك (إضاءة حائط)", "WL", "light.max", rule: .wallLight, layer: .lighting, size: Vec3(0.15, 0.1, 0.2)),
        wall("el.lout", "el.lighting", "Outdoor light", "إضاءة خارجية", "OL", "sun.max", rule: .fixed, h: 2.2, layer: .lighting, size: Vec3(0.15, 0.1, 0.2)),

        wall("el.data", "el.low", "Data outlet", "مخرج إنترنت", "IT", "network", rule: .lowCurrentLow, layer: .data, family: .socketFamily),
        wall("el.datahigh", "el.low", "High data outlet", "مخرج إنترنت علوي", "ITH", "network", rule: .lowCurrentHigh, layer: .data, family: .socketFamily),
        wall("el.tel", "el.low", "Telephone outlet", "مخرج تليفون", "TEL", "phone", rule: .lowCurrentLow, layer: .data, family: .socketFamily),
        wall("el.tv", "el.low", "TV / satellite outlet", "مخرج دش / تلفزيون", "TV", "tv", rule: .lowCurrentLow, layer: .data, family: .socketFamily),
        wall("el.tvhigh", "el.low", "Wall-mounted TV outlet", "مخرج تلفزيون معلق", "TVH", "tv", rule: .lowCurrentHigh, layer: .data, family: .socketFamily),
        wall("el.intercom", "el.low", "Intercom", "إنتركم", "IC", "speaker.wave.2", rule: .fixed, h: 1.5, layer: .data),
        wall("el.router", "el.low", "Router / data rack", "راوتر / راك", "R", "wifi.router", rule: .fixed, h: 2.0, layer: .data, size: Vec3(0.3, 0.1, 0.2), source: true),
        ceiling("el.camera", "el.low", "CCTV camera", "كاميرا مراقبة", "CAM", "video", layer: .camera),

        wall("el.acsplit", "el.ac", "Split AC unit", "وحدة تكييف سبليت", "AC", "air.conditioner.horizontal", rule: .splitAC, layer: .power, size: Vec3(0.9, 0.25, 0.3)),
        wall("el.acwindow", "el.ac", "Window AC", "تكييف شباك", "ACW", "air.conditioner.vertical", rule: .windowAC, layer: .power, size: Vec3(0.6, 0.6, 0.45)),
        ceiling("el.accassette", "el.ac", "Cassette AC", "تكييف كاسيت", "ACC", "square.grid.2x2", layer: .power, size: Vec3(0.6, 0.6, 0.3)),
        ceiling("el.fan", "el.ac", "Ceiling fan", "مروحة سقف", "FAN", "fan.ceiling", layer: .power, size: Vec3(1.2, 1.2, 0.4)),
        wall("el.exhaust", "el.ac", "Exhaust fan", "شفاط", "EX", "fan", rule: .fixed, h: 2.2, layer: .power, size: Vec3(0.25, 0.1, 0.25)),

        wall("el.db", "el.panels", "Distribution board", "لوحة توزيع", "DB", "square.grid.3x3", rule: .fixed, h: 1.6, layer: .power, size: Vec3(0.4, 0.1, 0.5), source: true),
        wall("el.meter", "el.panels", "Meter", "عداد", "MTR", "gauge", rule: .fixed, h: 1.6, layer: .power, size: Vec3(0.3, 0.15, 0.4)),
        ceiling("el.jb", "el.panels", "Junction box", "علبة تجميع (بواط)", "JB", "square.dashed", layer: .power, size: Vec3(0.1, 0.1, 0.05)),

        ceiling("el.smoke", "el.safety", "Smoke detector", "كاشف دخان", "SD", "smoke", layer: .fire),
        ceiling("el.heat", "el.safety", "Heat detector", "كاشف حرارة", "HD", "thermometer.medium", layer: .fire),
        wall("el.emergency", "el.safety", "Emergency light", "إضاءة طوارئ", "EM", "light.beacon.max", rule: .fixed, h: 2.3, layer: .fire, size: Vec3(0.3, 0.06, 0.1)),
    ]

    private static let plumbing: [CatalogItem] = [
        wall("pl.cold", "pl.supply", "Cold water point", "نقطة مياه باردة", "CW", "drop", rule: .fixed, h: 0.6, layer: .coldWater, size: Vec3(0.06, 0.04, 0.06)),
        wall("pl.hot", "pl.supply", "Hot water point", "نقطة مياه ساخنة", "HW", "drop.fill", rule: .fixed, h: 0.6, layer: .hotWater, size: Vec3(0.06, 0.04, 0.06)),
        wall("pl.mixer", "pl.supply", "Shower mixer point", "نقطة خلاط دش", "MX", "drop.halffull", rule: .fixed, h: 1.0, layer: .hotWater, size: Vec3(0.15, 0.06, 0.1)),
        wall("pl.bidet", "pl.supply", "Bidet / shattaf point", "نقطة شطاف", "BD", "drop.circle", rule: .fixed, h: 0.4, layer: .coldWater, size: Vec3(0.06, 0.04, 0.06)),
        wall("pl.washer", "pl.supply", "Washing machine point", "نقطة غسالة", "WM", "washer", rule: .fixed, h: 0.9, layer: .coldWater, size: Vec3(0.1, 0.05, 0.1)),
        wall("pl.dishwasher", "pl.supply", "Dishwasher point", "نقطة غسالة أطباق", "DW", "dishwasher", rule: .fixed, h: 0.3, layer: .coldWater, size: Vec3(0.1, 0.05, 0.1)),
        wall("pl.valve", "pl.supply", "Stop valve", "محبس", "SV", "circle.slash", rule: .fixed, h: 0.4, layer: .coldWater, size: Vec3(0.08, 0.06, 0.08), source: true),

        wall("pl.drainwall", "pl.drain", "Wall drain", "صرف حائط", "DR", "arrow.down.circle", rule: .fixed, h: 0.5, layer: .drain, size: Vec3(0.06, 0.04, 0.06)),
        floor("pl.floordrain", "pl.drain", "Floor drain", "صفاية أرضية", "FD", "circle.grid.cross", layer: .drain, size: Vec3(0.15, 0.15, 0.02)),
        floor("pl.manhole", "pl.drain", "Inspection chamber", "غرفة تفتيش", "MH", "square.dashed.inset.filled", layer: .drain, size: Vec3(0.6, 0.6, 0.05), source: true),

        floor("pl.wc", "pl.fixtures", "Toilet", "قاعدة (مرحاض)", "WC", "toilet", layer: .drain, size: Vec3(0.4, 0.65, 0.4)),
        wall("pl.basin", "pl.fixtures", "Washbasin", "حوض وش", "WB", "sink", rule: .fixed, h: 0.85, layer: .drain, size: Vec3(0.55, 0.45, 0.2)),
        wall("pl.sink", "pl.fixtures", "Kitchen sink", "حوض مطبخ", "KS", "sink", rule: .fixed, h: 0.9, layer: .drain, size: Vec3(0.8, 0.5, 0.2)),
        wall("pl.shower", "pl.fixtures", "Shower head", "دش", "SH", "shower", rule: .fixed, h: 2.0, layer: .hotWater, size: Vec3(0.2, 0.3, 0.1)),
        floor("pl.bathtub", "pl.fixtures", "Bathtub", "بانيو", "BT", "bathtub", layer: .drain, size: Vec3(1.7, 0.75, 0.55)),
        floor("pl.showertray", "pl.fixtures", "Shower tray", "قاعدة دش", "STR", "square.bottomhalf.filled", layer: .drain, size: Vec3(0.9, 0.9, 0.1)),

        wall("pl.heater", "pl.equipment", "Water heater", "سخان", "WH", "heater.vertical", rule: .fixed, h: 1.8, layer: .hotWater, size: Vec3(0.5, 0.5, 0.8), source: true),
        floor("pl.tank", "pl.equipment", "Water tank / pump", "خزان / موتور مياه", "TK", "cylinder", layer: .coldWater, size: Vec3(0.8, 0.8, 1.2), source: true),
        wall("pl.filter", "pl.equipment", "Water filter", "فلتر مياه", "FL", "line.3.horizontal.decrease.circle", rule: .fixed, h: 0.5, layer: .coldWater, size: Vec3(0.3, 0.15, 0.4)),
    ]

    private static let carpentry: [CatalogItem] = [
        floor("cp.wardrobe", "cp.cabinets", "Wardrobe", "دولاب ملابس", "WR", "cabinet", size: Vec3(1.8, 0.6, 2.4)),
        floor("cp.kitbase", "cp.cabinets", "Kitchen base unit", "وحدة مطبخ سفلية", "KB", "cabinet", size: Vec3(0.6, 0.6, 0.9)),
        wall("cp.kitwall", "cp.cabinets", "Kitchen wall unit", "وحدة مطبخ علوية", "KU", "cabinet", rule: .fixed, h: 1.85, layer: .none, size: Vec3(0.6, 0.35, 0.7)),
        floor("cp.vanity", "cp.cabinets", "Vanity unit", "وحدة حمام", "VU", "cabinet", size: Vec3(0.8, 0.5, 0.85)),
        floor("cp.tvunit", "cp.cabinets", "TV unit", "وحدة تلفزيون", "TVU", "tv", size: Vec3(1.8, 0.45, 0.5)),
        wall("cp.shelf", "cp.trim", "Wall shelf", "رف حائط", "SHF", "rectangle.split.3x1", rule: .fixed, h: 1.6, layer: .none, size: Vec3(1.0, 0.25, 0.03)),
        wall("cp.cladding", "cp.trim", "Wood wall cladding (per panel)", "تكسية خشب (لوح)", "CL", "rectangle.grid.1x2", rule: .fixed, h: 1.2, layer: .none, size: Vec3(1.2, 0.02, 2.4)),
        wall("cp.curtain", "cp.trim", "Curtain box", "بيت ستارة", "CB", "curtains.closed", rule: .ceiling, h: 0, layer: .none, size: Vec3(1.6, 0.15, 0.15)),
    ]

    private static let furniture: [CatalogItem] = [
        floor("fu.sofa", "fu.living", "Sofa", "كنبة", "SOF", "sofa", size: Vec3(2.0, 0.9, 0.85)),
        floor("fu.armchair", "fu.living", "Armchair", "فوتيه", "ARM", "chair.lounge", size: Vec3(0.9, 0.9, 0.9)),
        floor("fu.coffeetable", "fu.living", "Coffee table", "ترابيزة صالون", "CT", "table.furniture", size: Vec3(1.0, 0.6, 0.45)),
        floor("fu.tv", "fu.living", "Television", "تلفزيون", "TV", "tv", size: Vec3(1.2, 0.1, 0.7)),
        floor("fu.bed", "fu.bedroom", "Double bed", "سرير مزدوج", "BED", "bed.double", size: Vec3(1.6, 2.0, 0.5)),
        floor("fu.bedsingle", "fu.bedroom", "Single bed", "سرير فردي", "BS", "bed.double", size: Vec3(1.0, 2.0, 0.5)),
        floor("fu.nightstand", "fu.bedroom", "Nightstand", "كومودينو", "NS", "cabinet", size: Vec3(0.5, 0.4, 0.5)),
        floor("fu.dresser", "fu.bedroom", "Dresser", "تسريحة", "DRS", "cabinet", size: Vec3(1.2, 0.5, 0.8)),
        floor("fu.diningtable", "fu.dining", "Table", "ترابيزة سفرة", "TBL", "table.furniture", size: Vec3(1.8, 0.9, 0.75)),
        floor("fu.chair", "fu.dining", "Chair", "كرسي", "CHR", "chair", size: Vec3(0.5, 0.5, 0.9)),
        floor("fu.desk", "fu.dining", "Desk", "مكتب", "DSK", "desktopcomputer", size: Vec3(1.2, 0.6, 0.75)),
        floor("fu.storage", "fu.dining", "Storage unit", "وحدة تخزين", "STO", "cabinet", size: Vec3(1.0, 0.5, 1.8)),
        floor("fu.fridge", "fu.appliances", "Refrigerator", "ثلاجة", "REF", "refrigerator", size: Vec3(0.8, 0.7, 1.8)),
        floor("fu.oven", "fu.appliances", "Cooker / oven", "بوتاجاز / فرن", "OV", "oven", size: Vec3(0.6, 0.6, 0.9)),
        floor("fu.washer", "fu.appliances", "Washing machine", "غسالة", "WSH", "washer", size: Vec3(0.6, 0.6, 0.85)),
        floor("fu.dishwasher", "fu.appliances", "Dishwasher", "غسالة أطباق", "DWS", "dishwasher", size: Vec3(0.6, 0.6, 0.85)),
        floor("fu.fireplace", "fu.other", "Fireplace", "مدفأة", "FP", "fireplace", size: Vec3(1.2, 0.4, 1.0)),
        floor("fu.stairs", "fu.other", "Stairs", "سلم", "ST", "stairs", size: Vec3(1.0, 3.0, 2.8)),
        floor("fu.other", "fu.other", "Furniture item", "قطعة أثاث", "FUR", "shippingbox", size: Vec3(1.0, 1.0, 1.0)),
    ]
}
