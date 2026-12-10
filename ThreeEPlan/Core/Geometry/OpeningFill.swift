import Foundation

/// What closes the space above or below a window or door, inside its wall
enum OpeningFill: String, Codable, CaseIterable, Identifiable, Hashable {
    /// Masonry, the same as the wall
    case wall
    /// Fixed glass
    case glass
    /// Nothing
    case open

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wall: return tr("Masonry", "مباني")
        case .glass: return tr("Glass", "زجاج")
        case .open: return tr("Nothing", "بدون")
        }
    }
}
