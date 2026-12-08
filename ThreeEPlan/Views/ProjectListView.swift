import RoomPlan
import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var path: [UUID] = []
    @State private var search = ""

    private var filteredProjects: [Project] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? store.projects : store.projects.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }
    @State private var showScanner = false
    @State private var showNewProject = false
    @State private var pendingScan = false
    @State private var scanName = ""
    @State private var pendingDelete: Project?
    @State private var showOnboarding = false
    @State private var showSettings = false
    @AppStorage("didShowOnboarding") private var didShowOnboarding = false

    private let scanSupported = RoomCaptureSession.isSupported

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: "3Eplan").font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .environment(\.layoutDirection, .leftToRight)
                        Text(EL("Workspace.home.subtitle")).font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Label("\(store.projects.count)", systemImage: "folder")
                            Text(EL("Workspace.projects")).foregroundStyle(.secondary)
                        }.font(.caption)
                    }.padding(.vertical, 8)
                }
                Section(EL("Workspace.projects")) {
                    if store.projects.isEmpty {
                        ContentUnavailableView(EL("Workspace.empty"), systemImage: "folder.badge.plus", description: Text(EL("Workspace.empty.help")))
                    } else if filteredProjects.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ForEach(filteredProjects) { project in
                            NavigationLink(value: project.id) { ProjectRow(project: project) }
                                .swipeActions { Button("Delete") { pendingDelete = project }.tint(.red) }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Text(verbatim: "3Eplan"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(EL("Workspace.search")))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Load sample floor plan", systemImage: "square.stack.3d.up") { loadSample() }
                        Button(tr("Heights & rules", "الارتفاعات والقواعد"), systemImage: "slider.horizontal.3") { showSettings = true }
                        Button("How to use", systemImage: "questionmark.circle") { showOnboarding = true }
                        Link(destination: URL(string: "https://github.com/3EGY/3Eplan/issues")!) {
                            Label("Send feedback", systemImage: "exclamationmark.bubble")
                        }
                        Link(destination: URL(string: "https://github.com/3EGY/3Eplan")!) {
                            Label("Source code (open source)", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { scanBar }
            .navigationDestination(for: UUID.self) { id in
                if let project = store.project(id) {
                    ProjectDetailView(project: project)
                } else {
                    Text("This floor plan no longer exists")
                }
            }
        }
        .sheet(isPresented: $showSettings) { TradeSettingsView() }
            .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                didShowOnboarding = true
                showOnboarding = false
            }
        }
        .onAppear {
            if let screen = DemoMode.screen {
                if ["model", "plan", "note", "export", "door"].contains(screen), let first = store.projects.first {
                    path = [first.id]
                }
            } else if !didShowOnboarding {
                showOnboarding = true
            }
        }
        .sheet(isPresented: $showNewProject, onDismiss: {
            if pendingScan { pendingScan = false; showScanner = true }
        }) {
            NavigationStack {
                Form {
                    Section(EL("Workspace.project.name")) {
                        TextField(EL("Workspace.project.name"), text: $scanName)
                    }
                    Text(EL("Workspace.project.name.help")).font(.footnote).foregroundStyle(.secondary)
                }
                .navigationTitle(EL("Workspace.new.project"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(EL("Electrical cancel")) { showNewProject = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(EL("Workspace.start.scan")) {
                            scanName = scanName.trimmingCharacters(in: .whitespacesAndNewlines)
                            pendingScan = true
                            showNewProject = false
                        }.disabled(scanName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }.presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: $showScanner) {
            ScanScreen(projectName: scanName) { output in
                let project = store.createProject(from: output)
                showScanner = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { path.append(project.id) }
            }
        }
        .alert("Delete this floor plan?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { project in
            Button("Delete", role: .destructive) { store.delete(project) }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("The model, notes and photos of “\(project.name)” will be deleted. This can’t be undone.")
        }
    }

    private var scanBar: some View {
        VStack(spacing: 8) {
            Button {
                scanName = defaultProjectName
                pendingScan = false
                showNewProject = true
            } label: {
                Label(EL("Workspace.new.project"), systemImage: "viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!scanSupported)

            Button { loadSample() } label: {
                Label(EL("Workspace.sample"), systemImage: "square.stack.3d.up")
                    .frame(maxWidth: .infinity).padding(.vertical, 3)
            }.buttonStyle(.bordered)
            Text(scanSupported ? String(localized: "Scan room by room — they’re merged into one floor plan automatically") : String(localized: "This device has no LiDAR, so it can’t scan. Load the sample floor plan from the top-right menu to try it out"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .background(.bar)
    }

    private var defaultProjectName: String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd"
        return EL("Workspace.projects") + " " + df.string(from: Date())
    }

    private func loadSample() {
        let now = Date()
        let name = String(localized: "Sample floor plan")
        var plan = SampleData.plan()
        plan.meta.projectName = name
        let project = Project(id: UUID(), name: name, createdAt: now, updatedAt: now, plan: plan,
                              design: SampleData.design(for: plan))
        store.save(project)
        search = ""
        path.append(project.id)
    }
}

private struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 52, height: 52)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name).font(.headline)
                Text("Rooms: \(project.plan.rooms.count) · \(Fmt.area(project.plan.totalArea)) m² · Height \(String(format: "%.2f", project.plan.maxHeight)) m")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !project.design.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(Trade.allCases) { trade in
                            let n = trade == .finishes ? project.design.finishes.count : project.design.items(for: trade).count
                            if n > 0 {
                                Label("\(n)", systemImage: trade.icon).foregroundStyle(trade.color)
                            }
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                }
                Text("\(project.updatedAt.formatted(date: .abbreviated, time: .omitted)) · Notes: \(project.plan.annotations.count) · Photos: \(project.photoCount)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}
