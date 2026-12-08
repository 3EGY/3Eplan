import Foundation

/// Demo mode for screenshots (Debug builds only):
/// launch argument `-demo home|model|plan|note|export`; uses a separate DemoProjects folder and never touches real scans.
enum DemoMode {
    static var screen: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
        #else
        return nil
        #endif
    }

    static var isActive: Bool { screen != nil }

    /// Demo data: one complete sample plan plus two with only some of the rooms
    static func projects() -> [Project] {
        let full = SampleData.plan()
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        func subset(_ roomIds: Set<String>, name: String) -> FloorPlanData {
            var p = full
            p.meta.projectName = name
            p.rooms = p.rooms.filter { roomIds.contains($0.id) }
            p.walls = p.walls.filter { !Set($0.roomIds).isDisjoint(with: roomIds) }
            let wallIds = Set(p.walls.map(\.id))
            p.openings = p.openings.filter { wallIds.contains($0.wallId) }
            p.columns = p.columns.filter { c in p.rooms.contains { Geo.distanceToEdges(c.center, polygon: $0.floorPolygon) < 0.6 || Geo.pointInPolygon(c.center, $0.floorPolygon) } }
            p.annotations = []
            return p
        }
        let homeName = String(localized: "My home")
        let studioName = String(localized: "Studio")
        let bathName = String(localized: "Parents’ bathroom")
        var home = full
        home.meta.projectName = homeName
        return [
            Project(id: UUID(), name: homeName, createdAt: base, updatedAt: base.addingTimeInterval(3 * 86_400), plan: home,
                    design: SampleData.design(for: home)),
            Project(id: UUID(), name: studioName, createdAt: base, updatedAt: base.addingTimeInterval(2 * 86_400),
                    plan: subset(["R1"], name: studioName)),
            Project(id: UUID(), name: bathName, createdAt: base, updatedAt: base.addingTimeInterval(86_400),
                    plan: subset(["R3"], name: bathName)),
        ]
    }
}
