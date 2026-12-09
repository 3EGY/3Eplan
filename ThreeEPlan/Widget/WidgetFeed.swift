import Foundation

/// The folder the app and its widget share. The app is built for `group.com.essam.3E.plan`; a sideloading tool may sign
/// it with another name, which is then read from the provisioning profile it put in the app.
enum AppGroup {
    static let preferred = "group.com.essam.3E.plan"

    static let identifier: String? = {
        let fm = FileManager.default
        if fm.containerURL(forSecurityApplicationGroupIdentifier: preferred) != nil { return preferred }
        return provisionedGroups().first { fm.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    }()

    static var container: URL? {
        identifier.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    static var widgetFolder: URL? { container?.appendingPathComponent("Widget", isDirectory: true) }

    /// App groups in the provisioning profile embedded by whoever signed this copy
    private static func provisionedGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return [] }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups
    }
}

/// The recent projects the home-screen widget shows, written by the app into the shared folder
struct WidgetFeed: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var rooms: Int
        var area: Double
        var elements: Int
        var updatedAt: Date
        /// Picture file in the shared folder
        var image: String?
    }

    var projects: [Entry] = []

    static let limit = 6
    static let fileName = "widget.json"
    static let scheme = "threeeplan"
    static let newProjectURL = URL(string: "threeeplan://new")!

    static func projectURL(_ id: UUID) -> URL { URL(string: "threeeplan://project/\(id.uuidString)")! }

    static func load() -> WidgetFeed? {
        guard let folder = AppGroup.widgetFolder,
              let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        // Dates as plain numbers, so a feed read back compares equal to the one written
        return try? JSONDecoder().decode(WidgetFeed.self, from: data)
    }

    func imageURL(_ entry: Entry) -> URL? {
        guard let name = entry.image, let folder = AppGroup.widgetFolder else { return nil }
        return folder.appendingPathComponent(name)
    }
}
