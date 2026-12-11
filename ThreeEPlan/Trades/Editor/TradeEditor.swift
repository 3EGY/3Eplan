import SwiftUI

/// One editor for every trade: choose the trade, pick an element and tap the plan.
/// Rules (standard heights, door rule, socket beside a switch) run on every proposed element.
/// Every change is saved straight away and can be undone.
struct TradeEditor: View {
    let plan: FloorPlanData
    let onSave: (TradeDesign) throws -> Void
    /// Opens the live camera to place elements on the real walls (nil when unavailable)
    var onCamera: (() -> Void)? = nil
    /// The project as saved (name, creation date) and its folder, for the export center
    var project: Project? = nil
    var projectDir: URL? = nil

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var design: TradeDesign
    @State private var trade: Trade
    @State private var typeId: String
    @State private var status: ItemStatus = .proposed
    @State private var mode: Mode = .add
    @State private var history: [TradeDesign] = []
    @State private var redoStack: [TradeDesign] = []
    @State private var restoring = false
    @State private var layers = Set(SystemLayer.allCases)
    @State private var selectedId: UUID?
    @State private var movingId: UUID?
    @State private var copyingId: UUID?
    @State private var routeLayer: SystemLayer = .power
    @State private var routeStart: UUID?
    @State private var waypoints: [Vec2] = []
    @State private var orthogonal = false
    @State private var gridMM = 0
    @State private var pending: PendingPlacement?
    @State private var toast: ToastMessage?
    @State private var editingItem: PlanItem?
    @State private var editingRoute: TradeRoute?
    @State private var finishRoom: FloorPlanData.Room?
    @State private var elevationWall: FloorPlanData.Wall?
    @State private var showPicker = false
    @State private var showTakeoff = false
    @State private var showSettings = false
    @State private var showLights = false
    @State private var showExport = false
    @State private var showRuns = false
    @State private var confirmDelete = false

    enum Mode: String, CaseIterable, Identifiable {
        case select, add, wall, route
        var id: String { rawValue }
        var title: String {
            switch self {
            case .select: return tr("Select", "تحديد")
            case .add: return tr("Add", "إضافة")
            case .wall: return tr("Wall view", "واجهة حائط")
            case .route: return tr("Runs", "تمديدات")
            }
        }
        var icon: String {
            switch self {
            case .select: return "hand.point.up.left"
            case .add: return "plus.circle.fill"
            case .wall: return "rectangle.split.3x1"
            case .route: return "point.topleft.down.to.point.bottomright.curvepath"
            }
        }
    }

    init(plan: FloorPlanData, design: TradeDesign, trade: Trade = .electrical, project: Project? = nil, projectDir: URL? = nil,
         onCamera: (() -> Void)? = nil, onSave: @escaping (TradeDesign) throws -> Void) {
        self.plan = plan
        self.onSave = onSave
        self.onCamera = onCamera
        self.project = project
        self.projectDir = projectDir
        _design = State(initialValue: design)
        _trade = State(initialValue: trade)
        _typeId = State(initialValue: Catalog.items(for: trade.placesItems ? trade : .electrical).first?.id ?? "el.so1")
    }

