import Foundation
import WidgetKit

/// Copies the recent projects and their pictures into the shared folder and asks the widgets to redraw
@MainActor
enum WidgetFeedWriter {
    static func update(_ projects: [Project]) {
        guard let folder = AppGroup.widgetFolder else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let recent: [Project] = Array(projects.sorted { $0.updatedAt > $1.updatedAt }.prefix(WidgetFeed.limit))
        var entries: [WidgetFeed.Entry] = []
        var copied = false
        for p in recent {
            var image: String?
            let source = ProjectThumbnails.file(p.id)
            if fm.fileExists(atPath: source.path) {
                let name = p.id.uuidString + ".jpg"
                let target = folder.appendingPathComponent(name)
                if modified(source) > modified(target) {
                    try? fm.removeItem(at: target)
                    try? fm.copyItem(at: source, to: target)
                    copied = true
                }
                image = name
            }
            entries.append(WidgetFeed.Entry(id: p.id, name: p.name, rooms: p.plan.rooms.count, area: p.plan.totalArea,
                                            elements: p.design.items.count, updatedAt: p.updatedAt, image: image))
        }
        let feed = WidgetFeed(projects: entries)
        guard copied || WidgetFeed.load() != feed else { return }
        guard let data = try? JSONEncoder().encode(feed) else { return }
        try? data.write(to: folder.appendingPathComponent(WidgetFeed.fileName), options: .atomic)
        // Pictures of projects no longer in the list
        let kept = Set(entries.compactMap(\.image))
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".jpg") && !kept.contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }
}
