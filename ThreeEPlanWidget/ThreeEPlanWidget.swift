import SwiftUI
import UIKit
import WidgetKit

@main
struct ThreeEPlanWidgets: WidgetBundle {
    var body: some Widget {
        RecentProjectsWidget()
        NewProjectWidget()
    }
}

// MARK: - Language

/// The widget follows the phone's first language (it has no translations of its own)
private var isArabic: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("ar") }

private func wtr(_ english: String, _ arabic: String) -> String { isArabic ? arabic : english }

// MARK: - Timeline

struct FeedEntry: TimelineEntry {
    let date: Date
    let feed: WidgetFeed
}

struct FeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> FeedEntry { FeedEntry(date: Date(), feed: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        let entry = current()
        completion(entry.feed.projects.isEmpty && context.isPreview ? placeholder(in: context) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        // The app asks for a new timeline whenever its projects change
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> FeedEntry { FeedEntry(date: Date(), feed: WidgetFeed.load() ?? WidgetFeed()) }

    static let sample = WidgetFeed(projects: [
        WidgetFeed.Entry(id: UUID(), name: wtr("Villa", "فيلا"), rooms: 6, area: 142, elements: 38, updatedAt: Date(), image: nil),
        WidgetFeed.Entry(id: UUID(), name: wtr("Apartment", "شقة"), rooms: 4, area: 96, elements: 21, updatedAt: Date(), image: nil),
        WidgetFeed.Entry(id: UUID(), name: wtr("Office", "مكتب"), rooms: 3, area: 64, elements: 12, updatedAt: Date(), image: nil),
        WidgetFeed.Entry(id: UUID(), name: wtr("Shop", "محل"), rooms: 1, area: 30, elements: 7, updatedAt: Date(), image: nil),
    ])
}

// MARK: - Recent projects

struct RecentProjectsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RecentProjects", provider: FeedProvider()) { entry in
            RecentProjectsView(entry: entry)
        }
        .configurationDisplayName(wtr("Recent projects", "المشاريع الأخيرة"))
        .description(wtr("Your latest projects with a 3D picture of each, and a button for a new project.",
                         "آخر مشاريعك بصورة ثلاثية الأبعاد لكل مشروع، وزر لمشروع جديد."))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RecentProjectsView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FeedEntry

    private var projects: [WidgetFeed.Entry] { entry.feed.projects }

    var body: some View {
        content
            .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
            .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    @ViewBuilder private var content: some View {
        if projects.isEmpty {
            empty
        } else {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
    }

    // MARK: Sizes

    private var small: some View {
        let p = projects[0]
        return VStack(alignment: .leading, spacing: 4) {
            picture(p).frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(p.name).font(.caption.weight(.bold)).lineLimit(1)
            Text(stats(p)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .widgetURL(WidgetFeed.projectURL(p.id))
    }

    private var medium: some View {
        HStack(spacing: 10) {
            Link(destination: WidgetFeed.projectURL(projects[0].id)) {
                VStack(alignment: .leading, spacing: 3) {
                    picture(projects[0]).frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(projects[0].name).font(.caption.weight(.bold)).lineLimit(1)
                    Text(stats(projects[0])).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                header
                ForEach(projects.dropFirst().prefix(2)) { p in row(p) }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(projects.prefix(4)) { p in
                    Link(destination: WidgetFeed.projectURL(p.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            picture(p).frame(height: 92)
                            Text(p.name).font(.caption.weight(.bold)).lineLimit(1)
                            Text(stats(p)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            ForEach(projects.dropFirst(4).prefix(2)) { p in row(p) }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "cube.transparent").font(.system(size: 30)).foregroundStyle(.blue)
            Text(wtr("No projects yet", "لا توجد مشاريع بعد")).font(.caption.weight(.semibold))
            if family != .systemSmall { newButton }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(WidgetFeed.newProjectURL)
    }

    // MARK: Pieces

    private var header: some View {
        HStack {
            Text(verbatim: "3Eplan").font(.headline.weight(.bold)).environment(\.layoutDirection, .leftToRight)
            Spacer(minLength: 4)
            newButton
        }
    }

    private var newButton: some View {
        Link(destination: WidgetFeed.newProjectURL) {
            Label(wtr("New", "جديد"), systemImage: "plus")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(.white)
                .background(Color.blue, in: Capsule())
        }
    }

    private func row(_ p: WidgetFeed.Entry) -> some View {
        Link(destination: WidgetFeed.projectURL(p.id)) {
            HStack(spacing: 8) {
                picture(p).frame(width: 44, height: 33)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(stats(p)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func picture(_ p: WidgetFeed.Entry) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.88, green: 0.92, blue: 0.98), Color(red: 0.95, green: 0.97, blue: 1)],
                           startPoint: .top, endPoint: .bottom)
            if let url = entry.feed.imageURL(p), let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "cube.transparent").font(.title2).foregroundStyle(.blue.opacity(0.6))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func stats(_ p: WidgetFeed.Entry) -> String {
        let area = String(format: "%.0f", p.area)
        return wtr("\(p.rooms) rooms · \(area) m²", "\(p.rooms) غرف · \(area) م²")
    }
}

// MARK: - New project

struct NewProjectWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NewProject", provider: FeedProvider()) { _ in
            NewProjectView()
        }
        .configurationDisplayName(wtr("New project", "مشروع جديد"))
        .description(wtr("Start a new scan in one tap.", "ابدأ مسحًا جديدًا بضغطة واحدة."))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct NewProjectView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(WidgetFeed.newProjectURL)
            .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus.viewfinder").font(.system(size: 22, weight: .semibold))
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: "plus.viewfinder").font(.title3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "3Eplan").font(.headline)
                    Text(wtr("New project", "مشروع جديد")).font(.caption)
                }
            }
            .containerBackground(for: .widget) { Color.clear }
        default:
            VStack(spacing: 8) {
                Image(systemName: "plus.viewfinder").font(.system(size: 42, weight: .medium))
                Text(wtr("New project", "مشروع جديد")).font(.headline)
                Text(verbatim: "3Eplan").font(.caption).opacity(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(for: .widget) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.42, blue: 0.95), Color(red: 0.36, green: 0.22, blue: 0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}
