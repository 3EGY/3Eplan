import Foundation

/// How warm the phone is, as iOS reports it (four steps, not degrees)
enum HeatLevel: Int, Comparable, CaseIterable, Identifiable {
    case normal = 0, warm, hot, critical

    var id: Int { rawValue }
    static func < (a: HeatLevel, b: HeatLevel) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .normal: return tr("Normal", "طبيعية")
        case .warm: return tr("Warm", "دافئة")
        case .hot: return tr("Hot", "ساخنة")
        case .critical: return tr("Too hot", "حرجة")
        }
    }
}

/// When cooling and power saving ease the scan off
enum CoolScanMode: String, CaseIterable, Identifiable {
    case off
    /// When the phone gets warm, or iOS Low Power Mode is on
    case auto
    case always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return tr("Off", "إيقاف")
        case .auto: return tr("Automatic (when warm or in Low Power Mode)", "تلقائي (عند السخونة أو وضع الطاقة المنخفضة)")
        case .always: return tr("Always", "دائمًا")
        }
    }
}

/// Settings › Cooling and power saving
struct CoolScanSettings: Equatable {
    var mode: CoolScanMode = .auto
    /// A light 2D sketch and a 30 fps camera instead of the live 3D model while scanning
    var lightPreview = true
    var dimScreen = true
    /// Screen brightness while easing off (0…1)
    var dimLevel = 0.4
    /// When hot: finish the room, save, and rest the camera until the phone cools
    var autoPause = true
    var torchOff = true
    /// Fewer automatic photos, none when hot
    var fewerPhotos = true
    var chargingWarning = true

    enum Key {
        static let mode = "coolScan.mode"
        static let lightPreview = "coolScan.lightPreview"
        static let dimScreen = "coolScan.dimScreen"
        static let dimLevel = "coolScan.dimLevel"
        static let autoPause = "coolScan.autoPause"
        static let torchOff = "coolScan.torchOff"
        static let fewerPhotos = "coolScan.fewerPhotos"
        static let chargingWarning = "coolScan.chargingWarning"
    }

    static func load(_ defaults: UserDefaults = .standard) -> CoolScanSettings {
        var s = CoolScanSettings()
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key) }
        s.mode = CoolScanMode(rawValue: defaults.string(forKey: Key.mode) ?? "") ?? .auto
        s.lightPreview = flag(Key.lightPreview, s.lightPreview)
        s.dimScreen = flag(Key.dimScreen, s.dimScreen)
        if defaults.object(forKey: Key.dimLevel) != nil { s.dimLevel = min(1, max(0.05, defaults.double(forKey: Key.dimLevel))) }
        s.autoPause = flag(Key.autoPause, s.autoPause)
        s.torchOff = flag(Key.torchOff, s.torchOff)
        s.fewerPhotos = flag(Key.fewerPhotos, s.fewerPhotos)
        s.chargingWarning = flag(Key.chargingWarning, s.chargingWarning)
        return s
    }
}

/// What to do now, from how warm the phone is and the settings
struct CoolScanDecision: Equatable {
    /// Easing off now
    var active = false
    /// Screen brightness to keep under; nil = leave it
    var dimTo: Double?
    var torchBlocked = false
    /// Seconds between checks for an automatic photo, and the most per room
    var photoInterval = 0.4
    var photosPerRoom = 30
    var photosPaused = false
    /// Hot: ask to finish this room and let the phone cool (done by itself after a while)
    var finishRoomSoon = false
    /// Too hot: finish the room and rest now, before iOS turns the camera off
    var stopNow = false
    /// Cool enough to scan again after a rest
    var canResume = true
    var warnCharging = false
}

enum CoolScan {
    /// Seconds a hot phone keeps scanning before the room is finished for it
    static let hotGrace: TimeInterval = 60

    static func isActive(_ level: HeatLevel, lowPower: Bool, settings: CoolScanSettings) -> Bool {
        switch settings.mode {
        case .off: return false
        case .always: return true
        case .auto: return level >= .warm || lowPower
        }
    }

    static func decide(_ level: HeatLevel, lowPower: Bool, charging: Bool, settings: CoolScanSettings) -> CoolScanDecision {
        var d = CoolScanDecision()
        d.canResume = level <= .warm
        guard settings.mode != .off else { return d }
        d.warnCharging = settings.chargingWarning && charging
        guard isActive(level, lowPower: lowPower, settings: settings) else { return d }
        d.active = true
        if settings.dimScreen { d.dimTo = settings.dimLevel }
        if settings.fewerPhotos {
            d.photoInterval = 0.8
            d.photosPerRoom = 15
            d.photosPaused = level >= .hot
        }
        d.torchBlocked = settings.torchOff && level >= .hot
        d.finishRoomSoon = settings.autoPause && level == .hot
        d.stopNow = settings.autoPause && level == .critical
        return d
    }

    /// The light preview is chosen as each room starts (the view can't change in the middle of a room)
    static func useLightPreview(_ level: HeatLevel, lowPower: Bool, settings: CoolScanSettings) -> Bool {
        settings.lightPreview && isActive(level, lowPower: lowPower, settings: settings)
    }
}
