import Foundation

/// An element of the survey the user has picked, whatever its kind
enum SurveyPick: Hashable {
    case item(UUID), route(UUID), stair(String), room(String), object(String), opening(String)

    /// From a node's name in the 3D scene, e.g. "stair:ST1"
    init?(node kind: String, id: String) {
        switch kind {
        case "floor": self = .room(id)
        case "stair": self = .stair(id)
        case "object": self = .object(id)
        case "opening": self = .opening(id)
        case "item":
            guard let uuid = UUID(uuidString: id) else { return nil }
            self = .item(uuid)
        case "route":
            guard let uuid = UUID(uuidString: id) else { return nil }
            self = .route(uuid)
        default:
            return nil
        }
    }

    var itemId: UUID? {
        if case .item(let id) = self { return id }
        return nil
    }

    var routeId: UUID? {
        if case .route(let id) = self { return id }
        return nil
    }

    var stairId: String? {
        if case .stair(let id) = self { return id }
        return nil
    }

    var objectId: String? {
        if case .object(let id) = self { return id }
        return nil
    }

    var roomId: String? {
        if case .room(let id) = self { return id }
        return nil
    }
}

/// What the floor plan shows besides the rooms, and which layers are left out
struct PlanShow: Equatable {
    /// Layers left out, by their id (A-WALL, A-WINDOW…)
    var hidden: Set<String> = []
    /// Trade elements and runs drawn over the plan (nil = none)
    var design: TradeDesign?
    /// Scanned objects and photo positions are drawn, and every element can be tapped
    var elements = false
    var picked: SurveyPick?

    func shows(_ layer: String) -> Bool { !hidden.contains(layer) }
}

/// What the next tap on the floor plan does
enum SurveyPlacing: Equatable {
    case newStair
    case moveItem(UUID), copyItem(UUID), moveStair(String), moveObject(String)

    var hint: String {
        switch self {
        case .newStair: return tr("Tap where the stair goes", "اضغط مكان الدرج على المخطط")
        case .moveItem: return tr("Tap the element’s new place", "اضغط المكان الجديد للعنصر")
        case .copyItem: return tr("Tap where each copy goes", "اضغط مكان كل نسخة")
        case .moveStair: return tr("Tap the stair’s new place", "اضغط المكان الجديد للدرج")
        case .moveObject: return tr("Tap the object’s new place", "اضغط المكان الجديد للجسم")
        }
    }
}

/// Layers hidden in the survey, kept per project on this device
enum SurveyLayerChoice {
    static let usual: Set<String> = [PlanLayers.ceiling, PlanLayers.photo]

    /// Layers of every trade: elements, runs and finishes
    static var trades: Set<String> { Set(PlanLayers.all.filter { $0.trade != nil }.map(\.id)) }

    private static func key(_ project: UUID) -> String { "survey.hidden." + project.uuidString }

    static func load(_ project: UUID) -> Set<String> {
        guard let saved = UserDefaults.standard.stringArray(forKey: key(project)) else { return usual }
        return Set(saved)
    }

    static func save(_ hidden: Set<String>, _ project: UUID) {
        UserDefaults.standard.set(hidden.sorted(), forKey: key(project))
    }
}
