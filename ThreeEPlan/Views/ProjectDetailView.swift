import SwiftUI

struct ProjectDetailView: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var project: Project

    private enum Mode: CaseIterable {
        case model, plan
        var title: String {
            switch self {
            case .model: return String(localized: "3D model")
            case .plan: return String(localized: "Floor plan")
            }
        }
    }
    private enum Tool { case inspect, measure, note }

    @State private var mode: Mode = .model
    @State private var tool: Tool = .inspect
    @State private var showCeiling = false
    @State private var showDimensions = true
    @State private var showPhotos = false
    @State private var showGallery = false
    @State private var viewingPhoto: FloorPlanData.SitePhoto?
    @State private var selectedRoomId: String?
    @State private var selectedWallId: String?
    /// Where the wall was tapped; used as the initial position when adding a door or window
    @State private var selectedWallPoint: Vec2?
    @State private var editingOpening: FloorPlanData.Opening?
    @State private var editingColumn: FloorPlanData.Column?
    @State private var addingColumn = false
    @State private var cleanupMessage: String?
    @State private var confirmRestore = false
    @State private var measureStart: Vec3?
    @State private var editingAnnotation: FloorPlanData.Annotation?
    @State private var showExport = false
    @State private var showElectrical = false
    @State private var electricalEntry: ElectricalEditor.Entry = .drawing
    @State private var showOverview = true

    @State private var showMeasuredAlert = false
    @State private var measuredInput = ""
    @State private var renamingRoomId: String?
    @State private var renameText = ""
    @State private var showRenameProject = false

    init(project: Project) {
        _project = State(initialValue: project)
        if DemoMode.screen != nil { _showOverview = State(initialValue: false) }
        switch DemoMode.screen {
        case "model": _selectedRoomId = State(initialValue: project.plan.rooms.first?.id)
        case "plan", "door": _mode = State(initialValue: .plan)
        default: break
        }
    }

    private var plan: FloorPlanData { project.plan }

    private var viewOptions: ViewOptions {
        ViewOptions(showCeiling: showCeiling, showDimensions: showDimensions,
                    selectedRoomId: selectedRoomId, selectedWallId: selectedWallId, pendingPoint: measureStart,
                    showPhotos: showPhotos, selectedColumnId: editingColumn?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                workspaceTab(EL("Workspace.overview"), icon: "square.grid.2x2", selected: showOverview) { showOverview = true }
                workspaceTab(EL("Workspace.survey"), icon: "ruler", selected: !showOverview) { showOverview = false }
            }.padding(.horizontal).padding(.vertical, 8)
            if showOverview { overview } else { surveyView }
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openElectrical(.drawing) } label: {
                    Image(systemName: "bolt.circle").accessibilityLabel(EL("Electrical design"))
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
                    Button("Export for AI", systemImage: "square.and.arrow.up") { showExport = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(isPresented: $showElectrical) {
            ElectricalEditor(plan: plan, design: project.electrical ?? ElectricalDesign(), entry: electricalEntry) { design in
                var updated = project
                updated.electrical = design
                updated.updatedAt = Date()
                try store.saveChecked(updated)
                project = updated
            }
        }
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
                          onSave: saveOpening, onDelete: { deleteOpening(o.id) })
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
            ExportSheet(project: project)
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
            if screen == "export" { showExport = true }
            if screen == "door" { editingOpening = plan.opening("D2") ?? plan.openings.first }
        }
        .onChange(of: tool) { _, _ in
            measureStart = nil
            selectedWallId = nil
        }
    }

    private var surveyView: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            roomChips

            ZStack(alignment: .bottom) {
                switch mode {
                case .model:
                    ModelViewer(plan: plan, options: viewOptions, onTap: handleHit)
                case .plan:
                    FloorPlanView(plan: plan, highlightRoomId: selectedRoomId, selectedOpeningId: editingOpening?.id,
                                  selectedWallId: selectedWallId, selectedColumnId: editingColumn?.id, onTap: handlePlanHit)
                }
                VStack(spacing: 8) {
                    if let hint { hintBubble(hint) }
                    if let wall = selectedWall { wallCard(wall) }
                }
                .padding()
            }

            if mode == .model { toolBar } else { planBar }
        }
    }

    private var overview: some View {
        let design = project.electrical ?? ElectricalDesign()
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    metric(EL("Workspace.rooms"), value: String(plan.rooms.count), icon: "square.split.2x2")
                    metric(EL("Workspace.area"), value: Fmt.area(plan.totalArea) + " m²", icon: "ruler")
                    metric(EL("Workspace.photos"), value: String(project.photoCount), icon: "camera")
                }
                Text(EL("Workspace.workflow")).font(.headline)
                workflowRow(EL("Workspace.survey"), detail: EL("Workspace.survey.help"), icon: "cube.transparent", color: .blue) { showOverview = false }
                workflowRow(EL("Workspace.electricity"), detail: EL("Workspace.electricity.help"), icon: "bolt.circle", color: .orange) { openElectrical(.drawing) }
                HStack(spacing: 8) {
                    metric(EL("Workspace.points"), value: String(design.points.count), icon: "mappin.circle")
                    metric(EL("Workspace.routes"), value: String(design.routes.count), icon: "point.topleft.down.to.point.bottomright.curvepath")
                    metric(EL("Workspace.conduit"), value: String(format: "%.1f m", design.totalPipeMeters), icon: "ruler")
                }
                if design.routes.contains(where: { design.warning($0) }) {
                    Label(EL("Workspace.review"), systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                workflowRow(EL("Workspace.quantities"), detail: EL("Workspace.quantities.help"), icon: "list.bullet.rectangle", color: .teal) { openElectrical(.quantities) }
                workflowRow(EL("Workspace.photos"), detail: EL("Workspace.photos.help"), icon: "photo.on.rectangle", color: .indigo) { showGallery = true }
                workflowRow(EL("Workspace.export"), detail: EL("Workspace.export.help"), icon: "square.and.arrow.up", color: .blue) { showExport = true }
            }.padding()
        }.background(Color(.systemGroupedBackground))
    }

    private func openElectrical(_ entry: ElectricalEditor.Entry) {
        electricalEntry = entry
        showElectrical = true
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
            Menu {
                Toggle("Dimension labels", isOn: $showDimensions)
                Toggle("Ceiling", isOn: $showCeiling)
                Toggle("Photo positions (\(plan.sitePhotos.count))", isOn: $showPhotos)
            } label: {
                toolLabel("Layers", "square.3.layers.3d", active: false)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    /// Bottom of the floor plan: add a column
    private var planBar: some View {
        HStack {
            Button {
                addingColumn.toggle()
                selectedWallId = nil
            } label: {
                toolLabel("Add column", "square.dashed.inset.filled", active: addingColumn)
            }
            .frame(maxWidth: .infinity)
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
        if mode == .plan {
            if addingColumn { return String(localized: "Tap to place a column; near a wall it snaps to the wall") }
            return selectedWallId == nil ? String(localized: "Tap a door, window or column to edit it; tap a wall to add a door or window") : nil
        }
        switch tool {
        case .inspect: return selectedWallId == nil ? String(localized: "Tap a wall for its size or to add a measured value; tap a blue pin to see a note. Units: mm") : nil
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
        let openings = plan.openings(on: wall.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Wall \(wall.id)").font(.headline)
                Text(rooms).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button {
                    selectedWallId = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            Text("Scanned length \(Fmt.mm(wall.length)) · Height \(Fmt.mm(wall.height))") + Text(wall.isCurved ? String(localized: " · curved wall (approx.)") : "")
                .font(.subheadline)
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
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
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
        if case .column(let id, _) = hit {
            editingColumn = plan.columns.first { $0.id == id }
            return
        }
        switch tool {
        case .inspect:
            if case .wall(let id, let p) = hit {
                selectedWallPoint = p.xy
                selectedWallId = selectedWallId == id ? nil : id
            } else {
                selectedWallId = nil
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
        case .floor:
            selectedWallId = nil
        case .opening(let id):
            editingOpening = plan.opening(id)
        case .wall(let id, let p):
            selectedWallPoint = p
            selectedWallId = selectedWallId == id ? nil : id
        case .nothing:
            selectedWallId = nil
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
        if let i = project.plan.columns.firstIndex(where: { $0.id == c.id }) {
            project.plan.columns[i] = c
        } else {
            project.plan.columns.append(c)
        }
        persist()
    }

    private func deleteColumn(_ id: String) {
        project.plan.columns.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Wall cleanup

    private var cleanupBackupURL: URL {
        store.directory(for: project.id).appendingPathComponent("plan_before_cleanup.json")
    }

    private var hasCleanupBackup: Bool { FileManager.default.fileExists(atPath: cleanupBackupURL.path) }

    private func cleanupWalls() {
        // Back up only the state before the first cleanup
        if !hasCleanupBackup, let data = try? JSONCoding.encoder.encode(project.plan) {
            try? data.write(to: cleanupBackupURL, options: .atomic)
        }
        let r = WallCleanup.run(&project.plan)
        persist()
        cleanupMessage = String(localized: "Straightened: \(r.snapped) · merged: \(r.merged) · noise removed: \(r.removed) · columns found: \(r.pilasters + r.freestanding).")
    }

    private func restoreWalls() {
        guard let data = try? Data(contentsOf: cleanupBackupURL),
              let original = try? JSONCoding.decoder.decode(FloorPlanData.self, from: data) else { return }
        project.plan = original
        try? FileManager.default.removeItem(at: cleanupBackupURL)
        persist()
    }

    private func saveOpening(_ o: FloorPlanData.Opening) {
        if let i = project.plan.openings.firstIndex(where: { $0.id == o.id }) {
            project.plan.openings[i] = o
        } else {
            project.plan.openings.append(o)
        }
        persist()
    }

    private func deleteOpening(_ id: String) {
        project.plan.openings.removeAll { $0.id == id }
        persist()
    }

    private func point(of hit: ViewerHit) -> Vec3? {
        switch hit {
        case .wall(_, let p), .surface(let p): return p
        default: return nil
        }
    }

    // MARK: - Saving

    private func persist() {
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

    private func renameRoom() {
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard let id = renamingRoomId, !name.isEmpty,
              let i = project.plan.rooms.firstIndex(where: { $0.id == id }) else { return }
        project.plan.rooms[i].name = name
        renamingRoomId = nil
        persist()
    }
}