    private var settings: TradeSettings { settingsStore.settings }
    private var gridStep: Double { Double(gridMM) / 1000 }
    private var selected: PlanItem? { selectedId.flatMap { design.item($0) } }
    private var routable: [SystemLayer] { SystemLayer.routable(for: trade) }
    private var modes: [Mode] { routable.isEmpty ? [.select, .add, .wall] : Mode.allCases }
    private var draftPath: [Vec2] {
        guard let id = routeStart, let a = design.item(id) else { return [] }
        return PlanGeometry.path([a.position.xy] + waypoints, orthogonal: orthogonal)
    }
    private var counts: [Trade: Int] {
        Dictionary(uniqueKeysWithValues: Trade.allCases.map { t in
            (t, t == .finishes ? design.finishes.count : design.items(for: t).count)
        })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TradeBar(selection: $trade, counts: counts, compact: true).padding(.vertical, 6)
                if trade.placesItems { toolHeader } else { finishesHeader }
                TradeCanvas(plan: plan, design: design, focus: trade, layers: layers, selectedId: selectedId ?? movingId ?? copyingId,
                            draft: draftPath, draftLayer: routeLayer, gridStep: gridStep, onTap: handleTap)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        if let item = selected, movingId == nil, copyingId == nil {
                            ItemInspectorCard(item: item, plan: plan,
                                              onEdit: { editingItem = item },
                                              onMove: { movingId = item.id; toast = ToastMessage(text: tr("Tap the new position", "اضغط على المكان الجديد")) },
                                              onRotate: item.catalog.mount == .floor ? { rotate(item) } : nil,
                                              onWall: wallAction(for: item),
                                              onDelete: { confirmDelete = true },
                                              onClose: { selectedId = nil },
                                              onCopy: { startCopy(item) },
                                              design: design,
                                              onRun: { editingRoute = $0 },
                                              onDesign: { design = $0 })
                                .padding(10)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .toast($toast)
                statusStrip
                bottomBar
            }
            .navigationTitle(tr("Trades", "التخصصات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .placementDialogs(pending: $pending, plan: plan, design: design, settings: settings, place: place)
            .onChange(of: design) { old, new in
                if restoring { restoring = false } else {
                    history.append(old)
                    if history.count > 80 { history.removeFirst() }
                    redoStack.removeAll()
                }
                persist(new)
            }
            .onChange(of: trade) { _, t in
                clearTransient()
                if let first = Catalog.items(for: t).first, Catalog.item(typeId).trade != t { typeId = first.id }
                if let layer = SystemLayer.routable(for: t).first { routeLayer = layer }
                if !modes.contains(mode) { mode = .add }
            }
            .onChange(of: mode) { _, _ in copyingId = nil; clearTransient() }
            .sheet(item: $editingItem) { item in
                ItemForm(plan: plan, design: design, settings: settings, item: item,
                         onSave: { value, links in update(value, in: links); editingItem = nil },
                         onDelete: { delete(item.id); editingItem = nil })
            }
            .sheet(isPresented: $showRuns) {
                RunsListView(design: $design, plan: plan, trade: trade, settings: settings,
                             onDrawManual: { mode = .route; clearRoute() })
            }
            .sheet(item: $editingRoute) { route in
                RouteForm(design: design, route: route,
                          onSave: { value in design.put(value); editingRoute = nil; clearRoute() },
                          onDelete: design.routes.contains { $0.id == route.id } ? {
                              design.routes.removeAll { $0.id == route.id }; editingRoute = nil
                          } : nil)
            }
            .sheet(item: $finishRoom) { room in
                RoomFinishForm(plan: plan, room: room, finish: design.finish(for: room.id), settings: settings,
                               onSave: { f in design.put(f); finishRoom = nil; toast = ToastMessage(text: tr("Finishes saved for \(room.name)", "تم حفظ تشطيبات \(room.name)")) },
                               onApplyAll: { f in
                                   var d = design
                                   for r in plan.rooms { var copy = f; copy.roomId = r.id; d.put(copy) }
                                   design = d; finishRoom = nil
                                   toast = ToastMessage(text: tr("Applied to all rooms", "تم التطبيق على كل الغرف"))
                               })
            }
            .sheet(isPresented: $showPicker) {
                ItemPickerSheet(trade: $trade, status: $status) { id in typeId = id; mode = .add; showPicker = false }
            }
            .sheet(isPresented: $showLights) {
                LightLayoutSheet(plan: plan) { roomId, type, rows, columns in addLights(roomId: roomId, typeId: type, rows: rows, columns: columns) }
            }
            .sheet(isPresented: $showTakeoff) {
                TakeoffView(plan: plan, design: design, initialTrade: trade)
            }
            .sheet(isPresented: $showSettings, onDismiss: syncLimits) { TradeSettingsView(initialTrade: trade) }
            .onAppear(perform: syncLimits)
            .onAppear(perform: showDemo)
            .sheet(isPresented: $showExport) { ExportSheet(project: exportProject, projectDir: projectDir) }
            .fullScreenCover(item: $elevationWall) { wall in
                WallElevationEditor(plan: plan, design: $design, startWall: wall, trade: $trade, typeId: $typeId, status: $status)
                    .environmentObject(settingsStore)
            }
            .confirmationDialog(tr("Delete this element?", "حذف هذا العنصر؟"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) { if let id = selectedId { delete(id) } }
            } message: {
                Text(tr("Routes connected to it are removed too.", "سيتم حذف المسارات المتصلة به أيضًا."))
            }
        }
    }

    // MARK: - Header

    @ViewBuilder private var toolHeader: some View {
        VStack(spacing: 6) {
            if let id = movingId, let item = design.item(id) {
                HStack {
                    Label(tr("Moving \(item.code): tap the new position", "نقل \(item.code): اضغط على المكان الجديد"), systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.subheadline)
                    Spacer()
                    Button(tr("Cancel", "إلغاء")) { movingId = nil }
                }.padding(.horizontal)
            } else if let id = copyingId, let item = design.item(id) {
                copyHeader(item)
            } else {
                switch mode {
                case .add:
                    HStack(spacing: 8) {
                        StatusPicker(status: $status).frame(maxWidth: 220)
                        Spacer(minLength: 0)
                        Button { showPicker = true } label: { Label(tr("All", "الكل"), systemImage: "square.grid.2x2") }
                            .buttonStyle(.bordered).font(.caption)
                    }.padding(.horizontal)
                    ItemPalette(trade: trade, selection: $typeId)
                case .route:
                    HStack {
                        Picker(tr("Network", "الشبكة"), selection: $routeLayer) {
                            ForEach(routable) { Text($0.title).tag($0) }
                        }.pickerStyle(.menu).disabled(routeStart != nil)
                        Toggle(isOn: $orthogonal) { Label("90°", systemImage: "angle") }.toggleStyle(.button).font(.caption)
                        Spacer()
                        if routeStart != nil {
                            Button { if !waypoints.isEmpty { waypoints.removeLast() } else { clearRoute() } } label: { Image(systemName: "delete.left") }
                            Button(tr("Clear", "مسح")) { clearRoute() }.font(.caption)
                        } else {
                            Button { autoRoute() } label: { Label(tr("Auto", "تلقائي"), systemImage: "wand.and.stars") }
                                .buttonStyle(.borderedProminent).font(.caption)
                            Button { showRuns = true } label: { Label(tr("List", "القائمة"), systemImage: "list.bullet") }
                                .buttonStyle(.bordered).font(.caption)
                        }
                    }.padding(.horizontal)
                case .select, .wall:
                    EmptyView()
                }
            }
            Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
        }.padding(.bottom, 6)
    }

    private var finishesHeader: some View {
        VStack(spacing: 4) {
            Label(tr("Tap a room to choose its wall, ceiling and floor finishes", "اضغط على أي غرفة لاختيار تشطيب الحوائط والسقف والأرضية"),
                  systemImage: "hand.tap").font(.subheadline)
            Text(tr("\(design.finishes.count) of \(plan.rooms.count) rooms done", "تم تحديد \(design.finishes.count) من \(plan.rooms.count) غرف"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.bottom, 6)
    }

    private var hint: String {
        switch mode {
        case .select: return tr("Tap an element to edit, move or delete it", "اضغط على عنصر لتعديله أو نقله أو حذفه")
        case .add:
            let item = Catalog.item(typeId)
            switch item.mount {
            case .wall: return tr("Tap near a wall: \(item.title) is placed with the standard height and rules",
                                  "اضغط بجوار الحائط: يوضع \(item.title) بالارتفاع القياسي والقواعد تلقائيًا")
            case .ceiling: return tr("Tap inside a room to place \(item.title) on the ceiling", "اضغط داخل الغرفة لوضع \(item.title) في السقف")
            case .floor: return tr("Tap inside a room to place \(item.title)", "اضغط داخل الغرفة لوضع \(item.title)")
            }
        case .wall: return tr("Tap a wall to open it as seen from inside the room", "اضغط على حائط لفتحه كما تراه من داخل الغرفة")
        case .route:
            return routeStart == nil ? tr("Tap the start element (panel, tank or point)", "اضغط على عنصر البداية (لوحة أو خزان أو نقطة)")
                : tr("Tap bends, then the end element", "اضغط على نقاط الانحناء ثم عنصر النهاية")
        }
    }

    // MARK: - Bottom

    private var statusStrip: some View {
        HStack(spacing: 10) {
            let items = design.items(for: trade)
            if trade.placesItems {
                Label("\(items.filter { $0.status == .existing }.count)", systemImage: ItemStatus.existing.icon)
                    .accessibilityLabel(tr("Existing", "قائم"))
                Label("\(items.filter { $0.status == .proposed }.count)", systemImage: ItemStatus.proposed.icon)
                    .accessibilityLabel(tr("Proposed", "مقترح"))
            }
            if !routable.isEmpty {
                Label(Units.meters(design.pipeMeters(trade: trade), digits: 1) + " " + tr("m", "م"), systemImage: "ruler")
            }
            Spacer(minLength: 4)
            Label(tr("Saved", "محفوظ تلقائيًا"), systemImage: "checkmark.icloud").foregroundStyle(.secondary)
        }
        .font(.caption.monospacedDigit())
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            if trade.placesItems {
                HStack(spacing: 4) {
                    ForEach(modes) { m in
                        Button { mode = m } label: {
                            VStack(spacing: 3) {
                                Image(systemName: m.icon).font(.title3)
                                Text(m.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(mode == m ? trade.color : Color.primary)
                            .background(mode == m ? trade.color.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                Button { showTakeoff = true } label: { Label(tr("Quantities", "الحصر"), systemImage: "list.bullet.rectangle") }
                Spacer(minLength: 0)
                if let onCamera, trade.placesItems {
                    Button { onCamera() } label: { Label(tr("Camera", "بالكاميرا"), systemImage: "camera.viewfinder") }
                    Spacer(minLength: 0)
                }
                Menu {
                    if trade == .electrical {
                        Button { showLights = true } label: { Label(tr("Lighting layout", "توزيع الإنارة"), systemImage: "light.recessed") }
                    }
                    Menu {
                        ForEach(SystemLayer.allCases.filter { $0 != .none }) { layer in
                            Toggle(layer.title, isOn: Binding(get: { layers.contains(layer) },
                                                              set: { if $0 { layers.insert(layer) } else { layers.remove(layer) } }))
                        }
                    } label: { Label(tr("Layers", "الطبقات"), systemImage: "square.3.layers.3d") }
                    Picker(selection: $gridMM) {
                        Text(tr("Snap off", "بدون شبكة")).tag(0)
                        ForEach([50, 100, 250, 500], id: \.self) { mm in Text("\(mm / 10) " + tr("cm", "سم")).tag(mm) }
                    } label: { Label(tr("Grid", "الشبكة"), systemImage: "grid") }
                    Button { showSettings = true } label: { Label(tr("Settings", "الإعدادات"), systemImage: "slider.horizontal.3") }
                    Button { showExport = true } label: { Label(tr("Export center", "مركز التصدير"), systemImage: "square.and.arrow.up") }
                } label: { Label(tr("More", "المزيد"), systemImage: "ellipsis.circle") }
            }
            .font(.subheadline)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("Done", "تم")) { persist(design); dismiss() }.fontWeight(.semibold)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(history.isEmpty).accessibilityLabel(tr("Undo", "تراجع"))
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(redoStack.isEmpty).accessibilityLabel(tr("Redo", "إعادة"))
        }
    }

    // MARK: - Tap handling

    private func handleTap(_ p: Vec2, _ tolerance: Double) {
        if let id = movingId, let item = design.item(id) { move(item, to: p, tolerance: tolerance); return }
        if let id = copyingId, let item = design.item(id) { paste(item, at: p, tolerance: tolerance); return }
        guard trade.placesItems else {
            if let room = plan.rooms.first(where: { Geo.pointInPolygon(p, $0.floorPolygon) }) { finishRoom = room }
            else { toast = ToastMessage(text: tr("Tap inside a room", "اضغط داخل إحدى الغرف"), isError: true) }
            return
        }
        switch mode {
        case .select:
            if let hit = hitItem(p, tolerance: tolerance) { withAnimation { selectedId = hit.id }; return }
            if let route = hitRoute(p, tolerance: tolerance) { editingRoute = route; return }
            withAnimation { selectedId = nil }
        case .add:
            addItem(at: p, tolerance: tolerance)
        case .wall:
            if let w = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: max(tolerance * 2, 0.35)) { elevationWall = w }
            else { toast = ToastMessage(text: tr("Tap on a wall", "اضغط على أحد الحوائط"), isError: true) }
        case .route:
            routeTap(p, tolerance: tolerance)
        }
    }

    private func hitItem(_ p: Vec2, tolerance: Double) -> PlanItem? {
        let visible = design.items(for: trade).filter { $0.layer == .none || layers.contains($0.layer) }
        if let point = visible.filter({ $0.catalog.mount != .floor && ($0.position.xy - p).length <= tolerance })
            .min(by: { ($0.position.xy - p).length < ($1.position.xy - p).length }) { return point }
        return visible.filter { $0.catalog.mount == .floor }.first { item in
            let a = -item.rotation * .pi / 180
            let d = p - item.position.xy
            let local = Vec2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a))
            let s = item.resolvedSize
            return abs(local.x) <= s.x / 2 + tolerance / 2 && abs(local.y) <= s.y / 2 + tolerance / 2
        }
    }

    private func hitRoute(_ p: Vec2, tolerance: Double) -> TradeRoute? {
        design.routes.filter { layers.contains($0.layer) && $0.layer.trade == trade }.compactMap { r -> (TradeRoute, Double)? in
            let path = r.horizontalPath(in: design)
            guard let d = zip(path, path.dropFirst()).map({ Geo.distance(p, segment: $0.0, $0.1) }).min(), d <= tolerance else { return nil }
            return (r, d)
        }.min { $0.1 < $1.1 }?.0
    }

    private func snapped(_ p: Vec2) -> Vec2 { PlanGeometry.clamp(PlanGeometry.grid(p, step: gridStep), bounds: plan.bounds) }

    private func inside(_ p: Vec2) -> Bool { plan.rooms.contains { Geo.pointInPolygon(p, $0.floorPolygon) } }

    private func addItem(at p: Vec2, tolerance: Double) {
        let item = Catalog.item(typeId)
        guard item.trade == trade else { showPicker = true; return }
        switch item.mount {
        case .wall:
            guard let wall = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: max(tolerance * 3, 0.6)) else {
                toast = ToastMessage(text: tr("Tap close to a wall", "اضغط قريبًا من الحائط"), isError: true); return
            }
            var x = PlacementEngine.offset(of: p, on: wall)
            if gridStep > 0 { x = (x / gridStep).rounded() * gridStep }
            let (draft, question) = PlacementEngine.begin(typeId: item.id, status: status, wall: wall, tapOffset: x, tapHeight: nil,
                                                          design: design, plan: plan, settings: settings, source: "plan")
            if let question { pending = PendingPlacement(draft: draft, question: question) } else { place(draft) }
        case .ceiling, .floor:
            guard inside(p) || plan.rooms.isEmpty else {
                toast = ToastMessage(text: tr("Tap inside a room", "اضغط داخل إحدى الغرف"), isError: true); return
            }
            let element = PlacementEngine.makeFreeItem(typeId: item.id, status: status, at: snapped(p), design: design, plan: plan)
            design.put(element)
            withAnimation { selectedId = element.id }
            toast = ToastMessage(text: PlacementText.added(element, notes: []))
        }
    }

    private func place(_ draft: PlacementDraft) {
        switch PlacementEngine.finalize(draft, design: design, plan: plan, settings: settings) {
        case .success(let element):
            var d = design
            PlacementEngine.commit(element, into: &d, partner: draft.groupWith)
            design = d
            withAnimation { selectedId = element.id }
            toast = ToastMessage(text: PlacementText.added(element, notes: draft.notes))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    private func move(_ item: PlanItem, to p: Vec2, tolerance: Double) {
        var moved = item
        if item.catalog.mount == .wall {
            guard let wall = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: max(tolerance * 3, 0.6)) else {
                toast = ToastMessage(text: tr("Tap close to a wall", "اضغط قريبًا من الحائط"), isError: true); return
            }
            let half = item.catalog.size.x / 2
            var x = PlacementEngine.offset(of: p, on: wall)
            if gridStep > 0 { x = (x / gridStep).rounded() * gridStep }
            x = PlacementEngine.clampOffset(x, wall: wall, halfWidth: half)
            let z = min(item.position.z, wall.height)
            if item.status == .proposed, settings.electrical.avoidOpenings,
               let o = PlacementEngine.opening(containing: x, height: z, halfWidth: half, wall: wall, plan: plan) {
                toast = ToastMessage(text: PlacementError.insideOpening(o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب")).message, isError: true)
                return
            }
            let xy = PlacementEngine.point(on: wall, offset: x)
            moved.position = Vec3(xy.x, xy.y, z)
            moved.wallId = wall.id
            moved.roomId = PlacementEngine.roomId(for: wall)
        } else {
            let xy = snapped(p)
            moved.position.x = xy.x
            moved.position.y = xy.y
            if item.catalog.mount == .ceiling { moved.position.z = PlacementEngine.ceilingHeight(at: xy, plan: plan) }
            moved.roomId = PlacementEngine.roomId(at: xy, plan: plan)
        }
        moved.groupId = nil
        update(moved)
        movingId = nil
        selectedId = moved.id
        toast = ToastMessage(text: tr("\(moved.code) moved", "تم نقل \(moved.code)"))
    }

    // MARK: - Copying

    private func copyHeader(_ item: PlanItem) -> some View {
        let count = PlacementEngine.plate(of: item, in: design).count
        let whereText = item.catalog.mount == .wall ? tr("on any wall", "على أي حائط") : tr("inside any room", "داخل أي غرفة")
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(tr("Copy \(item.code): tap \(whereText) for each copy", "نسخ \(item.code): اضغط \(whereText) لكل نسخة"),
                      systemImage: "doc.on.doc")
                    .font(.subheadline)
                Spacer()
                Button(tr("Done", "تم")) { copyingId = nil }.buttonStyle(.borderedProminent)
            }
            if count > 1 {
                Text(tr("The whole plate is copied (\(count) elements), same heights and order",
                        "يتم نسخ الوش كاملًا (\(count) عناصر) بنفس الارتفاعات والترتيب"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal)
    }

    private func startCopy(_ item: PlanItem) {
        movingId = nil
        withAnimation { selectedId = nil; copyingId = item.id }
        toast = ToastMessage(text: tr("Tap where the copy goes. Repeat for more copies, then tap Done.",
                                      "اضغط مكان النسخة. كرر لعمل نسخ أكثر ثم اضغط تم."))
    }

    /// One copy of the element (and its plate) at the tapped point; each copy is one undo step.
    private func paste(_ item: PlanItem, at p: Vec2, tolerance: Double) {
        let target: CopyTarget
        if item.catalog.mount == .wall {
            guard let wall = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: max(tolerance * 3, 0.6)) else {
                toast = ToastMessage(text: tr("Tap close to a wall", "اضغط قريبًا من الحائط"), isError: true); return
            }
            var x = PlacementEngine.offset(of: p, on: wall)
            if gridStep > 0 { x = (x / gridStep).rounded() * gridStep }
            target = .wall(wall.id, at: x)
        } else {
            guard inside(p) || plan.rooms.isEmpty else {
                toast = ToastMessage(text: tr("Tap inside a room", "اضغط داخل إحدى الغرف"), isError: true); return
            }
            target = .point(snapped(p))
        }
        var d = design
        switch PlacementEngine.copy(item.id, to: target, design: &d, plan: plan, settings: settings) {
        case .success(let made):
            design = d
            let codes = made.map(\.code).joined(separator: " + ")
            toast = ToastMessage(text: tr("Copied: \(codes)", "تم النسخ: \(codes)"))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    private func wallAction(for item: PlanItem) -> (() -> Void)? {
        guard let id = item.wallId, let wall = plan.wall(id) else { return nil }
        return { elevationWall = wall }
    }

    private func rotate(_ item: PlanItem) {
        var r = item
        r.rotation = (item.rotation + 90).truncatingRemainder(dividingBy: 360)
        update(r)
    }

    /// Replaces an element and keeps plate groups consistent.
    private func update(_ item: PlanItem, in base: TradeDesign? = nil) {
        var d = base ?? design
        d.put(item)
        TradeEditor.normalizeGroups(&d)
        design = d
    }

    private func delete(_ id: UUID) {
        let code = design.item(id)?.code ?? ""
        design.removeItem(id)
        selectedId = nil
        toast = ToastMessage(text: tr("\(code) deleted", "تم حذف \(code)"))
    }

    static func normalizeGroups(_ d: inout TradeDesign) {
        let counts = Dictionary(grouping: d.items.compactMap(\.groupId), by: { $0 }).mapValues(\.count)
        for i in d.items.indices where d.items[i].groupId.map({ (counts[$0] ?? 0) < 2 }) == true { d.items[i].groupId = nil }
    }

    private func routeTap(_ p: Vec2, tolerance: Double) {
        let nearest = design.items(for: trade).filter { $0.catalog.mount != .floor || $0.catalog.isSource || $0.layer != .none }
            .filter { ($0.position.xy - p).length <= max(tolerance, 0.25) }
            .min { ($0.position.xy - p).length < ($1.position.xy - p).length }
        if let nearest {
            if let start = routeStart, let a = design.item(start) {
                guard design.canConnect(a, nearest, layer: routeLayer) else {
                    toast = ToastMessage(text: tr("Choose an element of the same network", "اختر عنصرًا من نفس الشبكة"), isError: true); return
                }
                let plumbing = trade == .plumbing
                editingRoute = TradeRoute(code: design.newRouteCode(for: routeLayer), layer: routeLayer, startId: a.id, endId: nearest.id,
                                          waypoints: PlanGeometry.waypoints(start: a.position.xy, vertices: waypoints, end: nearest.position.xy, orthogonal: orthogonal),
                                          elevation: plumbing ? settings.plumbing.pipeElevation : max(0, plan.maxHeight - 0.15),
                                          diameterMM: plumbing ? settings.plumbing.defaultPipeDiameter : settings.wiring.conduit(.manual),
                                          kind: .manual, conductors: plumbing ? [] : settings.wiring.conductors(.manual))
            } else {
                guard nearest.layer == routeLayer || (nearest.catalog.isSource && nearest.trade == routeLayer.trade) else {
                    toast = ToastMessage(text: tr("Choose an element of the selected network", "اختر عنصرًا من الشبكة المحددة"), isError: true); return
                }
                routeStart = nearest.id
            }
        } else if routeStart != nil {
            waypoints.append(snapped(p))
        } else {
            toast = ToastMessage(text: tr("Tap an element first", "اضغط على عنصر أولًا"), isError: true)
        }
    }

    /// Lays this trade's runs: switch to lights, room box to the panel, IT outlets to the IT box, water and drains
    private func autoRoute() {
        let out = RoutePlanner.run(plan, design: design, trade: trade, settings: settings.wiring)
        design = out.design
        layers.formUnion(SystemLayer.routable(for: trade))
        toast = ToastMessage(text: RunsListView.outcomeText(out), isError: out.made == 0)
    }

    private func addLights(roomId: String, typeId: String, rows: Int, columns: Int) {
        guard let room = plan.room(roomId) else { return }
        let points = PlacementEngine.lightGrid(room: room, rows: rows, columns: columns, angle: WallCleanup.dominantAngle(plan.walls))
        var d = design
        for p in points {
            d.put(PlacementEngine.makeFreeItem(typeId: typeId, status: .proposed, at: p, design: d, plan: plan, source: "layout"))
        }
        design = d
        showLights = false
        toast = ToastMessage(text: tr("\(points.count) lights added to \(room.name)", "تمت إضافة \(points.count) نقطة إنارة في \(room.name)"))
    }

    // MARK: - History and saving

    /// Route review limits live in the shared settings; the design keeps a copy for its warnings.
    private func syncLimits() {
        let s = settingsStore.settings
        guard design.maxRunMeters != s.maxRunMeters || design.maxBends != s.maxBends else { return }
        restoring = true
        design.maxRunMeters = s.maxRunMeters
        design.maxBends = s.maxBends
    }

    /// For pictures of the editor: a switch chosen, its runs laid
    private func showDemo() {
        guard DemoMode.screen == "linkcard" else { return }
        design = RoutePlanner.run(plan, design: design, trade: .electrical, settings: settings.wiring).design
        mode = .select
        selectedId = design.items.first { $0.gangCount > 1 }?.id
    }

    private func persist(_ value: TradeDesign) {
        do { try onSave(value) }
        catch { toast = ToastMessage(text: tr("Could not save: ", "تعذّر الحفظ: ") + error.localizedDescription, isError: true) }
    }

    private func undo() {
        guard let previous = history.popLast() else { return }
        redoStack.append(design)
        restoring = true
        design = previous
        clearTransient()
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        history.append(design)
        restoring = true
        design = next
        clearTransient()
    }

    private func clearRoute() { routeStart = nil; waypoints = [] }

    private func clearTransient() {
        clearRoute()
        movingId = nil
        // Copying survives undo and redo while its element is still there
        if let id = copyingId, design.item(id)?.trade != trade { copyingId = nil }
        if let id = selectedId, design.item(id)?.trade != trade { selectedId = nil }
    }

    /// The project with the design as it is now in the editor
    private var exportProject: Project {
        var p = project ?? Project(id: UUID(), name: plan.meta.projectName, createdAt: plan.meta.createdAt, updatedAt: Date(), plan: plan)
        p.plan = plan
        p.design = design
        return p
    }
}

/// Card shown above the plan for the selected element.
struct ItemInspectorCard: View {
    let item: PlanItem
    let plan: FloorPlanData
    let onEdit: () -> Void
    let onMove: () -> Void
    let onRotate: (() -> Void)?
    let onWall: (() -> Void)?
    let onDelete: () -> Void
    let onClose: () -> Void
    var onCopy: (() -> Void)? = nil
    /// The design, to list the runs joined to the element and their wires
    var design: TradeDesign? = nil
    var onRun: ((TradeRoute) -> Void)? = nil
    /// Lamps and switches were given to one another
    var onDesign: ((TradeDesign) -> Void)? = nil

    private var detail: String {
        var parts: [String] = []
        if let room = item.roomId.flatMap({ plan.room($0) }) { parts.append(room.name) }
        switch item.catalog.mount {
        case .wall, .ceiling: parts.append(tr("height \(Units.cm(item.position.z)) cm", "ارتفاع \(Units.cm(item.position.z)) سم"))
        case .floor:
            let s = item.resolvedSize
            parts.append("\(Units.cm(s.x))×\(Units.cm(s.y)) " + tr("cm", "سم"))
        }
        if item.autoAdjusted { parts.append(tr("adjusted by rules", "مضبوط بالقواعد")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: item.catalog.icon).font(.title3).foregroundStyle(item.color)
                    .frame(width: 40, height: 40).background(item.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.catalog.title).font(.headline).lineLimit(1)
                        TradeBadge(text: item.status.title, color: item.color)
                    }
                    Text("\(item.code) · \(detail)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Close", "إغلاق"))
            }
            HStack(spacing: 8) {
                action(tr("Edit", "تعديل"), "slider.horizontal.3", onEdit)
                action(tr("Move", "نقل"), "arrow.up.and.down.and.arrow.left.and.right", onMove)
                if let onCopy { action(tr("Copy", "نسخ"), "doc.on.doc", onCopy) }
                if let onRotate { action(tr("Rotate", "تدوير"), "rotate.right", onRotate) }
                if let onWall { action(tr("Wall", "الحائط"), "rectangle.split.3x1", onWall) }
                action(tr("Delete", "حذف"), "trash", onDelete, role: .destructive)
            }
            if let design, let onDesign {
                LampLinkStrip(item: item, plan: plan, design: design, onDesign: onDesign)
            }
            if let design, let onRun {
                ItemRunsStrip(item: item, design: design, onRun: onRun)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void, role: ButtonRole? = nil) -> some View {
        Button(role: role, action: run) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                Text(title).font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .tint(role == .destructive ? .red : .accentColor)
    }
}

/// Zoomable plan rendered off-screen with the trade overlay.
struct TradeCanvas: View {
    let plan: FloorPlanData
    let design: TradeDesign
    let focus: Trade?
    let layers: Set<SystemLayer>
    let selectedId: UUID?
    let draft: [Vec2]
    let draftLayer: SystemLayer
    let gridStep: Double
    let onTap: (Vec2, Double) -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var image: UIImage?

    private struct Key: Equatable {
        var plan: FloorPlanData
        var design: TradeDesign
        var focus: Trade?
        var layers: Set<SystemLayer>
        var selectedId: UUID?
        var draft: [Vec2]
        var layer: SystemLayer
        var size: CGSize
        var zoom: CGFloat
        var gridStep: Double
    }

    var body: some View {
        GeometryReader { geo in
            let scale: CGFloat = min(max(zoom * pinch, 1), 5)
            let size = CGSize(width: max(geo.size.width, 120), height: max(geo.size.height, 150))
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                Group { if let image { Image(uiImage: image).resizable().interpolation(.high) } else { Color.white } }
                    .frame(width: size.width * scale, height: size.height * scale)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        let layout = FloorPlanRenderer.screenLayout(plan, size: size)
                        let p = layout.planPoint(CGPoint(x: loc.x / scale, y: loc.y / scale))
                        let tolerance = 22.0 / Double(layout.s * scale)
                        onTap(p, max(0.04, tolerance))
                    }
            }
            .simultaneousGesture(MagnificationGesture().updating($pinch) { value, state, _ in state = value }
                .onEnded { zoom = min(max(zoom * $0, 1), 5) })
            .task(id: Key(plan: plan, design: design, focus: focus, layers: layers, selectedId: selectedId, draft: draft,
                          layer: draftLayer, size: size, zoom: zoom, gridStep: gridStep)) {
                image = TradeDrawing.image(plan: plan, design: design, size: size, scale: min(displayScale * zoom, 4), focus: focus,
                                           layers: layers, selectedId: selectedId, highlightRoomId: nil, draft: draft,
                                           draftLayer: draftLayer, gridStep: gridStep)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Button { zoom = max(1, zoom / 1.4) } label: { Image(systemName: "minus.magnifyingglass") }.disabled(zoom <= 1)
                    Button { zoom = 1 } label: { Text("\(Int(zoom * 100))%").monospacedDigit() }
                    Button { zoom = min(5, zoom * 1.4) } label: { Image(systemName: "plus.magnifyingglass") }.disabled(zoom >= 5)
                }
                .font(.caption).buttonStyle(.bordered).padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)).padding(8)
            }
        }
        .background(Color.white)
        .environment(\.layoutDirection, .leftToRight)
    }
}
