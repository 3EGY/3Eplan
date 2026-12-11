import SwiftUI

/// Whole centimetres typed with Latin, Arabic-Indic or Persian digits → metres.
func parseCentimeters(_ text: String) -> Double? {
    TradeDesign.millimeters(text).map { $0 / 100 }
}

/// Edits one element: type, status, exact position in centimetres, size and rotation, notes.
struct ItemForm: View {
    let plan: FloorPlanData
    let design: TradeDesign
    let settings: TradeSettings
    /// The element, and the design with the lamps and switches given to one another here (nothing: none were)
    let onSave: (PlanItem, TradeDesign?) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var item: PlanItem
    @State private var linked: TradeDesign?
    @State private var height: String
    @State private var fromLeft: String
    @State private var width: String
    @State private var depth: String
    @State private var tall: String
    @State private var showDelete = false

    init(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, item: PlanItem,
         onSave: @escaping (PlanItem, TradeDesign?) -> Void, onDelete: @escaping () -> Void) {
        self.plan = plan
        self.design = design
        self.settings = settings
        self.onSave = onSave
        self.onDelete = onDelete
        _item = State(initialValue: item)
        _height = State(initialValue: Units.cm(item.position.z))
        let wall = item.wallId.flatMap { plan.wall($0) }
        _fromLeft = State(initialValue: wall.map { Units.cm(ItemForm.leftDistance(item.position.xy, wall: $0)) } ?? "0")
        let s = item.resolvedSize
        _width = State(initialValue: Units.cm(s.x))
        _depth = State(initialValue: Units.cm(s.y))
        _tall = State(initialValue: Units.cm(s.z))
    }

    /// Distance from the left end of the wall as seen standing in the room facing it.
    static func leftDistance(_ p: Vec2, wall: FloorPlanData.Wall) -> Double {
        let x = PlacementEngine.offset(of: p, on: wall)
        return PlacementEngine.rightSign(wall) > 0 ? x : PlacementEngine.wallLength(wall) - x
    }

    static func offset(fromLeft d: Double, wall: FloorPlanData.Wall) -> Double {
        PlacementEngine.rightSign(wall) > 0 ? d : PlacementEngine.wallLength(wall) - d
    }

    private var wall: FloorPlanData.Wall? { item.wallId.flatMap { plan.wall($0) } }
    private var mount: MountKind { item.catalog.mount }
    private var ceiling: Double { wall?.height ?? item.roomId.flatMap { plan.room($0)?.height } ?? plan.maxHeight }
    private var connected: Bool { design.routes.contains { $0.startId == item.id || $0.endId == item.id } }

    private var proposed: PlanItem? {
        var p = item
        if mount != .floor {
            guard let h = parseCentimeters(height), h <= ceiling + 0.001 else { return nil }
            p.position.z = h
        }
        if mount == .wall, let w = wall {
            guard let d = parseCentimeters(fromLeft), d <= PlacementEngine.wallLength(w) + 0.001 else { return nil }
            let xy = PlacementEngine.point(on: w, offset: ItemForm.offset(fromLeft: d, wall: w))
            p.position.x = xy.x
            p.position.y = xy.y
        }
        if mount == .floor {
            guard let a = parseCentimeters(width), let b = parseCentimeters(depth), let c = parseCentimeters(tall),
                  a > 0, b > 0, c > 0, a < 20, b < 20, c < 10 else { return nil }
            let size = Vec3(a, b, c)
            p.size = size == item.catalog.size ? nil : size
        }
        return p
    }

