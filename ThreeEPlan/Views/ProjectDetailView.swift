import ARKit
import RoomPlan
import SwiftUI

struct ProjectDetailView: View {
    @EnvironmentObject private var store: ProjectStore
    @State var project: Project

    enum Mode: CaseIterable {
        case model, plan
        var title: String {
            switch self {
            case .model: return String(localized: "3D model")
            case .plan: return String(localized: "Floor plan")
            }
        }
    }
    private enum Tool { case inspect, measure, note }

    @State var mode: Mode = .model
    @State private var tool: Tool = .inspect
    @State private var showGallery = false
    @State var viewingPhoto: FloorPlanData.SitePhoto?
    @State var selectedRoomId: String?
    @State var selectedWallId: String?
    /// Where the wall was tapped; used as the initial position when adding a door or window
    @State private var selectedWallPoint: Vec2?
    @State var editingOpening: FloorPlanData.Opening?
    @State var editingColumn: FloorPlanData.Column?
    @State var addingColumn = false
    @State private var cleanupMessage: String?
    @State private var confirmRestore = false
    @State private var measureStart: Vec3?
    @State var editingAnnotation: FloorPlanData.Annotation?
    @State private var showExport = false
    @State private var editingTrade: Trade?
    @State private var showTakeoff = false
    @State private var showTradeSettings = false
    @State private var showCamera = false
    @State private var cameraMessage: String?
    /// The room or wall chosen before the camera, and the trade it opens on
    @State private var choosingCameraTarget = false
    @State private var cameraTarget = PlacementTarget.anywhere
    @State private var cameraTrade: Trade?
    @EnvironmentObject var settingsStore: SettingsStore
    // Layers, and control of every element (ProjectDetailElements.swift)
    @State var hiddenLayers: Set<String>
    @State var showLayers = false
    @State var picked: SurveyPick?
    @State var placing: SurveyPlacing?
    @State var editingItem: PlanItem?
    @State var editingRoute: TradeRoute?
    @State var editingStair: Stair?
    @State var editingObject: FloorPlanData.Fixture?
    @State var finishRoom: FloorPlanData.Room?
    @State var heightRoomId: String?
    @State var heightInput = ""
    @State var deletingRoomId: String?
    @State private var showOverview = true
    /// The realistic lighting
    @State private var showLighting = false

    @State private var showMeasuredAlert = false
    @State private var measuredInput = ""
    @State var renamingRoomId: String?
    @State var renameText = ""
    @State private var showRenameProject = false
    @State private var showAddRooms = false
    @State private var pendingAddition: PendingAddition?
    @State private var addRoomsMessage: String?
    @State private var confirmUndoAddRooms = false
    // Editing walls on the floor plan
    @State private var editingWall: FloorPlanData.Wall?
    @State private var movingWallId: String?
    /// The plan as it was when moving started; every step is worked out from it
    @State private var moveOrigin: PlanSnapshot?
    @State private var moveDistance: Double = 0
    @State private var dragDistance: Double?
    @State private var addingWall = false
    @State private var wallStart: Vec2?
    @State private var undoStack: [PlanSnapshot] = []
    @State private var showMoveInput = false
    @State private var moveInput = ""
    @State var toast: ToastMessage?
    /// The open wall tool, and the plan before its first change (one Undo for the whole series of steps)
    @State private var wallTool: WallTool?
    @State private var wallSession: PlanSnapshot?
    @AppStorage("wallTools.pivotLeft") private var pivotLeft = true

    init(project: Project) {
        _project = State(initialValue: project)
        _hiddenLayers = State(initialValue: SurveyLayerChoice.load(project.id))
        if DemoMode.screen != nil { _showOverview = State(initialValue: false) }
        switch DemoMode.screen {
        case "model": _selectedRoomId = State(initialValue: project.plan.rooms.first?.id)
        case "plan", "door": _mode = State(initialValue: .plan)
        default: break
        }
    }

    var plan: FloorPlanData { project.plan }

    private var viewOptions: ViewOptions {
        var options = ViewOptions(showCeiling: !hiddenLayers.contains(PlanLayers.ceiling),
                                  showDimensions: !hiddenLayers.contains(PlanLayers.dimension),
                                  selectedRoomId: selectedRoomId, selectedWallId: movingWallId ?? selectedWallId, pendingPoint: measureStart,
                                  showPhotos: !hiddenLayers.contains(PlanLayers.photo), selectedColumnId: editingColumn?.id,
                                  items: project.design.items, routes: project.design.routes)
        options.showObjects = true
        options.hiddenLayers = hiddenLayers
        options.picked = shownPick
        return options
    }

    /// The element drawn as selected: the one picked, or the one whose form is open
    private var shownPick: SurveyPick? {
        if let o = editingOpening { return .opening(o.id) }
        if let r = editingRoute { return .route(r.id) }
        return picked
    }

