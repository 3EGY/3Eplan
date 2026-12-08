import Foundation

/// Localized text shared by several screens. Text written directly as Text("…") is translated by SwiftUI;
/// text assembled in code (3D labels, floor plan, exported files) must use String(localized:), kept here or marked where it is used.
enum L10n {
    static func opening(_ kind: FloorPlanData.OpeningKind) -> String {
        switch kind {
        case .door: return String(localized: "Door")
        case .window: return String(localized: "Window")
        case .opening: return String(localized: "Opening")
        }
    }

    static func style(_ style: FloorPlanData.OpeningStyle) -> String {
        switch style {
        case .swingDoor: return String(localized: "Swing door")
        case .slidingDoor: return String(localized: "Sliding door")
        case .foldingDoor: return String(localized: "Folding door")
        case .casementWindow: return String(localized: "Casement window")
        case .slidingWindow: return String(localized: "Sliding window")
        case .fixedWindow: return String(localized: "Fixed window")
        case .awningWindow: return String(localized: "Awning window")
        }
    }

    /// Display name of a door or window: the style name if set (Sliding door), otherwise the kind (Door)
    static func title(_ o: FloorPlanData.Opening) -> String {
        o.style.map(style) ?? opening(o.kind)
    }

    /// Display name of a column, e.g. “Column 400×400”
    static func column(_ c: FloorPlanData.Column) -> String {
        String(localized: "Column \(Fmt.mm(c.width))×\(Fmt.mm(c.depth))")
    }

    /// Whether the current UI language is Arabic.
    static var isArabic: Bool {
        (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("ar")
    }

    static var millimeter: String { String(localized: "mm") }
}

/// Workspace strings kept in Localizable.xcstrings under stable keys (e.g. "Workspace.overview").
func EL(_ key: String) -> String { NSLocalizedString(key, comment: "") }

/// Room names: suggestions and common presets when naming a room after scanning
enum RoomName {
    static var living: String { String(localized: "Living room") }
    static var dining: String { String(localized: "Dining room") }
    static var masterBedroom: String { String(localized: "Master bedroom") }
    static var secondBedroom: String { String(localized: "Bedroom") }
    static var kidsRoom: String { String(localized: "Kids’ room") }
    static var study: String { String(localized: "Study") }
    static var kitchen: String { String(localized: "Kitchen") }
    static var bathroom: String { String(localized: "Bathroom") }
    static var masterBath: String { String(localized: "Master bath") }
    static var balcony: String { String(localized: "Balcony") }
    static var entrance: String { String(localized: "Entrance") }
    static var hallway: String { String(localized: "Hallway") }
    static var storage: String { String(localized: "Storage") }

    static func generic(_ n: Int) -> String { String(localized: "Room \(n)") }

    static var presets: [String] {
        [living, dining, masterBedroom, secondBedroom, kidsRoom, study, kitchen, bathroom, masterBath,
         balcony, entrance, hallway, storage]
    }
}

/// Fixture names used by the sample plan and by RoomPlan recognition
enum FixtureName {
    static var toilet: String { String(localized: "Toilet") }
    static var sink: String { String(localized: "Sink") }
}
