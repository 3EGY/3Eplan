import PhotosUI
import RoomPlan
import SwiftUI
import UniformTypeIdentifiers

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
    /// Scans saved on the phone that were not finished
    @State private var drafts: [ScanDraftInfo] = []
    @State private var resumeDraft: ScanDraft?
    @State private var buildingDraft = false
    @State private var draftMessage: String?
    @State private var pendingDraftDelete: ScanDraftInfo?
    /// Opening and sharing project files (.3EQTO)
    @State private var importingFile = false
    @State private var pendingImport: PendingImport?
    @State private var fileMessage: String?
    @State private var busyText: String?
    @State private var sharedFiles: SharedFiles?
    /// Drawings opened from DXF, PDF or pictures
    @State private var importKind: ImportKind = .project
    @State private var drawingItems: [DrawingItem] = []
    @State private var drawingRequest: DrawingImportRequest?
    @State private var openDrawing: DrawingItem?
    @State private var pendingDrawingDelete: DrawingItem?
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    /// The library of lighting files (IES, LDT)
    @State private var showLights = false
    @State private var lightsMessage: String?
    @AppStorage("didShowOnboarding") private var didShowOnboarding = false
    /// 3D pictures of the projects (also copied for the home-screen widget)
    @ObservedObject private var thumbnails = ProjectThumbnails.shared

    private enum ImportKind { case project, drawing }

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
                        appFolderButton
                    }.padding(.vertical, 8)
                }
                draftsSection
                latestSection
                Section(EL("Workspace.projects")) {
                    if store.projects.isEmpty {
                        ContentUnavailableView(EL("Workspace.empty"), systemImage: "folder.badge.plus", description: Text(EL("Workspace.empty.help")))
                    } else if filteredProjects.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ForEach(filteredProjects) { project in
                            NavigationLink(value: project.id) { ProjectRow(project: project) }
                                .swipeActions { Button("Delete") { pendingDelete = project }.tint(.red) }
                                .swipeActions(edge: .leading) {
                                    Button(tr("Share", "مشاركة")) { shareProjectFile(project) }.tint(.purple)
                                }
                                .contextMenu {
                                    projectMenu(project)
                                } preview: {
                                    ModelPreview(project: project)
                                }
                        }
                    }
                }
                drawingsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Text(verbatim: "3Eplan"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(EL("Workspace.search")))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(tr("Open a project file (.3EQTO)", "فتح ملف مشروع (.3EQTO)"), systemImage: "shippingbox") {
                            importKind = .project
                            importingFile = true
                        }
                        openDrawingButtons
                        Button(tr("Lighting library (IES)", "مكتبة الإضاءة (IES)"), systemImage: "lightbulb") { showLights = true }
                        Button(tr("Show the app folder in Files", "اعرض مجلد التطبيق في الملفات"), systemImage: "folder") {
                            AppFolders.openInFiles(AppFolders.documents)
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .accessibilityLabel(tr("Open a file", "فتح ملف"))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Load sample floor plan", systemImage: "square.stack.3d.up") { loadSample() }
                        Button(tr("Settings", "الإعدادات"), systemImage: "slider.horizontal.3") { showSettings = true }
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
                if screen.hasPrefix("light") || ["model", "plan", "note", "export", "door", "linkcard"].contains(screen), let first = store.projects.first {
                    path = [first.id]
                }
            } else if !didShowOnboarding {
                showOnboarding = true
            }
            refreshDrafts()
            refreshDrawings()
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
        .background(draftsLayer)
        .background(filesLayer)
        .background(drawingImportLayer)
        .background(drawingViewerLayer)
        .background(lightsLayer)
        .overlay { if buildingDraft { buildingOverlay } }
        .overlay { if let busyText { busyOverlay(busyText) } }
        .onOpenURL { url in openFile(url) }
        .task(id: widgetKey) { updateWidget() }
        .fullScreenCover(isPresented: $showScanner, onDismiss: refreshDrafts) {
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

    // MARK: - Unfinished scans

    @ViewBuilder
    private var draftsSection: some View {
        if !drafts.isEmpty {
            Section {
                ForEach(drafts) { info in
                    DraftRow(info: info, onContinue: { resume(info) }, onOpen: { openDraft(info) })
                        .swipeActions { Button(tr("Delete", "حذف")) { pendingDraftDelete = info }.tint(.red) }
                }
            } header: {
                Text(tr("Unfinished scans", "مسح لم يكتمل"))
            } footer: {
                Text(tr("Every room you finish is saved on this phone. Continue the scan where you stopped, or open the saved rooms as a project.",
                        "كل غرفة تنتهي منها تُحفظ على الجهاز. كمّل المسح من حيث توقفت، أو افتح الغرف المحفوظة كمشروع."))
            }
        }
    }

    /// Covers and alerts of the unfinished scans, kept out of `body` so the compiler checks them separately
    private var draftsLayer: some View {
        Color.clear
            .fullScreenCover(item: $resumeDraft, onDismiss: refreshDrafts) { draft in
                ScanScreen(projectName: draft.info.projectName, resuming: draft) { output in
                    let project = store.createProject(from: output)
                    resumeDraft = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { path.append(project.id) }
                }
            }
            .alert(tr("Unfinished scan", "مسح لم يكتمل"),
                   isPresented: Binding(get: { draftMessage != nil }, set: { if !$0 { draftMessage = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(draftMessage ?? "")
            }
            .alert(tr("Delete this unfinished scan?", "حذف هذا المسح غير المكتمل؟"),
                   isPresented: Binding(get: { pendingDraftDelete != nil }, set: { if !$0 { pendingDraftDelete = nil } }),
                   presenting: pendingDraftDelete) { info in
                Button(tr("Delete", "حذف"), role: .destructive) {
                    ScanDraftStorage.delete(info.id)
                    refreshDrafts()
                }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: { info in
                Text(tr("The \(info.roomNames.count) saved rooms and their photos will be deleted. This can’t be undone.",
                        "ستُحذف الغرف المحفوظة (\(info.roomNames.count)) وصورها، ولا يمكن التراجع."))
            }
    }

    // MARK: - Project files (.3EQTO) and the app folder

    private var appFolderButton: some View {
        Button {
            AppFolders.openInFiles(AppFolders.documents)
        } label: {
            Label(tr("Projects and files are saved in Files › On My iPhone › 3Eplan",
                     "المشاريع والملفات محفوظة في تطبيق الملفات › على الـ iPhone › 3Eplan"),
                  systemImage: "folder.fill")
                .font(.caption)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func projectMenu(_ project: Project) -> some View {
        Button(tr("Share project file (.3EQTO)", "مشاركة ملف المشروع (.3EQTO)"), systemImage: "shippingbox") {
            shareProjectFile(project)
        }
        Button(tr("Show in Files", "اعرضه في الملفات"), systemImage: "folder") {
            AppFolders.openInFiles(store.directory(for: project.id))
        }
        Button(tr("Delete", "حذف"), systemImage: "trash", role: .destructive) { pendingDelete = project }
    }

    /// File picker, share sheet and alerts of project files, kept out of `body` so the compiler checks them separately
    private var filesLayer: some View {
        Color.clear
            .fileImporter(isPresented: $importingFile, allowedContentTypes: importTypes, allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { openFile(url) }
            }
            .sheet(item: $sharedFiles) { files in ShareSheet(items: files.urls) }
            .alert(tr("This project is already on the phone", "هذا المشروع موجود بالفعل على الجهاز"),
                   isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                   presenting: pendingImport) { item in
                Button(tr("Keep both", "احتفظ بالاثنين")) { finishImport(item.opened, asCopy: true) }
                Button(tr("Replace", "استبدله"), role: .destructive) { finishImport(item.opened, asCopy: false) }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: { item in
                Text(tr("“\(item.existingName)” is already here. Replace it with the one in the file, or keep both?",
                        "المشروع «\(item.existingName)» موجود بالفعل. تستبدله بالموجود في الملف، أم تحتفظ بالاثنين؟"))
            }
            .alert(tr("Project file", "ملف المشروع"),
                   isPresented: Binding(get: { fileMessage != nil }, set: { if !$0 { fileMessage = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(fileMessage ?? "")
            }
    }

    private func busyOverlay(_ text: String) -> some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            ProgressView(text)
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var importTypes: [UTType] {
        importKind == .project ? [.threeEQTO, .zip] : [.dxfDrawing, .pdf, .image]
    }

    /// A file opened from Files, AirDrop or another app, or picked with the import button
    private func openFile(_ url: URL) {
        if url.scheme == WidgetFeed.scheme {
            openAppLink(url)
            return
        }
        let ext = url.pathExtension.lowercased()
        if Photometry.fileExtensions.contains(ext) {
            lightsMessage = IESLibrary.shared.add([url]).text
            return
        }
        if DrawingFileKind.accepts(url) {
            drawingRequest = .file(url)
            return
        }
        guard ext == ProjectPackage.fileExtension.lowercased() || ext == "zip" else {
            fileMessage = tr("3Eplan can’t open this kind of file.", "لا يستطيع 3Eplan فتح هذا النوع من الملفات.")
            return
        }
        busyText = tr("Opening the project file…", "جاري فتح ملف المشروع…")
        Task.detached(priority: .userInitiated) {
            let result = Result { try ProjectPackage.open(ExternalFile.read(url)) }
            await MainActor.run {
                busyText = nil
                switch result {
                case .failure(let error):
                    fileMessage = tr("Couldn’t open the file: ", "تعذّر فتح الملف: ") + error.localizedDescription
                case .success(let opened):
                    if let existing = store.project(opened.project.id) {
                        pendingImport = PendingImport(opened: opened, existingName: existing.name)
                    } else {
                        finishImport(opened, asCopy: false)
                    }
                }
            }
        }
    }

    private func finishImport(_ opened: ProjectPackage.Opened, asCopy: Bool) {
        do {
            let project = try store.importPackage(opened, asCopy: asCopy)
            search = ""
            path = [project.id]
        } catch {
            fileMessage = tr("Couldn’t add the project: ", "تعذّرت إضافة المشروع: ") + error.localizedDescription
        }
    }

    private func shareProjectFile(_ project: Project) {
        guard busyText == nil else { return }
        busyText = tr("Preparing the project file…", "جاري تجهيز ملف المشروع…")
        let dir = store.directory(for: project.id)
        Task.detached(priority: .userInitiated) {
            let result = Result { try ProjectStore.writePackage(project, from: dir) }
            await MainActor.run {
                busyText = nil
                switch result {
                case .success(let url): sharedFiles = SharedFiles(urls: [url])
                case .failure(let error):
                    fileMessage = tr("Couldn’t make the project file: ", "تعذّر تجهيز ملف المشروع: ") + error.localizedDescription
                }
            }
        }
    }

    // MARK: - Drawings (DXF, PDF, pictures of plans)

    @ViewBuilder
    private var openDrawingButtons: some View {
        Button(tr("Open a drawing (DXF, PDF, picture)", "فتح مخطط (DXF أو PDF أو صورة)"), systemImage: "doc.viewfinder") {
            importKind = .drawing
            importingFile = true
        }
        Button(tr("Plan photo from Photos", "صورة مخطط من الصور"), systemImage: "photo.on.rectangle") { pickingPhoto = true }
    }

    @ViewBuilder
    private var drawingsSection: some View {
        if !drawingItems.isEmpty {
            Section {
                ForEach(drawingItems) { item in
                    Button { openDrawing = item } label: { DrawingRow(item: item) }
                        .buttonStyle(.plain)
                        .swipeActions { Button(tr("Delete", "حذف")) { pendingDrawingDelete = item }.tint(.red) }
                        .contextMenu {
                            Button(tr("Show in Files", "اعرضه في الملفات"), systemImage: "folder") { AppFolders.openInFiles(item.folder) }
                            Button(tr("Delete", "حذف"), systemImage: "trash", role: .destructive) { pendingDrawingDelete = item }
                        }
                }
            } header: {
                Text(tr("Drawings", "المخططات"))
            } footer: {
                Text(tr("Plans opened from DXF, PDF or pictures. Measure on them, set their scale and export them to AutoCAD.",
                        "مخططات مفتوحة من DXF أو PDF أو صور. قِس عليها وحدّد مقياسها وصدّرها إلى أوتوكاد."))
            }
        }
    }

    /// The import screen of a drawing, and the photo picker, kept out of `body` so the compiler checks them separately
    private var drawingImportLayer: some View {
        Color.clear
            .fullScreenCover(item: $drawingRequest) { request in
                DrawingImportScreen(request: request) { folder in
                    drawingRequest = nil
                    refreshDrawings()
                    let saved = drawingItems.first { $0.folderName == folder.lastPathComponent }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openDrawing = saved }
                }
            }
            .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                photoItem = nil
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    await MainActor.run {
                        if let data {
                            drawingRequest = .photo(data)
                        } else {
                            fileMessage = tr("This photo can’t be read.", "تعذّرت قراءة هذه الصورة.")
                        }
                    }
                }
            }
    }

    private var drawingViewerLayer: some View {
        Color.clear
            .fullScreenCover(item: $openDrawing, onDismiss: refreshDrawings) { item in
                DrawingScreen(folder: item.folder, onChange: refreshDrawings)
            }
            .alert(tr("Delete this drawing?", "حذف هذا المخطط؟"),
                   isPresented: Binding(get: { pendingDrawingDelete != nil }, set: { if !$0 { pendingDrawingDelete = nil } }),
                   presenting: pendingDrawingDelete) { item in
                Button(tr("Delete", "حذف"), role: .destructive) {
                    DrawingLibrary.delete(item.folder)
                    refreshDrawings()
                }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: { item in
                Text(tr("“\(item.name)” and the file it was opened from will be deleted. Its exports stay in Files.",
                        "سيُحذف «\(item.name)» والملف الذي فُتح منه. تبقى ملفاته المصدَّرة في تطبيق الملفات."))
            }
    }

    /// The library of lighting files, kept out of `body` so the compiler checks it separately
    private var lightsLayer: some View {
        Color.clear
            .sheet(isPresented: $showLights) { IESLibrarySheet() }
            .alert(tr("Lighting library", "مكتبة الإضاءة"),
                   isPresented: Binding(get: { lightsMessage != nil }, set: { if !$0 { lightsMessage = nil } })) {
                Button(tr("Open the library", "فتح المكتبة")) { showLights = true }
                Button(tr("OK", "حسنًا"), role: .cancel) {}
            } message: {
                Text(lightsMessage ?? "")
            }
    }

    private func refreshDrawings() { drawingItems = DrawingLibrary.list() }

    private var buildingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            ProgressView(tr("Building the plan from the saved rooms…", "جاري بناء المخطط من الغرف المحفوظة…"))
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func refreshDrafts() { drafts = ScanDraftStorage.list() }

    private func resume(_ info: ScanDraftInfo) {
        guard scanSupported else {
            draftMessage = tr("Continuing a scan needs an iPhone or iPad with a LiDAR scanner.",
                              "استكمال المسح يحتاج آيفون أو آيباد فيه ماسح LiDAR.")
            return
        }
        guard let draft = ScanDraftStorage.load(info.id) else {
            draftMessage = tr("This saved scan can’t be read.", "تعذّرت قراءة هذا المسح المحفوظ.")
            return
        }
        resumeDraft = draft
    }

    /// Builds the plan from the saved rooms as they are; the rest can be scanned later with “Add rooms”
    private func openDraft(_ info: ScanDraftInfo) {
        guard !buildingDraft else { return }
        guard let draft = ScanDraftStorage.load(info.id) else {
            draftMessage = tr("This saved scan can’t be read.", "تعذّرت قراءة هذا المسح المحفوظ.")
            return
        }
        buildingDraft = true
        Task {
            let usdz = draft.directory.appendingPathComponent("roomplan_original.usdz")
            let built = await ScanBuilder.build(rooms: draft.rooms, names: draft.info.roomNames, photos: draft.photos,
                                                projectName: draft.info.projectName, floorY: nil, usdz: usdz)
            await MainActor.run {
                buildingDraft = false
                guard let result = built.result else {
                    draftMessage = built.failure ?? String(localized: "Couldn’t merge the rooms")
                    return
                }
                let map: String? = draft.worldMapURL != nil ? ScanController.worldMapFile : nil
                let output = ScanOutput(plan: result.plan, design: result.design, workDir: draft.directory,
                                        spatial: SpatialAnchor(floorY: result.floorY, worldMapFile: map))
                let project = store.createProject(from: output)
                refreshDrafts()
                path.append(project.id)
            }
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

            HStack(spacing: 8) {
                Menu {
                    openDrawingButtons
                } label: {
                    Label(tr("Open a drawing", "فتح مخطط"), systemImage: "doc.viewfinder")
                        .frame(maxWidth: .infinity).padding(.vertical, 3)
                }
                .buttonStyle(.bordered)
                Button { loadSample() } label: {
                    Label(EL("Workspace.sample"), systemImage: "square.stack.3d.up")
                        .frame(maxWidth: .infinity).padding(.vertical, 3)
                }.buttonStyle(.bordered)
            }
            Text(scanSupported ? String(localized: "Scan room by room — they’re merged into one floor plan automatically") : String(localized: "This device has no LiDAR, so it can’t scan. Load the sample floor plan from the top-right menu to try it out"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .background(.bar)
    }

    // MARK: - Last project and the widget

    /// The project changed last, turning slowly; a tap opens it
    @ViewBuilder
    private var latestSection: some View {
        if search.isEmpty, let latest = store.projects.max(by: { $0.updatedAt < $1.updatedAt }) {
            Section {
                Button { path.append(latest.id) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Group {
                            if latest.plan.walls.isEmpty {
                                TurntableView(plan: latest.plan)
                            } else {
                                // Lit by its lamps, at noon with the daylight at 5%
                                LitTurntableView(project: latest, folder: store.directory(for: latest.id))
                                    .id(latest.id)
                            }
                        }
                        .frame(height: 200)
                        .frame(maxWidth: .infinity)
                        .background(
                            LinearGradient(colors: [Color.blue.opacity(0.14), Color.blue.opacity(0.03)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 14))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(latest.name).font(.headline).foregroundStyle(.primary)
                                Text(tr("\(latest.plan.rooms.count) rooms · \(Fmt.area(latest.plan.totalArea)) m² · \(latest.design.items.count) elements",
                                        "\(latest.plan.rooms.count) غرف · \(Fmt.area(latest.plan.totalArea)) م² · \(latest.design.items.count) عنصر"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.forward.circle.fill").font(.title2).foregroundStyle(.blue)
                                .flipsForRightToLeftLayoutDirection(true)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            } header: {
                Text(tr("Last project", "آخر مشروع"))
            }
        }
    }

    /// Changes when a project or a picture changes, so the widget follows
    private var widgetKey: String {
        let projects: String = store.projects.map { "\($0.id)\($0.updatedAt.timeIntervalSince1970)\($0.name)" }.joined(separator: "|")
        return projects + "#\(thumbnails.version)"
    }

    private func updateWidget() {
        let recent = store.projects.sorted { $0.updatedAt > $1.updatedAt }.prefix(WidgetFeed.limit)
        for p in recent { thumbnails.request(p) }
        WidgetFeedWriter.update(store.projects)
    }

    /// Links from the widget: threeeplan://new and threeeplan://project/<id>
    private func openAppLink(_ url: URL) {
        switch url.host {
        case "new":
            path = []
            scanName = defaultProjectName
            pendingScan = false
            showNewProject = true
        case "project":
            if let id = UUID(uuidString: url.lastPathComponent), store.project(id) != nil {
                path = [id]
            }
        default:
            break
        }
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

/// A drawing in the projects list
private struct DrawingRow: View {
    let item: DrawingItem
    @ObservedObject var thumbnails = DrawingThumbnails.shared

    private var style: (icon: String, color: Color) {
        switch item.source {
        case .dxf: return ("square.3.layers.3d", .orange)
        case .pdf: return ("doc.richtext", .red)
        case .scan: return ("doc.viewfinder", .purple)
        case .image: return ("photo", .green)
        }
    }

    private var kindText: String {
        switch item.source {
        case .dxf: return "DXF"
        case .pdf: return "PDF"
        case .scan: return tr("Scanned PDF", "PDF ممسوح")
        case .image: return tr("Picture", "صورة")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                if let image = thumbnails.image(item.id) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: 60, height: 60)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
                } else {
                    Image(systemName: style.icon)
                        .font(.title2)
                        .foregroundStyle(style.color)
                        .frame(width: 60, height: 60)
                        .background(style.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                Image(systemName: style.icon)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(style.color, in: Circle())
                    .offset(x: 4, y: 4)
            }
            .task(id: item.updatedAt) { thumbnails.request(item) }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline).foregroundStyle(.primary)
                Text(kindText + " · " + tr("\(item.lineCount) lines", "\(item.lineCount) خط") + " · " + item.scaleText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(item.updatedAt.formatted(date: .abbreviated, time: .shortened) + (item.detail.map { " · " + $0 } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A project file waiting for the choice between replacing the project on the phone and keeping both
private struct PendingImport: Identifiable {
    let id = UUID()
    let opened: ProjectPackage.Opened
    let existingName: String
}

/// An unfinished scan in the projects list
private struct DraftRow: View {
    let info: ScanDraftInfo
    let onContinue: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "pause.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .frame(width: 52, height: 52)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.projectName).font(.headline)
                    Text(tr("Rooms saved: \(info.roomNames.count) · Photos: \(info.photos.count)",
                            "غرف محفوظة: \(info.roomNames.count) · صور: \(info.photos.count)"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(info.roomNames.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(tr("Saved \(info.updatedAt.formatted(date: .abbreviated, time: .shortened))",
                            "آخر حفظ \(info.updatedAt.formatted(date: .abbreviated, time: .shortened))"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 10) {
                Button(action: onContinue) {
                    Label(tr("Continue scanning", "أكمل المسح"), systemImage: "viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button(action: onOpen) {
                    Label(tr("Open as project", "افتحه كمشروع"), systemImage: "cube")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 4)
    }
}

private struct ProjectRow: View {
    let project: Project
    @ObservedObject var thumbnails = ProjectThumbnails.shared

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color(ModelSnapshot.background)
                if let image = thumbnails.image(project.id) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "cube").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 76, height: 57)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .task(id: project.updatedAt) { thumbnails.request(project) }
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

/// Long-press preview of a project: its model turning, with the name under it
private struct ModelPreview: View {
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TurntableView(plan: project.plan, secondsPerTurn: 14)
                .frame(width: 320, height: 240)
                .background(Color(ModelSnapshot.background))
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.headline)
                Text(tr("\(project.plan.rooms.count) rooms · \(Fmt.area(project.plan.totalArea)) m²",
                        "\(project.plan.rooms.count) غرف · \(Fmt.area(project.plan.totalArea)) م²"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(width: 320)
        .background(Color(.systemBackground))
    }
}