    /// While a column is placed, only walls and floors take taps
    private var planShow: PlanShow {
        PlanShow(hidden: hiddenLayers, design: project.design, elements: !addingColumn, picked: shownPick)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                workspaceTab(EL("Workspace.overview"), icon: "square.grid.2x2", selected: showOverview) { showOverview = true }
                workspaceTab(EL("Workspace.survey"), icon: "ruler", selected: !showOverview) { showOverview = false }
            }.padding(.horizontal).padding(.vertical, 8)
            if showOverview { overview } else { surveyView }
        }
        .background(addRoomsLayer)
        .background(wallLayer)
        .background(elementsLayer)
        .background(lightingLayer)
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editingTrade = .electrical } label: {
                    Image(systemName: "square.stack.3d.up").accessibilityLabel(tr("Trades", "التخصصات"))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename floor plan", systemImage: "pencil") {
                        renameText = project.name
                        showRenameProject = true
                    }
                    Button("Site photos (\(plan.sitePhotos.count))", systemImage: "photo.on.rectangle") { showGallery = true }
                    Button("Clean up walls", systemImage: "wand.and.stars") { cleanupWalls() }
                    if hasCleanupBackup {
                        Button("Restore original walls", systemImage: "arrow.uturn.backward") { confirmRestore = true }
                    }
                    Button(tr("Export center", "مركز التصدير"), systemImage: "square.and.arrow.up") { showExport = true }
                    Button(tr("Add rooms", "إضافة غرف"), systemImage: "plus.viewfinder") { startAddRooms() }
                    if hasAddRoomsBackup {
                        Button(tr("Undo adding rooms", "التراجع عن إضافة الغرف"), systemImage: "arrow.uturn.backward") {
                            confirmUndoAddRooms = true
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(item: $editingTrade) { trade in
            TradeEditor(plan: plan, design: project.design, trade: trade, project: project, projectDir: store.directory(for: project.id),
                        onCamera: { editingTrade = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openCamera(trade: trade) } },
                        onSave: saveDesign)
                .environmentObject(settingsStore)
        }
        .fullScreenCover(isPresented: $showCamera) {
            // The saved room map when there is one; otherwise (or when it isn't recognised) two corners of a wall
            ARPlacementScreen(plan: plan, floorY: project.spatial?.floorY ?? 0, source: .saved(worldMapURL, cameraMap: store.directory(for: project.id)
                                .appendingPathComponent(ARPlacementScreen.cameraMapFile)), design: project.design,
                              target: cameraTarget, initialTrade: cameraTrade, north: plan.north,
                              onSave: { try? saveDesign($0) }, onNorth: saveNorth)
                .environmentObject(settingsStore)
        }
        .sheet(isPresented: $choosingCameraTarget) {
            CameraTargetSheet(plan: plan, target: cameraTarget) { t in
                cameraTarget = t
                choosingCameraTarget = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showCamera = true }
            }
        }
        .sheet(isPresented: $showTakeoff) {
            TakeoffView(plan: plan, design: project.design).environmentObject(settingsStore)
        }
        .sheet(isPresented: $showTradeSettings) {
            TradeSettingsView().environmentObject(settingsStore)
        }
        .alert(tr("Camera placement", "التسجيل بالكاميرا"), isPresented: Binding(get: { cameraMessage != nil }, set: { if !$0 { cameraMessage = nil } })) {
            Button(tr("OK", "حسنًا")) {}
        } message: { Text(cameraMessage ?? "") }
        .sheet(isPresented: $showGallery) {
            SitePhotoGallery(projectId: project.id, plan: plan, onDelete: deleteSitePhoto)
        }
        .sheet(item: $viewingPhoto) { photo in
            NavigationStack {
                SitePhotoViewer(projectId: project.id, photo: photo, plan: plan, onDelete: deleteSitePhoto)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { viewingPhoto = nil }
                        }
                    }
            }
        }
        .sheet(item: $editingAnnotation) { ann in
            AnnotationSheet(projectId: project.id, annotation: ann,
                            isNew: !plan.annotations.contains { $0.id == ann.id },
                            onSave: saveAnnotation, onDelete: { deleteAnnotation(ann.id) })
        }
        .sheet(item: $editingOpening) { o in
            OpeningEditor(plan: plan, opening: o, isNew: plan.opening(o.id) == nil,
                          onSave: saveOpening, onDelete: { deleteOpening(o.id) }, onApplyGlass: applyGlass)
        }
        .sheet(item: $editingColumn) { c in
            ColumnEditor(column: c, isNew: !plan.columns.contains { $0.id == c.id },
                         onSave: saveColumn, onDelete: { deleteColumn(c.id) })
        }
        .alert("Walls cleaned up", isPresented: Binding(get: { cleanupMessage != nil }, set: { if !$0 { cleanupMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(cleanupMessage ?? "")
        }
        .confirmationDialog("Restore to before the first cleanup?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore", role: .destructive) { restoreWalls() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Doors, windows, columns and notes changed after the cleanup will also be reverted.")
        }
        .sheet(isPresented: $showExport) {
            ExportSheet(project: project, projectDir: store.directory(for: project.id))
        }
        .alert("Enter measured length", isPresented: $showMeasuredAlert) {
            TextField("In mm, e.g. 4180", text: $measuredInput)
                .keyboardType(.numberPad)
            Button("Save") { saveMeasured() }
            if selectedWall?.measuredLength != nil {
                Button("Clear measured value", role: .destructive) { setMeasured(nil) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The wall length you measured with a tape. The model doesn’t change; both values are exported and AI is told to prefer the measured one.")
        }
        .alert("Rename room", isPresented: Binding(get: { renamingRoomId != nil }, set: { if !$0 { renamingRoomId = nil } })) {
            TextField("Room name", text: $renameText)
            Button("Save") { renameRoom() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename floor plan", isPresented: $showRenameProject) {
            TextField("Floor plan name", text: $renameText)
            Button("Save") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                project.name = name
                project.plan.meta.projectName = name
                persist()
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            guard let screen = DemoMode.screen else { return }
            try? await Task.sleep(for: .milliseconds(800))
            if screen == "note" { editingAnnotation = plan.annotations.first }
            if screen == "export" || screen == "exportviewer" { showExport = true }
            if screen.hasPrefix("light") { showLighting = true }
            if screen == "linkcard" { editingTrade = .electrical }
            if screen == "door" { editingOpening = plan.opening("D2") ?? plan.openings.first }
        }
        .onChange(of: tool) { _, _ in
            measureStart = nil
            selectedWallId = nil
            picked = nil
        }
    }

    private var surveyView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
                Button { showLighting = true } label: {
                    Label(tr("Lighting", "الإضاءة"), systemImage: "lightbulb.max.fill").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            roomChips

            ZStack(alignment: .bottom) {
                switch mode {
                case .model:
                    ModelViewer(plan: plan, options: viewOptions, onTap: handleHit)
                case .plan:
                    FloorPlanView(plan: plan, highlightRoomId: selectedRoomId ?? picked?.roomId, selectedOpeningId: editingOpening?.id,
                                  selectedWallId: movingWallId ?? selectedWallId, selectedColumnId: editingColumn?.id,
                                  onTap: handlePlanHit, guide: wallGuide,
                                  onDrag: wallDragHandler, onTapPoint: planTapHandler, show: planShow)
                }
                VStack(spacing: 8) {
                    if let hint { hintBubble(hint) }
                    if let id = movingWallId, let wall = plan.wall(id) {
                        moveCard(wall)
                    } else if let placing {
                        placingCard(placing)
                    } else if let wall = selectedWall {
                        wallCard(wall)
                    } else {
                        pickedCard
                    }
                }
                .padding()
            }
            .toast($toast)

            if mode == .model { toolBar } else { planBar }
        }
    }

    private var overview: some View {
        let design = project.design
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    metric(EL("Workspace.rooms"), value: String(plan.rooms.count), icon: "square.split.2x2")
                    metric(EL("Workspace.area"), value: Fmt.area(plan.totalArea) + " m²", icon: "ruler")
                    metric(tr("Elements", "العناصر"), value: String(design.items.count), icon: "square.stack.3d.up")
                }
                HStack {
                    Text(tr("Trades", "التخصصات")).font(.headline)
                    Spacer()
                    Button { showTradeSettings = true } label: {
                        Label(tr("Settings", "الإعدادات"), systemImage: "slider.horizontal.3").font(.caption)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Trade.allCases) { trade in tradeTile(trade, design: design) }
                    quickTile(tr("Camera", "بالكاميرا"), detail: tr("Tap real elements", "سجّل العناصر الحقيقية"),
                              icon: "camera.viewfinder", color: .pink) { openCamera() }
                }
                exportCard
                addRoomsCard
                if design.routes.contains(where: { design.warning($0) }) {
                    Label(tr("Some routes exceed your review limits", "بعض المسارات تتجاوز حدود المراجعة"), systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Text(EL("Workspace.workflow")).font(.headline)
                workflowRow(tr("Realistic lighting", "الإضاءة الواقعية"), detail: tr("Lamps lit by their switches, the time of day, and the light in each room",
                                                                                        "اللمبات بمفاتيحها ووقت اليوم وشدة الإضاءة في كل غرفة"),
                            icon: "lightbulb.max", color: .orange) { showLighting = true }
                workflowRow(tr("Quantities", "الحصر"), detail: tr("Counts, lengths and areas of every trade, with Excel export",
                                                                  "أعداد وأطوال ومساحات كل التخصصات مع تصدير Excel"),
                            icon: "list.bullet.rectangle", color: .teal) { showTakeoff = true }
                workflowRow(EL("Workspace.survey"), detail: EL("Workspace.survey.help"), icon: "cube.transparent", color: .blue) { showOverview = false }
                workflowRow(EL("Workspace.photos"), detail: EL("Workspace.photos.help"), icon: "photo.on.rectangle", color: .indigo) { showGallery = true }
            }.padding()
        }.background(Color(.systemGroupedBackground))
    }

    /// The realistic lighting, kept out of `body` so the compiler checks it separately
    private var lightingLayer: some View {
        Color.clear
            .fullScreenCover(isPresented: $showLighting) {
                LightingScreen(project: project, folder: store.directory(for: project.id), onSave: { try? saveDesign($0) }, onTrades: {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { editingTrade = .electrical }
                })
                .environmentObject(settingsStore)
            }
    }

    /// Wide card under the trades: the export center
    private var exportCard: some View {
        Button { showExport = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.up.on.square.fill").font(.title2).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Export center", "مركز التصدير")).font(.headline).foregroundStyle(.primary)
                    Text(tr("PDF and DXF with every layer · Excel · image · full package",
                            "PDF و DXF بكل الطبقات · Excel · صورة · الحزمة الكاملة"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func tradeTile(_ trade: Trade, design: TradeDesign) -> some View {
        let items = design.items(for: trade)
        let detail: String
        if trade == .finishes {
            detail = tr("\(design.finishes.count) of \(plan.rooms.count) rooms", "\(design.finishes.count) من \(plan.rooms.count) غرف")
        } else if items.isEmpty {
            detail = tr("Not started", "لم يبدأ")
        } else {
            let existing = items.filter { $0.status == .existing }.count
            detail = tr("\(existing) existing · \(items.count - existing) proposed", "\(existing) قائم · \(items.count - existing) مقترح")
        }
        return quickTile(trade.title, detail: detail, icon: trade.icon, color: trade.color) { editingTrade = trade }
    }

    private func quickTile(_ title: String, detail: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                    .frame(width: 44, height: 44).background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Adding rooms

    /// Wide card under the export center: scan more rooms into this project
    private var addRoomsCard: some View {
        Button { startAddRooms() } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.viewfinder").font(.title2).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(Color.green.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Add rooms", "إضافة غرف")).font(.headline).foregroundStyle(.primary)
                    Text(worldMapURL != nil
                         ? tr("Scan more rooms; the saved room map puts them in place", "امسح غرفًا أخرى؛ الخريطة المحفوظة تضعها في مكانها")
                         : tr("Scan more rooms and join them at a shared door", "امسح غرفًا أخرى واربطها بالمخطط عند باب مشترك"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    /// The add-rooms flow (scan → place → merge), kept out of `body` so the compiler checks it separately
    private var addRoomsLayer: some View {
        Color.clear
            .fullScreenCover(isPresented: $showAddRooms) {
                ScanScreen(projectName: project.name, extending: addRoomsExtension) { output in
                    showAddRooms = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pendingAddition = PendingAddition(output: output) }
                }
                .environmentObject(settingsStore)
            }
            .fullScreenCover(item: $pendingAddition) { addition in
                RoomAlignScreen(base: project.plan, baseDesign: project.design, output: addition.output,
                                onMerge: { plan, design, report in
                                    applyAddition(addition.output, plan: plan, design: design, report: report)
                                },
                                onCancel: {
                                    store.discardScan(addition.output)
                                    pendingAddition = nil
                                })
            }
            .alert(tr("Rooms added", "تمت إضافة الغرف"),
                   isPresented: Binding(get: { addRoomsMessage != nil }, set: { if !$0 { addRoomsMessage = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(addRoomsMessage ?? "")
            }
            .confirmationDialog(tr("Undo adding rooms?", "التراجع عن إضافة الغرف؟"), isPresented: $confirmUndoAddRooms,
                                titleVisibility: .visible) {
                Button(tr("Undo", "تراجع"), role: .destructive) { undoAddRooms() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("The project goes back to how it was before the last rooms were added. Changes made since then are lost.",
                        "يرجع المشروع كما كان قبل إضافة آخر غرف، وتضيع أي تعديلات تمت بعدها."))
            }
    }

    private var addRoomsExtension: ScanExtension {
        ScanExtension(worldMapURL: worldMapURL, floorY: project.spatial?.floorY, existingRoomNames: plan.rooms.map(\.name))
    }

    private var addRoomsBackupURL: URL {
        store.directory(for: project.id).appendingPathComponent(ProjectStore.addRoomsBackupFile)
    }

    private var hasAddRoomsBackup: Bool { FileManager.default.fileExists(atPath: addRoomsBackupURL.path) }

    private func startAddRooms() {
        guard RoomCaptureSession.isSupported else {
            cameraMessage = tr("Adding rooms needs an iPhone or iPad with a LiDAR scanner.",
                               "إضافة الغرف تحتاج آيفون أو آيباد فيه ماسح LiDAR.")
            return
        }
        showAddRooms = true
    }

    private func applyAddition(_ output: ScanOutput, plan merged: FloorPlanData, design: TradeDesign, report: PlanMerge.Report) {
        // Keep the project as it was, so adding the rooms can be undone
        if let data = try? JSONCoding.encoder.encode(project) {
            try? data.write(to: addRoomsBackupURL, options: .atomic)
        }
        let hadMap = worldMapURL != nil
        store.absorbScan(output, into: project.id)
        project.plan = merged
        project.design = design
        if output.placedByMap, let file = output.spatial?.worldMapFile {
            project.spatial = SpatialAnchor(floorY: project.spatial?.floorY ?? output.spatial?.floorY ?? 0, worldMapFile: file)
        }
        // Rooms found on the saved map share the project's axes, so their north readings add to the project's
        if output.placedByMap, let north = output.plan.north {
            var all = project.plan.north ?? NorthEstimate()
            all.merge(north)
            project.plan.north = all
        }
        persist()
        selectedRoomId = nil
        pendingAddition = nil
        var text = tr("Rooms added: \(report.rooms) · walls shared with the old rooms: \(report.sharedWalls) · doors joined: \(report.sharedOpenings) · elements: \(report.items).",
                      "غرف مضافة: \(report.rooms) · حوائط مشتركة مع الغرف القديمة: \(report.sharedWalls) · أبواب مدمجة: \(report.sharedOpenings) · عناصر: \(report.items).")
        if !output.placedByMap && hadMap {
            text += "\n" + tr("Recording with the camera works in the old rooms; the new rooms were placed by hand.",
                               "التسجيل بالكاميرا يعمل في الغرف القديمة؛ الغرف الجديدة وُضعت يدويًا.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { addRoomsMessage = text }
    }

    private func undoAddRooms() {
        guard let restored = store.undoAddingRooms(project.id) else { return }
        project = restored
        selectedRoomId = nil
    }

    private var worldMapURL: URL? {
        guard let file = project.spatial?.worldMapFile else { return nil }
        let url = store.directory(for: project.id).appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// First the room or wall, then the camera. Without a saved room map the camera is lined up with two corners.
    private func openCamera(trade: Trade? = nil) {
        if !plan.walls.isEmpty, ARWorldTrackingConfiguration.isSupported {
            cameraTrade = trade
            choosingCameraTarget = true
        } else if plan.walls.isEmpty {
            cameraMessage = tr("This project has no walls yet. Scan the rooms or draw the walls first; you can still add elements on the plan.",
                               "هذا المشروع لا يحتوي على حوائط بعد. امسح الغرف أو ارسم الحوائط أولًا، ويمكنك دائمًا إضافة العناصر على المخطط.")
        } else {
            cameraMessage = tr("This device does not support world tracking.", "هذا الجهاز لا يدعم تتبع المكان.")
        }
    }

    /// North learnt by the camera, kept with the plan
    private func saveNorth(_ north: NorthEstimate) {
        var updated = project
        updated.plan.north = north
        updated.updatedAt = Date()
        try? store.saveChecked(updated)
        project = updated
    }

    private func saveDesign(_ design: TradeDesign) throws {
        var updated = project
        updated.design = design
        updated.updatedAt = Date()
        try store.saveChecked(updated)
        project = updated
    }

    private func workspaceTab(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .background(selected ? Color.accentColor.opacity(0.13) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).font(.caption)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func workflowRow(_ title: String, detail: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                    .frame(width: 46, height: 46).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }

    // MARK: - Room switching

    private var roomChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(String(localized: "All"), selected: selectedRoomId == nil) { selectedRoomId = nil }
                ForEach(plan.rooms) { room in
                    chip("\(room.name) \(Fmt.area(room.area))㎡", selected: selectedRoomId == room.id) {
                        selectedRoomId = selectedRoomId == room.id ? nil : room.id
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            renameText = room.name
                            renamingRoomId = room.id
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor.opacity(0.15) : Color(.secondarySystemBackground), in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom toolbar

    private var toolBar: some View {
        HStack {
            toolButton("Dimensions", "ruler", .inspect)
            toolButton("Measure", "ruler.fill", .measure)
            toolButton("Note", "mappin.and.ellipse", .note)
            displayMenu
            layersButton
            if !undoStack.isEmpty {
                Button { undoPlan() } label: {
                    toolLabel(LocalizedStringKey(tr("Undo", "تراجع")), "arrow.uturn.backward", active: false)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    /// General display: what is written over the model, the ceiling, photo positions and all trade elements
    private var displayMenu: some View {
        Menu {
            Section(tr("General display", "العرض العام")) {
                Toggle("Dimension labels", isOn: layerBinding(PlanLayers.dimension))
                Toggle(tr("Room names", "أسماء الغرف"), isOn: layerBinding(PlanLayers.roomText))
                if mode == .model { Toggle("Ceiling", isOn: layerBinding(PlanLayers.ceiling)) }
                Toggle("Photo positions (\(plan.sitePhotos.count))", isOn: layerBinding(PlanLayers.photo))
                Toggle(tr("Trade elements (\(project.design.items.count))", "عناصر التخصصات (\(project.design.items.count))"), isOn: tradesBinding)
            }
            Button(tr("Show everything", "إظهار الكل"), systemImage: "eye") { hiddenLayers = SurveyLayerChoice.usual }
        } label: {
            toolLabel(LocalizedStringKey(tr("Display", "العرض العام")), "eye", active: false)
        }
        .frame(maxWidth: .infinity)
    }

    /// The project's real layers
    private var layersButton: some View {
        Button { showLayers = true } label: {
            toolLabel("Layers", "square.3.layers.3d", active: !hiddenLayers.subtracting(SurveyLayerChoice.usual).isEmpty)
        }
        .frame(maxWidth: .infinity)
    }

    private var isAdding: Bool { addingColumn || addingWall || placing == .newStair }

    private func stopAdding() {
        addingColumn = false
        addingWall = false
        wallStart = nil
        placing = nil
    }

    /// Adds a wall, a column, stairs, elements or rooms
    @ViewBuilder
    private var addMenu: some View {
        if isAdding {
            Button { stopAdding() } label: {
                toolLabel(LocalizedStringKey(tr("Cancel", "إلغاء")), "xmark.circle", active: true)
            }
            .frame(maxWidth: .infinity)
        } else {
            Menu {
                Button(tr("Wall", "حائط"), systemImage: "line.diagonal") { toggleAddWall() }
                Button(tr("Column", "عمود"), systemImage: "square.dashed.inset.filled") { startAddColumn() }
                Button(tr("Stairs", "درج"), systemImage: "figure.stairs") { startPlacing(.newStair) }
                Button(tr("Find stairs in the scan", "التعرف على الدرج تلقائيًا"), systemImage: "wand.and.stars") { findStairs(announce: true) }
                Divider()
                Button(tr("Trade elements", "عناصر التخصصات"), systemImage: "square.stack.3d.up") { editingTrade = .electrical }
                Button(tr("Rooms by scanning", "غرف بالمسح"), systemImage: "plus.viewfinder") { startAddRooms() }
            } label: {
                toolLabel(LocalizedStringKey(tr("Add", "إضافة")), "plus.circle", active: false)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func startAddColumn() {
        addingColumn = true
        selectedWallId = nil
        picked = nil
    }

    /// Bottom of the floor plan: add, general display, layers, undo
    private var planBar: some View {
        HStack {
            addMenu
                .disabled(movingWallId != nil)
            displayMenu
            layersButton
            Button {
                undoPlan()
            } label: {
                toolLabel(LocalizedStringKey(tr("Undo", "تراجع")), "arrow.uturn.backward", active: false)
            }
            .frame(maxWidth: .infinity)
            .disabled(undoStack.isEmpty || movingWallId != nil)
            .opacity(undoStack.isEmpty || movingWallId != nil ? 0.4 : 1)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    private func toolButton(_ title: LocalizedStringKey, _ icon: String, _ t: Tool) -> some View {
        Button { tool = t } label: { toolLabel(title, icon, active: tool == t) }
            .frame(maxWidth: .infinity)
    }

    private func toolLabel(_ title: LocalizedStringKey, _ icon: String, active: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.title3)
            Text(title).font(.caption2)
        }
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
    }

    private var hint: String? {
        if placing != nil || picked != nil { return nil }
        if mode == .plan {
            if movingWallId != nil { return nil }
            if addingWall {
                return wallStart == nil
                    ? tr("Tap where the new wall starts (it snaps to wall ends)", "اضغط مكان بداية الحائط الجديد (يلتصق بأطراف الحوائط)")
                    : tr("Tap where it ends; it squares with the plan and stops on the wall it reaches", "اضغط مكان نهايته؛ يستقيم مع المخطط ويقف عند الحائط الذي يصل إليه")
            }
            if addingColumn { return String(localized: "Tap to place a column; near a wall it snaps to the wall") }
            return selectedWallId == nil
                ? tr("Tap anything to control it: a wall, door, window, column, stairs, room or element",
                     "اضغط على أي شيء للتحكم فيه: حائط أو باب أو شباك أو عمود أو درج أو غرفة أو عنصر")
                : nil
        }
        switch tool {
        case .inspect:
            return selectedWallId == nil
                ? tr("Tap anything to control it: a wall, window, stairs, room or element. Units: mm",
                     "اضغط على أي شيء للتحكم فيه: حائط أو شباك أو درج أو غرفة أو عنصر. الوحدة: مم")
                : nil
        case .measure: return measureStart == nil ? String(localized: "Measure: tap the first point") : String(localized: "Measure: tap the second point")
        case .note: return String(localized: "Tap the model to add a note (photos optional)")
        }
    }

    private func hintBubble(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
    }

    // MARK: - Selected wall

    private var selectedWall: FloorPlanData.Wall? {
        selectedWallId.flatMap { plan.wall($0) }
    }

    private func wallCard(_ wall: FloorPlanData.Wall) -> some View {
        let rooms = wall.roomIds.compactMap { plan.room($0)?.name }.joined(separator: " / ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(tr("Wall \(wall.id)", "الحائط \(wall.id)")).font(.headline)
                Text(rooms).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if wallSession != nil {
                    Button { undoWallSession() } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill").font(.title3)
                    }
                    .accessibilityLabel(tr("Undo these changes", "تراجع عن هذه التغييرات"))
                }
                Button { editingWall = wall } label: {
                    Image(systemName: "ellipsis.circle.fill").font(.title3)
                }
                .accessibilityLabel(tr("Type the values", "اكتب القيم"))
                Button { closeWallCard() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            wallSummary(wall)
            WallToolBar(tool: $wallTool, onMove: { startMove(wall) })
            if let tool = wallTool {
                WallToolPanel(tool: tool, plan: plan, wall: wall, building: settingsStore.settings.building) { op in
                    performWallOperation(op, on: wall.id)
                }
            } else {
                wallDetails(wall)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    /// Length, thickness and height at a glance; the link marks values that follow the building settings
    private func wallSummary(_ wall: FloorPlanData.Wall) -> some View {
        HStack(spacing: 14) {
            summaryItem(tr("Length (mm)", "الطول (مم)"), Fmt.mm(wall.length), linked: false)
            summaryItem(tr("Thickness", "السُمك"), Fmt.mm(wall.thickness), linked: wall.followsBuildingThickness)
            summaryItem(tr("Height", "الارتفاع"), Fmt.mm(wall.height), linked: wall.followsBuildingHeight)
            Spacer(minLength: 0)
            if wall.isCurved {
                Text(tr("curved (approx.)", "منحني (تقريبي)")).font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    private func summaryItem(_ title: String, _ value: String, linked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 3) {
                Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
                if linked { Image(systemName: "link").font(.caption2).foregroundStyle(.blue) }
            }
        }
    }

    /// Doors, windows, columns and the measured length of the wall (shown when no tool is open)
    private func wallDetails(_ wall: FloorPlanData.Wall) -> some View {
        let openings = plan.openings(on: wall.id)
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(plan.columns.filter { $0.wallIds.contains(wall.id) }) { c in
                        Button(L10n.column(c), systemImage: "square.dashed.inset.filled") { editingColumn = c }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    ForEach(openings) { o in
                        Button("\(L10n.title(o)) \(Fmt.mm(o.width))×\(Fmt.mm(o.height))") { editingOpening = o }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Button("Add door", systemImage: "plus") { addOpening(.door, on: wall) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Add window", systemImage: "plus") { addOpening(.window, on: wall) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            HStack {
                Text(wall.measuredLength.map { String(localized: "Measured \(Fmt.mm($0))") } ?? String(localized: "No measured value yet"))
                    .font(.subheadline)
                    .foregroundStyle(wall.measuredLength == nil ? .secondary : .primary)
                Spacer()
                Button(wall.measuredLength == nil ? String(localized: "Add measured value") : String(localized: "Edit measured value")) {
                    measuredInput = wall.measuredLength.map(Fmt.mm) ?? ""
                    showMeasuredAlert = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Tap handling

    private func handleHit(_ hit: ViewerHit) {
        if case .annotation(let id) = hit {
            editingAnnotation = plan.annotations.first { $0.id == id }
            return
        }
        if case .photo(let id) = hit {
            viewingPhoto = plan.sitePhotos.first { $0.id == id }
            return
        }
        switch tool {
        case .inspect:
            switch hit {
            case .wall(let id, let p):
                selectedWallPoint = p.xy
                picked = nil
                selectedWallId = selectedWallId == id ? nil : id
            case .column(let id, _):
                editingColumn = plan.columns.first { $0.id == id }
            case .element(let p, _):
                choose(p)
            default:
                selectedWallId = nil
                picked = nil
            }
        case .measure:
            guard let p = point(of: hit) else { return }
            if let a = measureStart {
                let ann = FloorPlanData.Annotation(
                    id: UUID().uuidString, number: plan.nextAnnotationNumber, kind: .measurement, text: "",
                    position: a, endPosition: p, distance: (p - a).length, photos: [],
                    cameraPosition: nil, cameraDirection: nil, createdAt: Date())
                project.plan.annotations.append(ann)
                measureStart = nil
                persist()
            } else {
                measureStart = p
            }
        case .note:
            guard let p = point(of: hit) else { return }
            editingAnnotation = FloorPlanData.Annotation(
                id: UUID().uuidString, number: plan.nextAnnotationNumber, kind: .note, text: "",
                position: p, endPosition: nil, distance: nil, photos: [],
                cameraPosition: nil, cameraDirection: nil, createdAt: Date())
        }
    }

    private func handlePlanHit(_ hit: PlanHit) {
        guard movingWallId == nil else { return }
        if addingColumn {
            switch hit {
            case .floor(let p), .wall(_, let p):
                editingColumn = newColumn(at: p)
                addingColumn = false
                return
            default:
                break
            }
        }
        switch hit {
        case .column(let id):
            editingColumn = plan.columns.first { $0.id == id }
        case .floor(let p):
            chooseRoom(at: p)
        case .opening(let id):
            editingOpening = plan.opening(id)
        case .wall(let id, let p):
            selectedWallPoint = p
            picked = nil
            selectedWallId = selectedWallId == id ? nil : id
        case .element(let p):
            choose(p)
        case .note(let id):
            editingAnnotation = plan.annotations.first { $0.id == id }
        case .photo(let id):
            viewingPhoto = plan.sitePhotos.first { $0.id == id }
        case .nothing:
            selectedWallId = nil
            picked = nil
        }
    }

    /// Add a door or window to the selected wall, at the point that was just tapped
    private func addOpening(_ kind: FloorPlanData.OpeningKind, on wall: FloorPlanData.Wall) {
        let width = kind == .door ? 0.9 : 1.2
        var center = wall.length / 2
        if let p = selectedWallPoint { center = (p - wall.start).dot(wall.direction) }
        center = min(max(center, width / 2), max(wall.length - width / 2, width / 2))
        editingOpening = FloorPlanData.Opening(
            id: "\(kind == .door ? "D" : "WIN")\(UUID().uuidString.prefix(4))", kind: kind, wallId: wall.id,
            centerOffset: center, width: min(width, wall.length),
            height: kind == .door ? min(2.1, wall.height) : 1.2, sillHeight: kind == .door ? 0 : 0.9,
            isOpen: nil, style: kind == .door ? .swingDoor : .slidingWindow)
    }

    /// New column: within 60 cm of a wall it attaches to the wall's room side, aligned with the wall; otherwise it is freestanding, aligned with the space's dominant direction
    private func newColumn(at p: Vec2) -> FloorPlanData.Column {
        let size = 0.4
        let height = plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.height ?? plan.maxHeight
        let id = "C\(UUID().uuidString.prefix(4))"
        if let wall = plan.walls.min(by: { Geo.distance(p, segment: $0.start, $0.end) < Geo.distance(p, segment: $1.start, $1.end) }),
           Geo.distance(p, segment: wall.start, wall.end) < 0.6 {
            let t = min(max((p - wall.start).dot(wall.direction), size / 2), max(wall.length - size / 2, size / 2))
            let foot = wall.start + wall.direction * t
            let center = foot - wall.outward * (size / 2)
            return FloorPlanData.Column(id: id, kind: .pilaster, center: center, width: size, depth: size,
                                        yaw: atan2(wall.direction.y, wall.direction.x), height: height, wallIds: [], source: "manual")
        }
        return FloorPlanData.Column(id: id, kind: .freestanding, center: p, width: size, depth: size,
                                    yaw: WallCleanup.dominantAngle(plan.walls), height: height, wallIds: [], source: "manual")
    }

    private func saveColumn(_ c: FloorPlanData.Column) {
        pushUndo(snapshot)
        if let i = project.plan.columns.firstIndex(where: { $0.id == c.id }) {
            project.plan.columns[i] = c
        } else {
            project.plan.columns.append(c)
        }
        persist()
    }

    private func deleteColumn(_ id: String) {
        pushUndo(snapshot)
        project.plan.columns.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Wall cleanup

    private var cleanupBackupURL: URL {
        store.directory(for: project.id).appendingPathComponent("plan_before_cleanup.json")
    }

    private var hasCleanupBackup: Bool { FileManager.default.fileExists(atPath: cleanupBackupURL.path) }

    private func cleanupWalls() {
        pushUndo(snapshot)
        // Back up only the state before the first cleanup
        if !hasCleanupBackup, let data = try? JSONCoding.encoder.encode(project.plan) {
            try? data.write(to: cleanupBackupURL, options: .atomic)
        }
        let r = WallCleanup.run(&project.plan)
        PlacementEngine.reattach(&project.design, plan: project.plan)
        persist()
        cleanupMessage = String(localized: "Straightened: \(r.snapped) · merged: \(r.merged) · noise removed: \(r.removed) · columns found: \(r.pilasters + r.freestanding).")
    }

    private func restoreWalls() {
        guard let data = try? Data(contentsOf: cleanupBackupURL),
              let original = try? JSONCoding.decoder.decode(FloorPlanData.self, from: data) else { return }
        project.plan = original
        PlacementEngine.reattach(&project.design, plan: project.plan)
        try? FileManager.default.removeItem(at: cleanupBackupURL)
        persist()
    }

    private func saveOpening(_ o: FloorPlanData.Opening) {
        pushUndo(snapshot)
        if let i = project.plan.openings.firstIndex(where: { $0.id == o.id }) {
            project.plan.openings[i] = o
        } else {
            project.plan.openings.append(o)
        }
        persist()
    }

    private func deleteOpening(_ id: String) {
        pushUndo(snapshot)
        project.plan.openings.removeAll { $0.id == id }
        persist()
    }

    private func point(of hit: ViewerHit) -> Vec3? {
        switch hit {
        case .wall(_, let p), .surface(let p), .column(_, let p), .element(_, let p): return p
        default: return nil
        }
    }

    // MARK: - Saving

    func persist() {
        project.updatedAt = Date()
        store.save(project)
    }

    private func saveAnnotation(_ ann: FloorPlanData.Annotation, newImages: [UIImage]) {
        var ann = ann
        for img in newImages {
            if let rel = try? store.savePhoto(img, projectId: project.id) { ann.photos.append(rel) }
        }
        if let i = project.plan.annotations.firstIndex(where: { $0.id == ann.id }) {
            project.plan.annotations[i] = ann
        } else {
            project.plan.annotations.append(ann)
        }
        persist()
    }

    private func deleteSitePhoto(_ id: String) {
        guard let photo = plan.sitePhotos.first(where: { $0.id == id }) else { return }
        project.plan.sitePhotos.removeAll { $0.id == id }
        // If no note uses this photo any more, delete the file too
        if !project.plan.annotations.contains(where: { $0.photos.contains(photo.path) }) {
            try? FileManager.default.removeItem(at: store.photoURL(projectId: project.id, relativePath: photo.path))
        }
        persist()
    }

    private func deleteAnnotation(_ id: String) {
        project.plan.annotations.removeAll { $0.id == id }
        persist()
    }

    private func saveMeasured() {
        guard let mm = Fmt.positiveMillimeters(measuredInput) else { return }
        setMeasured(mm / 1000)
    }

    private func setMeasured(_ meters: Double?) {
        guard let id = selectedWallId, let i = project.plan.walls.firstIndex(where: { $0.id == id }) else { return }
        project.plan.walls[i].measuredLength = meters
        persist()
    }

    // MARK: - Editing walls

    /// Sheets and alerts of wall editing, kept out of `body` so the compiler checks them separately
    private var wallLayer: some View {
        Color.clear
            .sheet(item: $editingWall) { wall in
                WallEditor(plan: plan, wall: wall, itemCount: project.design.items.filter { $0.wallId == wall.id }.count,
                           building: settingsStore.settings.building,
                           onSave: { change in applyWallChange(wall.id, change) },
                           onDelete: { deleteWall(wall.id) })
            }
            .alert(tr("Distance from where it was", "المسافة من مكانه الأصلي"), isPresented: $showMoveInput) {
                TextField(tr("cm, e.g. 12 or -5", "سم، مثل 12 أو -5"), text: $moveInput)
                    .keyboardType(.numbersAndPunctuation)
                Button(tr("Move", "حرّك")) { moveByInput() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("Positive moves the wall outward (the room gets bigger), negative inward.",
                        "الموجب يحرك الحائط للخارج (الغرفة تكبر)، والسالب للداخل (الغرفة تصغر)."))
            }
            .onChange(of: mode) { _, _ in leaveWallTools() }
            .onChange(of: selectedWallId) { _, _ in wallSession = nil }
            .onChange(of: settingsStore.settings.building) { _, _ in followBuilding() }
            .onAppear { followBuilding() }
    }

    var snapshot: PlanSnapshot { PlanSnapshot(plan: project.plan, design: project.design) }

    func pushUndo(_ s: PlanSnapshot) {
        undoStack.append(s)
        if undoStack.count > 30 { undoStack.removeFirst() }
    }

    private func undoPlan() {
        guard movingWallId == nil, let last = undoStack.popLast() else { return }
        project.plan = last.plan
        project.design = last.design
        selectedWallId = nil
        picked = nil
        persist()
        toast = ToastMessage(text: tr("Undone", "تم التراجع"))
    }

    private func moveCard(_ wall: FloorPlanData.Wall) -> some View {
        let total: Double = moveDistance + (dragDistance ?? 0)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(tr("Moving wall \(wall.id)", "تحريك الحائط \(wall.id)"), systemImage: "arrow.left.and.right")
                    .font(.headline)
                Spacer()
                Text(moveText(total))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 6) {
                ForEach([-10, -1, 1, 10], id: \.self) { cm in
                    Button(cm > 0 ? "+\(cm)" : "\(cm)") { applyMove(moveDistance + Double(cm) / 100) }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            Text(tr("cm: − inward, + outward. Or drag on the plan. Joined walls stretch with it.",
                    "بالسنتيمتر: − للداخل و+ للخارج، أو اسحب على المخطط. الحوائط المتصلة تتمدد معه."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button(tr("Type distance", "اكتب المسافة")) {
                    moveInput = ""
                    showMoveInput = true
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(tr("Cancel", "إلغاء")) { cancelMove() }
                    .buttonStyle(.bordered)
                Button(tr("Done", "تم")) { finishMove() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func moveText(_ d: Double) -> String {
        let cm = Int((d * 100).rounded())
        if cm == 0 { return tr("not moved", "بدون تحريك") }
        return cm > 0 ? tr("\(cm) cm outward", "\(cm) سم للخارج") : tr("\(-cm) cm inward", "\(-cm) سم للداخل")
    }

    /// While a wall is moved, dragging on the plan moves it
    private var wallDragHandler: ((Vec2, Vec2, Bool) -> Void)? {
        guard movingWallId != nil else { return nil }
        return { (a: Vec2, b: Vec2, ended: Bool) in dragWall(a, b, ended) }
    }

    /// While a wall is drawn, taps give its start and end; while something is placed or moved, where it goes
    private var planTapHandler: ((Vec2) -> Void)? {
        if addingWall { return { (p: Vec2) in tapNewWall(p) } }
        if placing != nil { return { (p: Vec2) in place(at: p) } }
        return nil
    }

    /// The wall being moved (orange, dashed) or the start of a wall being drawn
    private var wallGuide: PlanGuide? {
        if let id = movingWallId, let wall = plan.wall(id) {
            let drag: Double = dragDistance ?? 0
            let shift: Vec2 = wall.outward * drag
            let a: Vec2 = wall.start + shift
            let b: Vec2 = wall.end + shift
            return PlanGuide(segments: [(a, b)], points: [], label: moveText(moveDistance + drag), labelAt: (a + b) * 0.5)
        }
        if addingWall, let s = wallStart { return PlanGuide(points: [s]) }
        if let wall = selectedWall, let tool = wallTool { return toolGuide(wall, tool) }
        return nil
    }

    /// The ends being lengthened, or the end the wall turns about, with the value beside it
    private func toolGuide(_ wall: FloorPlanData.Wall, _ tool: WallTool) -> PlanGuide? {
        switch tool {
        case .length:
            return PlanGuide(points: [wall.start, wall.end], label: tr("\(Fmt.mm(wall.length)) mm", "\(Fmt.mm(wall.length)) مم"),
                             labelAt: wall.midpoint)
        case .rotate:
            let pivot: WallEnd = WallEdit.end(left: pivotLeft, of: wall)
            let p: Vec2 = pivot == .start ? wall.start : wall.end
            let free: Vec2 = pivot == .start ? wall.end : wall.start
            let skew: Double = WallEdit.skew(wall, in: plan)
            return PlanGuide(points: [p], label: String(format: "%.1f°", skew), labelAt: free)
        case .thickness, .height, .move:
            return nil
        }
    }

    private func startMove(_ wall: FloorPlanData.Wall) {
        addingWall = false
        wallStart = nil
        addingColumn = false
        moveOrigin = snapshot
        moveDistance = 0
        dragDistance = nil
        movingWallId = wall.id
        selectedWallId = nil
    }

    /// Works the move out from the plan as it was when moving started, so steps don't pile up rounding
    private func applyMove(_ distance: Double) {
        guard let id = movingWallId, let origin = moveOrigin else { return }
        switch WallEdit.move(id, by: distance, plan: origin.plan, design: origin.design) {
        case .success(let edited):
            project.plan = edited.plan
            project.design = edited.design
            moveDistance = distance
            persist()
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    private func dragWall(_ start: Vec2, _ current: Vec2, _ ended: Bool) {
        guard let id = movingWallId, let wall = plan.wall(id) else { return }
        let raw: Double = (current - start).dot(wall.outward)
        let delta: Double = (raw * 100).rounded() / 100
        if ended {
            dragDistance = nil
            applyMove(moveDistance + delta)
        } else {
            dragDistance = delta
        }
    }

    private func moveByInput() {
        var digits = ""
        for ch in moveInput {
            if let v = ch.wholeNumberValue {
                digits += String(v)
            } else if ch == "-" || ch == "−" {
                digits += "-"
            } else if ch == "." || ch == "," || ch == "٫" {
                digits += "."
            }
        }
        guard let cm = Double(digits) else {
            toast = ToastMessage(text: tr("Type a number of centimetres", "اكتب عدد السنتيمترات"), isError: true)
            return
        }
        applyMove(cm / 100)
    }

    private func finishMove() {
        guard let id = movingWallId else { return }
        if let origin = moveOrigin, abs(moveDistance) > 1e-6 {
            pushUndo(origin)
            toast = ToastMessage(text: tr("Wall \(id) moved \(moveText(moveDistance))", "تم تحريك الحائط \(id) \(moveText(moveDistance))"))
        }
        movingWallId = nil
        moveOrigin = nil
        moveDistance = 0
        dragDistance = nil
        selectedWallId = id
    }

    private func cancelMove() {
        if let origin = moveOrigin, abs(moveDistance) > 1e-6 {
            project.plan = origin.plan
            project.design = origin.design
            persist()
        }
        let id = movingWallId
        movingWallId = nil
        moveOrigin = nil
        moveDistance = 0
        dragDistance = nil
        selectedWallId = id
    }

    /// Leaving the floor plan keeps a move and stops drawing a wall
    private func leaveWallTools() {
        if movingWallId != nil { finishMove() }
        addingWall = false
        wallStart = nil
    }

    private func toggleAddWall() {
        addingWall.toggle()
        wallStart = nil
        addingColumn = false
        placing = nil
        selectedWallId = nil
        picked = nil
    }

    private func tapNewWall(_ p: Vec2) {
        guard let start = wallStart else {
            wallStart = WallEdit.snapStart(p, in: plan)
            return
        }
        let end: Vec2 = WallEdit.snapEnd(from: start, tapped: p, in: plan)
        switch WallEdit.add(from: start, to: end, thickness: settingsStore.settings.building.wallThickness, plan: plan,
                            design: project.design) {
        case .success(let added):
            pushUndo(snapshot)
            project.plan = added.0.plan
            project.design = added.0.design
            persist()
            addingWall = false
            wallStart = nil
            selectedWallId = added.1
            let length: Double = (end - start).length
            toast = ToastMessage(text: tr("Wall \(added.1) added · \(Fmt.mm(length)) mm", "تمت إضافة الحائط \(added.1) · \(Fmt.mm(length)) مم"))
        case .failure(let error):
            wallStart = nil
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    /// One press of a wall tool. The first change of a series is one Undo step.
    private func performWallOperation(_ op: WallOperation, on id: String) {
        let before = snapshot
        switch WallEdit.perform(op, on: id, plan: project.plan, design: project.design) {
        case .success(let edited):
            guard edited.plan != project.plan || edited.design != project.design else { return }
            if wallSession == nil {
                wallSession = before
                pushUndo(before)
            }
            project.plan = edited.plan
            project.design = edited.design
            persist()
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    /// Puts the wall back as it was before the tool's first change
    private func undoWallSession() {
        guard let s = wallSession else { return }
        if undoStack.last == s { undoStack.removeLast() }
        project.plan = s.plan
        project.design = s.design
        wallSession = nil
        persist()
        toast = ToastMessage(text: tr("Undone", "تم التراجع"))
    }

    private func closeWallCard() {
        selectedWallId = nil
        wallSession = nil
    }

    /// Walls linked to the building settings take its thickness and height (when the project opens and when they change)
    private func followBuilding() {
        let b = settingsStore.settings.building
        guard let edited = WallEdit.followBuilding(thickness: b.wallThickness, height: b.wallHeight,
                                                   plan: project.plan, design: project.design) else { return }
        project.plan = edited.plan
        project.design = edited.design
        persist()
    }

    private func applyWallChange(_ id: String, _ change: WallChange) {
        guard let wall = plan.wall(id) else { return }
        let before = snapshot
        let b = settingsStore.settings.building
        var ops: [WallOperation] = []
        if change.thicknessLinked != wall.followsBuildingThickness {
            ops.append(.linkThickness(change.thicknessLinked, building: b.wallThickness))
        } else if let t = change.thickness, !change.thicknessLinked {
            ops.append(.thickness(t))
        }
        if change.heightLinked != wall.followsBuildingHeight {
            ops.append(.linkHeight(change.heightLinked, building: b.wallHeight))
        } else if let h = change.height, !change.heightLinked {
            ops.append(.height(h))
        }
        if let length = change.length {
            ops.append(.extend(change.movingEnd, by: length - wall.length, followers: change.followers))
        }
        var p = project.plan
        var d = project.design
        for op in ops {
            switch WallEdit.perform(op, on: id, plan: p, design: d) {
            case .success(let edited):
                p = edited.plan
                d = edited.design
            case .failure(let error):
                toast = ToastMessage(text: error.message, isError: true)
                return
            }
        }
        guard p != project.plan || d != project.design else { return }
        pushUndo(before)
        project.plan = p
        project.design = d
        persist()
        selectedWallId = id
        toast = ToastMessage(text: tr("Wall \(id) saved", "تم حفظ الحائط \(id)"))
    }

    private func deleteWall(_ id: String) {
        guard case .success(let removal) = WallEdit.delete(id, plan: project.plan, design: project.design) else { return }
        pushUndo(snapshot)
        project.plan = removal.plan
        project.design = removal.design
        persist()
        selectedWallId = nil
        toast = ToastMessage(text: tr("Wall \(id) deleted · doors and windows: \(removal.openings) · elements: \(removal.items)",
                                      "تم حذف الحائط \(id) · أبواب وشبابيك: \(removal.openings) · عناصر: \(removal.items)"))
    }

    private func renameRoom() {
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard let id = renamingRoomId, !name.isEmpty,
              let i = project.plan.rooms.firstIndex(where: { $0.id == id }) else { return }
        project.plan.rooms[i].name = name
        renamingRoomId = nil
        persist()
    }
}

/// The plan and elements before an edit, for Undo
struct PlanSnapshot: Equatable {
    var plan: FloorPlanData
    var design: TradeDesign
}
