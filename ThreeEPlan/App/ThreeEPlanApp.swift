import SwiftUI

@main
struct ThreeEPlanApp: App {
    @StateObject private var store = ProjectStore()
    @StateObject private var settings = SettingsStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-selftest-export") { SelfTest.runExport() }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ProjectListView()
                .environmentObject(store)
                .environmentObject(settings)
                .environment(\.layoutDirection, L10n.isArabic ? .rightToLeft : .leftToRight)
                .preferredColorScheme(DemoMode.isActive ? .light : nil)
                .onAppear { ScreenAwake.shared.apply() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { ScreenAwake.shared.apply() }
        }
    }
}

#if DEBUG
/// Debug only: launching with -selftest-export exports the sample plan and every plan saved on the phone, and writes the result to Documents/selftest.log
enum SelfTest {
    static func runExport() {
        Task.detached {
            var log: [String] = []
            func print(_ line: String) { log.append(line) }
            defer {
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? log.joined(separator: "\n").write(to: docs.appendingPathComponent("selftest.log"), atomically: true, encoding: .utf8)
            }
            let store = ProjectStore()
            let now = Date()
            let sample = SampleData.plan()
            var projects = [Project(id: UUID(), name: "Self-test sample", createdAt: now, updatedAt: now, plan: sample,
                                    design: SampleData.design(for: sample))]
            projects += store.projects
            for p in projects {
                do {
                    let zip = try ExportPackager.makePackage(project: p, projectDir: store.directory(for: p.id))
                    let size = (try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int) ?? 0
                    let files = (try? FileManager.default.contentsOfDirectory(atPath: zip.deletingPathExtension().path)) ?? []
                    print("SELFTEST OK \(p.name): \(size / 1024) KB, \(files.sorted().joined(separator: ","))")
                } catch {
                    print("SELFTEST FAIL \(p.name): \(error)")
                }
            }
            print("SELFTEST DONE")
        }
    }
}
#endif