    /// A lamp's watts, lumens, colour and beam
    private var lightSection: some View {
        let spec = item.lightSpec
        let summary = LightText.number(spec.watts, 1) + " " + tr("W", "واط") + " · " + LightText.number(spec.lumens) + " " + tr("lm", "لومن")
        return Section(tr("Light", "الإضاءة")) {
            NavigationLink {
                LampLightForm(item: item, plan: plan, design: links, wiring: settings.wiring, spec: lightSpec, onReset: { item.resetLight() })
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(tr("Light settings", "إعدادات الإضاءة"), systemImage: "lightbulb.max")
                    Text(verbatim: summary + " · \(Int(spec.kelvin)) K · " + LightText.degrees(spec.beam)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The lamps a switch works, or the switch of a lamp
    private var linkSection: some View {
        let chosen = links.wrappedValue
        let circuits = LightingCircuits.build(chosen)
        return Section(item.isLamp ? tr("Switch", "المفتاح") : tr("Lamps", "اللمبات")) {
            NavigationLink {
                LampLinkEditor(itemId: item.id, plan: plan, wiring: settings.wiring, design: links)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(item.isLamp ? tr("The switch that works it", "المفتاح الذي يشغّلها") : tr("The lamps it works", "اللمبات التي يشغّلها"),
                          systemImage: item.isLamp ? "lightswitch.on" : "lightbulb.2")
                    ForEach(linkNotes(circuits, chosen), id: \.self) { note in
                        Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func linkNotes(_ circuits: LightingCircuits, _ chosen: TradeDesign) -> [String] {
        if item.isLamp { return [LampLinks.caption(item.id, circuits, chosen)] }
        guard let info = circuits.lightSwitch(item.id) else { return [] }
        return info.gangs.indices.map { g in
            let codes = LampLinks.codes(info.lamps(g), chosen)
            return info.gangs.count > 1 ? LampLinks.buttonName(g) + ": " + codes : codes
        }
    }

    /// The design as chosen here so far; a lamp's own choice goes with the form
    private var links: Binding<TradeDesign> {
        Binding(get: {
            var d = linked ?? design
            if var own = d.item(item.id), own.typeId != item.typeId || own.light != item.light {
                own.typeId = item.typeId
                own.light = item.light
                d.put(own)
            }
            return d
        }, set: { new in
            linked = new
            if item.isLamp { item.light = new.item(item.id)?.light }
        })
    }

    private var lightSpec: Binding<LightSpec> {
        Binding(get: { item.lightSpec }, set: { item.light = $0 })
    }

    private var openingWarning: Bool {
        guard let p = proposed, let w = wall, mount == .wall else { return false }
        return PlacementEngine.opening(containing: PlacementEngine.offset(of: p.position.xy, on: w), height: p.position.z,
                                       halfWidth: p.catalog.size.x / 2, wall: w, plan: plan) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: item.catalog.icon).font(.title2).foregroundStyle(item.color)
                            .frame(width: 44, height: 44).background(item.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading) {
                            Text(item.catalog.title).font(.headline)
                            Text(item.trade.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker(tr("Type", "النوع"), selection: $item.typeId) {
                        ForEach(Catalog.items(for: item.trade).filter { $0.mount == mount }) { Text($0.title).tag($0.id) }
                    }
                    .disabled(connected)
                    StatusPicker(status: $item.status)
                    LabeledContent(tr("Code", "الكود")) {
                        TextField("E-001", text: $item.code).multilineTextAlignment(.trailing).textInputAutocapitalization(.characters)
                    }
                    if let room = item.roomId.flatMap({ plan.room($0) }) {
                        LabeledContent(tr("Room", "الغرفة"), value: room.name)
                    }
                }
                Section(tr("Position", "الموقع")) {
                    if mount != .floor {
                        LabeledContent(tr("Height from floor (cm)", "الارتفاع من الأرض (سم)")) {
                            TextField("0", text: $height).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                    if mount == .wall {
                        if let w = wall {
                            LabeledContent(tr("From the left corner (cm)", "من الركن الأيسر (سم)")) {
                                TextField("0", text: $fromLeft).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                            LabeledContent(tr("Wall length", "طول الحائط"), value: Units.cm(PlacementEngine.wallLength(w)) + " " + tr("cm", "سم"))
                            Button {
                                height = Units.cm(settings.defaultHeight(item.catalog, wallHeight: w.height))
                            } label: { Label(tr("Use the standard height", "استخدم الارتفاع القياسي"), systemImage: "arrow.counterclockwise") }
                        } else {
                            Label(tr("The wall of this element was removed", "الحائط الخاص بهذا العنصر لم يعد موجودًا"), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                    if mount == .floor {
                        LabeledContent(tr("Rotation", "الدوران")) {
                            Stepper("\(Int(item.rotation))°", value: $item.rotation, in: -180...180, step: 15)
                        }
                        LabeledContent(tr("Width (cm)", "العرض (سم)")) { TextField("0", text: $width).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                        LabeledContent(tr("Depth (cm)", "العمق (سم)")) { TextField("0", text: $depth).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                        LabeledContent(tr("Height (cm)", "الارتفاع (سم)")) { TextField("0", text: $tall).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    }
                    if proposed == nil {
                        Text(tr("Enter values within the room dimensions", "أدخل قيمًا داخل أبعاد الغرفة")).font(.caption).foregroundStyle(.red)
                    }
                    if openingWarning {
                        Label(tr("Overlaps a door or window", "يتداخل مع باب أو شباك"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                if !SystemLayer.routable(for: item.trade).isEmpty {
                    Section(tr("Network", "الشبكة")) {
                        Picker(tr("Network", "الشبكة"), selection: $item.layer) {
                            ForEach(SystemLayer.routable(for: item.trade)) { Text($0.title).tag($0) }
                        }.disabled(connected)
                        if connected {
                            Text(tr("Connected to routes; delete the routes to change the network", "متصل بمسارات؛ احذف المسارات لتغيير الشبكة"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if item.isLamp || item.isLightSwitch { linkSection }
                if item.isLamp { lightSection }
                Section(tr("Notes", "ملاحظات")) {
                    TextField(tr("Notes", "ملاحظات"), text: $item.notes, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Button(tr("Delete element", "حذف العنصر"), role: .destructive) { showDelete = true }
                }
            }
            .navigationTitle(item.code)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save", "حفظ")) { if let p = proposed { onSave(p, linked) } }.fontWeight(.semibold).disabled(proposed == nil)
                }
            }
            .onChange(of: item.typeId) { _, id in
                let type = Catalog.item(id)
                item.layer = type.layer
                if mount == .floor {
                    width = Units.cm(type.size.x); depth = Units.cm(type.size.y); tall = Units.cm(type.size.z)
                    item.size = nil
                }
            }
            .confirmationDialog(tr("Delete this element?", "حذف هذا العنصر؟"), isPresented: $showDelete, titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) { onDelete() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Conduit or pipe between two elements.
struct RouteForm: View {
    let design: TradeDesign
    let onSave: (TradeRoute) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var route: TradeRoute
    @State private var height: String
    @State private var diameter: String
    @State private var count: String
    @State private var showDelete = false
    /// Ceiling level kept while the run is set under the floor
    @State private var ceilingHeight: String
    private let original: TradeRoute

    init(design: TradeDesign, route: TradeRoute, onSave: @escaping (TradeRoute) -> Void, onDelete: (() -> Void)?) {
        self.design = design
        self.onSave = onSave
        self.onDelete = onDelete
        _route = State(initialValue: route)
        _height = State(initialValue: Units.cm(route.elevation))
        _diameter = State(initialValue: String(route.diameterMM))
        _count = State(initialValue: String(route.quantity))
        _ceilingHeight = State(initialValue: Units.cm(route.underFloor || route.elevation < 0.5 ? 2.6 : route.elevation))
        original = route
    }

    private func changed(_ r: TradeRoute) -> Bool {
        let o = original
        return r.kind != o.kind || r.underFloor != o.underFloor || r.conductors != o.conductors || r.diameterMM != o.diameterMM
            || r.quantity != o.quantity || r.notes != o.notes || r.waypoints != o.waypoints || abs(r.elevation - o.elevation) > 0.005
    }

    private var underFloor: Binding<Bool> {
        Binding(get: { route.underFloor }, set: { under in
            if under { ceilingHeight = height; height = "0" } else { height = ceilingHeight }
            route.underFloor = under
        })
    }

    private var isPipe: Bool { route.layer.trade == .plumbing }

    private var proposed: TradeRoute? {
        guard let h = parseCentimeters(height), h <= 20, let d = TradeDesign.millimeters(diameter), d >= 1, d <= 1000,
              let n = TradeDesign.millimeters(count), n >= 1, n <= 100 else { return nil }
        var r = route
        r.elevation = h
        r.diameterMM = Int(d)
        r.quantity = Int(n)
        // An auto run the user changes is theirs from now on: laying the runs again keeps it
        if r.isAuto, changed(r) { r.isAuto = false }
        return r.length(in: design) > 0.001 ? r : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(isPipe ? tr("Pipe", "ماسورة") : tr("Conduit", "خرطوم / مواسير")) {
                    LabeledContent(tr("Network", "الشبكة"), value: route.layer.title)
                    LabeledContent(tr("From", "من"), value: design.item(route.startId).map { "\($0.code) · \($0.catalog.title)" } ?? "—")
                    LabeledContent(tr("To", "إلى"), value: design.item(route.endId).map { "\($0.code) · \($0.catalog.title)" } ?? "—")
                }
                Section {
                    Picker(tr("Purpose", "الغرض"), selection: $route.kind) {
                        ForEach(CircuitKind.allCases.filter { $0.trade == nil || $0.trade == route.layer.trade }) {
                            Label($0.title, systemImage: $0.icon).tag($0)
                        }
                    }
                    Toggle(tr("Under the floor", "تمديد أرضي"), isOn: underFloor)
                } header: {
                    Text(tr("Run", "التمديد"))
                } footer: {
                    Text(route.isAuto ? tr("Laid automatically. If you change it, it is kept when the runs are laid again.",
                                           "مرسوم تلقائيًا. إذا عدّلته يبقى كما هو عند إعادة رسم التمديدات.")
                         : tr("Not ticked: the run goes up into the ceiling. Ticked: it goes down under the floor.",
                              "بدون علامة: التمديد يطلع إلى السقف. مع العلامة: ينزل تحت الأرض."))
                }
                if !isPipe {
                    Section {
                        ConductorListEditor(conductors: $route.conductors)
                    } header: {
                        Text(tr("Wires and cables", "الأسلاك والكابلات"))
                    } footer: {
                        Text(tr("Each wire is counted in the takeoff by size and colour, with the slack left in the boxes.",
                                "كل سلك يُحسب في الحصر حسب مقاسه ولونه مع الطول المتروك في العلب."))
                    }
                }
                Section(tr("Properties", "الخصائص")) {
                    LabeledContent(isPipe ? tr("Pipe level (cm)", "منسوب الماسورة (سم)") : tr("Route level (cm)", "منسوب المسار (سم)")) {
                        TextField("0", text: $height).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent(tr("Diameter (mm)", "القطر (مم)")) {
                        TextField("20", text: $diameter).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent(tr("Parallel runs", "عدد المواسير المتوازية")) {
                        TextField("1", text: $count).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    if let r = proposed {
                        LabeledContent(tr("Run length", "طول المسار"), value: Units.meters(r.length(in: design)) + " " + tr("m", "م"))
                        LabeledContent(tr("Total", "الإجمالي"), value: Units.meters(r.length(in: design) * Double(r.quantity)) + " " + tr("m", "م"))
                        LabeledContent(tr("Bends", "عدد الانحناءات"), value: String(r.bendCount(in: design)))
                        if design.warning(r) {
                            Label(tr("Longer than your review limits; consider a pull box", "أطول من حدود المراجعة؛ فكّر في علبة سحب"),
                                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    } else {
                        Text(tr("Check the values", "راجع القيم")).foregroundStyle(.red)
                    }
                    Text(tr("Length includes the rise and drop at both ends", "الطول يشمل الصعود والنزول عند الطرفين")).font(.caption).foregroundStyle(.secondary)
                }
                Section(tr("Notes", "ملاحظات")) { TextField(tr("Notes", "ملاحظات"), text: $route.notes, axis: .vertical) }
                if onDelete != nil {
                    Section { Button(tr("Delete route", "حذف المسار"), role: .destructive) { showDelete = true } }
                }
            }
            .navigationTitle(route.code)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save", "حفظ")) { if let r = proposed { onSave(r) } }.fontWeight(.semibold).disabled(proposed == nil)
                }
            }
            .confirmationDialog(tr("Delete this route?", "حذف هذا المسار؟"), isPresented: $showDelete, titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) { onDelete?() }
            }
        }
    }
}

/// Finishes of one room with its measured surfaces.
struct RoomFinishForm: View {
    let plan: FloorPlanData
    let room: FloorPlanData.Room
    let settings: TradeSettings
    let onSave: (RoomFinish) -> Void
    let onApplyAll: (RoomFinish) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finish: RoomFinish
    @State private var tileHeight: String

    init(plan: FloorPlanData, room: FloorPlanData.Room, finish: RoomFinish?, settings: TradeSettings,
         onSave: @escaping (RoomFinish) -> Void, onApplyAll: @escaping (RoomFinish) -> Void) {
        self.plan = plan
        self.room = room
        self.settings = settings
        self.onSave = onSave
        self.onApplyAll = onApplyAll
        let f = finish ?? RoomFinish(roomId: room.id)
        _finish = State(initialValue: f)
        _tileHeight = State(initialValue: f.wallTileHeight.map { Units.cm($0) } ?? "")
    }

    private var surfaces: RoomSurfaces? { Takeoff.surfaces(plan).first { $0.id == room.id } }

    private var result: RoomFinish {
        var f = finish
        f.wallTileHeight = f.walls == "fin.walltile" ? parseCentimeters(tileHeight) : nil
        return f
    }

    var body: some View {
        NavigationStack {
            Form {
                if let s = surfaces {
                    Section(tr("Measured", "المقاسات")) {
                        LabeledContent(tr("Floor", "الأرضية"), value: Units.area(s.floorArea) + " " + tr("m²", "م²"))
                        LabeledContent(tr("Walls (net)", "الحوائط (صافي)"), value: Units.area(s.wallNet) + " " + tr("m²", "م²"))
                        LabeledContent(tr("Openings deducted", "الفتحات المخصومة"), value: Units.area(s.openingArea) + " " + tr("m²", "م²"))
                        LabeledContent(tr("Perimeter", "المحيط"), value: Units.meters(s.perimeter) + " " + tr("m", "م"))
                    }
                }
                ForEach(SurfaceKind.allCases) { surface in
                    Section(surface.title) {
                        Picker(surface.title, selection: Binding(get: { finish.finishId(surface) }, set: { finish.set(surface, $0) })) {
                            Text(tr("Not set", "غير محدد")).tag(String?.none)
                            ForEach(Catalog.finishes(for: surface)) { f in Text(f.title).tag(Optional(f.id)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if surface == .walls, finish.walls == "fin.walltile" {
                            LabeledContent(tr("Tile height (cm, empty = full)", "ارتفاع السيراميك (سم، فارغ = كامل)")) {
                                TextField(tr("Full", "كامل"), text: $tileHeight).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
                Section {
                    Button { onApplyAll(result) } label: {
                        Label(tr("Apply to all rooms", "تطبيق على كل الغرف"), systemImage: "square.on.square")
                    }
                }
            }
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save", "حفظ")) { onSave(result) }.fontWeight(.semibold) }
            }
        }
    }
}

/// Evenly spaced ceiling lights for one room.
struct LightLayoutSheet: View {
    let plan: FloorPlanData
    let onAdd: (String, String, Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var roomId: String = ""
    @State private var typeId = "el.lspot"
    @State private var rows = 2
    @State private var columns = 2

    private var room: FloorPlanData.Room? { plan.room(roomId) }
    private var types: [CatalogItem] { Catalog.items(for: .electrical).filter { $0.mount == .ceiling && $0.layer == .lighting } }
    private var preview: [Vec2] {
        guard let room else { return [] }
        return PlacementEngine.lightGrid(room: room, rows: rows, columns: columns, angle: WallCleanup.dominantAngle(plan.walls))
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker(tr("Room", "الغرفة"), selection: $roomId) {
                    ForEach(plan.rooms) { r in Text("\(r.name) · \(Units.area(r.area)) \(tr("m²", "م²"))").tag(r.id) }
                }
                Picker(tr("Light type", "نوع الإنارة"), selection: $typeId) {
                    ForEach(types) { Text($0.title).tag($0.id) }
                }
                Stepper(tr("Rows: \(rows)", "الصفوف: \(rows)"), value: $rows, in: 1...12)
                Stepper(tr("Columns: \(columns)", "الأعمدة: \(columns)"), value: $columns, in: 1...12)
                if let room {
                    Section {
                        LightPreview(room: room, points: preview).frame(height: 180)
                        Text(tr("\(preview.count) points, evenly spaced", "\(preview.count) نقطة موزعة بالتساوي")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(tr("Lighting layout", "توزيع الإنارة"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Add", "إضافة")) { onAdd(roomId, typeId, rows, columns) }.fontWeight(.semibold).disabled(preview.isEmpty)
                }
            }
            .onAppear { if roomId.isEmpty { roomId = plan.rooms.max { $0.area < $1.area }?.id ?? "" } }
        }
    }
}

private struct LightPreview: View {
    let room: FloorPlanData.Room
    let points: [Vec2]
    var body: some View {
        Canvas { ctx, size in
            let xs = room.floorPolygon.map(\.x), ys = room.floorPolygon.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
            let s = min((size.width - 20) / CGFloat(max(maxX - minX, 0.1)), (size.height - 20) / CGFloat(max(maxY - minY, 0.1)))
            let ox = (size.width - CGFloat(maxX - minX) * s) / 2, oy = (size.height - CGFloat(maxY - minY) * s) / 2
            func pt(_ p: Vec2) -> CGPoint { CGPoint(x: ox + CGFloat(p.x - minX) * s, y: oy + CGFloat(maxY - p.y) * s) }
            var outline = Path()
            if let first = room.floorPolygon.first {
                outline.move(to: pt(first))
                for p in room.floorPolygon.dropFirst() { outline.addLine(to: pt(p)) }
                outline.closeSubpath()
            }
            ctx.fill(outline, with: .color(Color(.secondarySystemBackground)))
            ctx.stroke(outline, with: .color(.primary), lineWidth: 2)
            for p in points {
                let c = pt(p)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(Color(uiColor: SystemLayer.lighting.ink)))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
