import SwiftUI

/// Control of every element of the survey: picking it on the model or the plan, its card and form, moving and copying
/// it, stairs, rooms, scanned objects, and the layers.
extension ProjectDetailView {
    // MARK: - Layers

    func layerBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { !hiddenLayers.contains(id) }, set: { on in
            if on { hiddenLayers.remove(id) } else { hiddenLayers.insert(id) }
        })
    }

    /// All trade elements and runs at once
    var tradesBinding: Binding<Bool> {
        let trades = SurveyLayerChoice.trades
        return Binding(get: { !trades.isSubset(of: hiddenLayers) }, set: { on in
            if on { hiddenLayers.subtract(trades) } else { hiddenLayers.formUnion(trades) }
        })
    }

    /// Layers and forms of the elements, kept out of `body` so the compiler checks them separately
    var elementsLayer: some View {
        Color.clear
            .sheet(isPresented: $showLayers) {
                SurveyLayersSheet(layers: PlanLayers.survey(plan, project.design), hidden: $hiddenLayers, onPick: openMember)
            }
            .background(elementForms)
            .background(roomForms)
            .onChange(of: hiddenLayers) { _, hidden in SurveyLayerChoice.save(hidden, project.id) }
            .onChange(of: selectedWallId) { _, id in if id != nil { picked = nil } }
            .onChange(of: mode) { _, new in if new == .model { placing = nil } }
            .onAppear { findStairs(announce: false) }
    }

    private var elementForms: some View {
        Color.clear
            .sheet(item: $editingItem) { item in
                ItemForm(plan: plan, design: project.design, settings: settingsStore.settings, item: item,
                         onSave: { value, links in
                             saveItem(value, links)
                             editingItem = nil
                         },
                         onDelete: {
                             deleteItem(item.id)
                             editingItem = nil
                         })
            }
            .sheet(item: $editingRoute) { route in
                RouteForm(design: project.design, route: route,
                          onSave: { value in
                              changeDesign { d in d.put(value) }
                              editingRoute = nil
                          },
                          onDelete: {
                              changeDesign { d in d.routes.removeAll { $0.id == route.id } }
                              editingRoute = nil
                          })
            }
            .sheet(item: $editingStair) { stair in
                StairEditor(stair: stair, onSave: { saved in changeStair(saved.id) { _ in saved } },
                            onDelete: { deleteStair(stair.id) })
            }
            .sheet(item: $editingObject) { object in
                ObjectEditor(object: object, onSave: saveObject, onStair: objectToStair, onDelete: { deleteObject(object.id) })
            }
    }

    private var roomForms: some View {
        Color.clear
            .sheet(item: $finishRoom) { room in
                RoomFinishForm(plan: plan, room: room, finish: project.design.finish(for: room.id), settings: settingsStore.settings,
                               onSave: { f in saveFinish(f, room) }, onApplyAll: { f in finishAllRooms(f) })
            }
            .alert(tr("Room height", "ارتفاع الغرفة"),
                   isPresented: Binding(get: { heightRoomId != nil }, set: { if !$0 { heightRoomId = nil } })) {
                TextField(tr("In mm, e.g. 2800", "بالمليمتر، مثل 2800"), text: $heightInput).keyboardType(.numberPad)
                Button(tr("Save", "حفظ")) { saveRoomHeight() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("The room’s walls follow it.", "حوائط الغرفة تتبعه."))
            }
            .confirmationDialog(tr("Delete this room?", "حذف هذه الغرفة؟"),
                                isPresented: Binding(get: { deletingRoomId != nil }, set: { if !$0 { deletingRoomId = nil } }),
                                titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) { deleteRoom() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("Its own walls, doors and elements go with it. Walls shared with other rooms stay. Undo brings it back.",
                        "تُحذف معها حوائطها وأبوابها وعناصرها، وتبقى الحوائط المشتركة مع غرف أخرى. زر التراجع يعيدها."))
            }
    }

    /// An element chosen in the layers list
    private func openMember(_ layer: SurveyLayer, _ member: SurveyMember) {
        hiddenLayers.remove(layer.id)
        showLayers = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open(member) }
    }

    private func open(_ member: SurveyMember) {
        switch member.kind {
        case .wall:
            picked = nil
            selectedWallId = member.ref
        case .opening: editingOpening = plan.opening(member.ref)
        case .column: editingColumn = plan.columns.first { $0.id == member.ref }
        case .stair: pick(.stair(member.ref))
        case .room: pick(.room(member.ref))
        case .note: editingAnnotation = plan.annotations.first { $0.id == member.ref }
        case .photo: viewingPhoto = plan.sitePhotos.first { $0.id == member.ref }
        case .item:
            if let id = UUID(uuidString: member.ref) { pick(.item(id)) }
        case .route: editingRoute = project.design.routes.first { $0.id.uuidString == member.ref }
        case .object: pick(.object(member.ref))
        }
    }

    private func pick(_ p: SurveyPick) {
        selectedWallId = nil
        picked = p
    }

    // MARK: - Picking

    /// An element was tapped on the model or the plan
    func choose(_ p: SurveyPick) {
        switch p {
        case .opening(let id):
            editingOpening = plan.opening(id)
        case .route(let id):
            editingRoute = project.design.routes.first { $0.id == id }
        case .room:
            // The first tap on the floor lets go of what was picked
            let busy = selectedWallId != nil || (picked != nil && picked?.roomId == nil)
            let same = picked == p
            selectedWallId = nil
            withAnimation { picked = busy || same ? nil : p }
        case .item, .stair, .object:
            let same = picked == p
            selectedWallId = nil
            withAnimation { picked = same ? nil : p }
        }
    }

    /// The room under a point of the plan, or nothing
    func chooseRoom(at p: Vec2) {
        if let room = plan.rooms.first(where: { Geo.pointInPolygon(p, $0.floorPolygon) }) {
            choose(.room(room.id))
        } else {
            selectedWallId = nil
            picked = nil
        }
    }

    /// The card of the picked element
    @ViewBuilder
    var pickedCard: some View {
        switch picked {
        case .some(.item(let id)):
            if let item = project.design.item(id) { itemCard(item) }
        case .some(.stair(let id)):
            if let stair = plan.stairs.first(where: { $0.id == id }) { stairCard(stair) }
        case .some(.room(let id)):
            if let room = plan.room(id) { roomCard(room) }
        case .some(.object(let id)):
            if let object = plan.fixtures.first(where: { $0.id == id }) { objectCard(object) }
        default:
            EmptyView()
        }
    }

    /// What the next tap will do, with a way out
    func placingCard(_ p: SurveyPlacing) -> some View {
        let isCopy: Bool
        if case .copyItem = p { isCopy = true } else { isCopy = false }
        return HStack(spacing: 10) {
            Label(p.hint, systemImage: "hand.tap").font(.subheadline)
            Spacer(minLength: 4)
            Button(isCopy ? tr("Done", "تم") : tr("Cancel", "إلغاء")) { placing = nil }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Trade elements

    private func itemCard(_ item: PlanItem) -> some View {
        ItemInspectorCard(item: item, plan: plan,
                          onEdit: { editingItem = item },
                          onMove: { startPlacing(.moveItem(item.id)) },
                          onRotate: item.catalog.mount == .floor ? { rotateItem(item) } : nil,
                          onWall: nil,
                          onDelete: { deleteItem(item.id) },
                          onClose: { picked = nil },
                          onCopy: { startPlacing(.copyItem(item.id)) },
                          design: project.design,
                          onRun: { editingRoute = $0 },
                          onDesign: { new in changeDesign { d in d = new } })
    }

    private func changeDesign(_ change: (inout TradeDesign) -> Void) {
        pushUndo(snapshot)
        var d = project.design
        change(&d)
        project.design = d
        persist()
    }

    private func saveItem(_ item: PlanItem, _ links: TradeDesign? = nil) {
        changeDesign { d in
            if let links { d = links }
            d.put(item)
            TradeEditor.normalizeGroups(&d)
        }
    }

    private func deleteItem(_ id: UUID) {
        let code = project.design.item(id)?.code ?? ""
        changeDesign { d in d.removeItem(id) }
        picked = nil
        toast = ToastMessage(text: tr("\(code) deleted", "تم حذف \(code)"))
    }

    private func rotateItem(_ item: PlanItem) {
        var turned = item
        turned.rotation = (item.rotation + 90).truncatingRemainder(dividingBy: 360)
        saveItem(turned)
    }

    private func wallNear(_ p: Vec2) -> FloorPlanData.Wall? {
        let wall = PlanGeometry.nearestWall(p, in: plan.walls, tolerance: 0.8)
        if wall == nil { toast = ToastMessage(text: tr("Tap close to a wall", "اضغط قريبًا من الحائط"), isError: true) }
        return wall
    }

    private func moveItem(_ id: UUID, to p: Vec2) {
        guard let item = project.design.item(id) else {
            placing = nil
            return
        }
        var moved = item
        if item.catalog.mount == .wall {
            guard let wall = wallNear(p) else { return }
            let half: Double = item.catalog.size.x / 2
            let x: Double = PlacementEngine.clampOffset(PlacementEngine.offset(of: p, on: wall), wall: wall, halfWidth: half)
            let z: Double = min(item.position.z, wall.height)
            if item.status == .proposed, settingsStore.settings.electrical.avoidOpenings,
               let o = PlacementEngine.opening(containing: x, height: z, halfWidth: half, wall: wall, plan: plan) {
                let what = o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب")
                toast = ToastMessage(text: PlacementError.insideOpening(what).message, isError: true)
                return
            }
            let xy = PlacementEngine.point(on: wall, offset: x)
            moved.position = Vec3(xy.x, xy.y, z)
            moved.wallId = wall.id
            moved.roomId = PlacementEngine.roomId(for: wall)
        } else {
            moved.position.x = p.x
            moved.position.y = p.y
            if item.catalog.mount == .ceiling { moved.position.z = PlacementEngine.ceilingHeight(at: p, plan: plan) }
            moved.roomId = PlacementEngine.roomId(at: p, plan: plan)
        }
        moved.groupId = nil
        saveItem(moved)
        placing = nil
        picked = .item(id)
        toast = ToastMessage(text: tr("\(moved.code) moved", "تم نقل \(moved.code)"))
    }

    private func copyItem(_ id: UUID, to p: Vec2) {
        guard let item = project.design.item(id) else {
            placing = nil
            return
        }
        let target: CopyTarget
        if item.catalog.mount == .wall {
            guard let wall = wallNear(p) else { return }
            target = .wall(wall.id, at: PlacementEngine.offset(of: p, on: wall))
        } else {
            target = .point(p)
        }
        var d = project.design
        switch PlacementEngine.copy(id, to: target, design: &d, plan: plan, settings: settingsStore.settings) {
        case .success(let made):
            pushUndo(snapshot)
            project.design = d
            persist()
            let codes = made.map(\.code).joined(separator: " + ")
            toast = ToastMessage(text: tr("Copied: \(codes)", "تم النسخ: \(codes)"))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    // MARK: - Placing by a tap on the plan

    func startPlacing(_ p: SurveyPlacing) {
        picked = nil
        selectedWallId = nil
        addingColumn = false
        mode = .plan
        placing = p
    }

    func place(at p: Vec2) {
        guard let now = placing else { return }
        switch now {
        case .newStair: addStair(at: p)
        case .moveItem(let id): moveItem(id, to: p)
        case .copyItem(let id): copyItem(id, to: p)
        case .moveStair(let id):
            changeStair(id) { s in s.moved(by: p - s.center) }
            placing = nil
            picked = .stair(id)
        case .moveObject(let id):
            let room = PlacementEngine.roomId(at: p, plan: plan)
            changeObject(id) { f in
                f.center.x = p.x
                f.center.y = p.y
                f.roomId = room
            }
            placing = nil
            picked = .object(id)
        }
    }

    // MARK: - Stairs

    private func stairCard(_ s: Stair) -> some View {
        let way = s.leadsDown ? tr("goes down", "ينزل لأسفل") : tr("goes up", "يصعد لأعلى")
        let wide = Fmt.mm(s.width)
        let detail = tr("\(s.count) steps · \(way) · \(wide) mm wide", "\(s.count) درجة · \(way) · عرض \(wide) مم")
        let title = tr("Stairs ", "درج ") + s.id + " · " + s.shape.title
        return ElementCard(icon: "figure.stairs", color: .brown, title: title, detail: detail, onClose: { picked = nil }) {
            CardAction(title: s.leadsDown ? tr("Make it up", "اجعله صعود") : tr("Make it down", "اجعله نزول"),
                       icon: s.leadsDown ? "arrow.up.right" : "arrow.down.right") { turnStairWay(s.id) }
            CardAction(title: tr("Swap", "عكس"), icon: "arrow.up.arrow.down") { changeStair(s.id) { $0.flipped() } }
            CardAction(title: tr("Rotate", "تدوير"), icon: "rotate.right") { changeStair(s.id) { $0.rotated(by: -Double.pi / 2) } }
            CardAction(title: tr("Move", "نقل"), icon: "arrow.up.and.down.and.arrow.left.and.right") { startPlacing(.moveStair(s.id)) }
            CardAction(title: tr("Edit", "تعديل"), icon: "slider.horizontal.3") { editingStair = s }
            CardAction(title: tr("Delete", "حذف"), icon: "trash", role: .destructive) { deleteStair(s.id) }
        }
    }

    /// Up to the floor above, or down to the floor below
    private func turnStairWay(_ id: String) {
        changeStair(id) { s in
            var c = s
            c.base = s.leadsDown ? 0 : -s.rise
            return c
        }
    }

    private func changeStair(_ id: String, _ change: (Stair) -> Stair) {
        guard let i = project.plan.stairs.firstIndex(where: { $0.id == id }) else { return }
        pushUndo(snapshot)
        let old = project.plan.stairs[i]
        project.plan.stairs[i] = change(old).sane()
        persist()
    }

    private func deleteStair(_ id: String) {
        pushUndo(snapshot)
        project.plan.stairs.removeAll { $0.id == id }
        persist()
        picked = nil
        toast = ToastMessage(text: tr("Stairs deleted", "تم حذف الدرج"))
    }

    private func addStair(at p: Vec2) {
        let room = plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }
        let height: Double = room?.height ?? max(plan.maxHeight, 2.8)
        let stair = Stair.placed(at: p, yaw: WallCleanup.dominantAngle(plan.walls), height: height,
                                 id: Stair.newId(in: plan.stairs.map(\.id)))
        pushUndo(snapshot)
        project.plan.stairs.append(stair)
        persist()
        hiddenLayers.remove(PlanLayers.stair)
        placing = nil
        picked = .stair(stair.id)
        toast = ToastMessage(text: tr("Stairs added. The arrow points up.", "تمت إضافة الدرج. السهم يشير إلى جهة الصعود."))
    }

    /// Stairs the scanner saw become stairs of the project
    func findStairs(announce: Bool) {
        var p = project.plan
        var d = project.design
        let found = Stair.adopt(plan: &p, design: &d)
        guard found > 0 else {
            if announce {
                toast = ToastMessage(text: tr("The scan found no more stairs. Add one with “Stairs”, then choose which way is up.",
                                              "لم يجد المسح درجًا آخر. أضفه من زر «درج» ثم حدد جهة الصعود."), isError: true)
            }
            return
        }
        if announce { pushUndo(snapshot) }
        project.plan = p
        project.design = d
        persist()
        hiddenLayers.remove(PlanLayers.stair)
        if announce { toast = ToastMessage(text: tr("Stairs found: \(found)", "تم التعرف على الدرج: \(found)")) }
    }

    // MARK: - Rooms

    private func roomCard(_ room: FloorPlanData.Room) -> some View {
        let count = project.design.items.filter { $0.roomId == room.id }.count
        let area = Fmt.area(room.area)
        let height = Fmt.mm(room.height)
        let detail = tr("\(area) m² · height \(height) mm · \(count) elements", "\(area) م² · ارتفاع \(height) مم · \(count) عنصر")
        let alone = selectedRoomId == room.id
        return ElementCard(icon: "square.split.bottomrightquarter", color: .blue, title: room.name, detail: detail,
                           onClose: { picked = nil }) {
            CardAction(title: tr("Name", "الاسم"), icon: "pencil") {
                renameText = room.name
                renamingRoomId = room.id
            }
            CardAction(title: tr("Finishes", "التشطيب"), icon: "paintbrush") { finishRoom = room }
            CardAction(title: tr("Height", "الارتفاع"), icon: "arrow.up.and.down") {
                heightInput = height
                heightRoomId = room.id
            }
            CardAction(title: alone ? tr("All rooms", "كل الغرف") : tr("Only it", "هذه فقط"),
                       icon: alone ? "square.grid.2x2" : "scope") {
                selectedRoomId = alone ? nil : room.id
            }
            CardAction(title: tr("Delete", "حذف"), icon: "trash", role: .destructive) { deletingRoomId = room.id }
        }
    }

    private func saveFinish(_ f: RoomFinish, _ room: FloorPlanData.Room) {
        changeDesign { d in d.put(f) }
        finishRoom = nil
        toast = ToastMessage(text: tr("Finishes saved for \(room.name)", "تم حفظ تشطيبات \(room.name)"))
    }

    private func finishAllRooms(_ f: RoomFinish) {
        let ids = plan.rooms.map(\.id)
        changeDesign { d in
            for id in ids {
                var copy = f
                copy.roomId = id
                d.put(copy)
            }
        }
        finishRoom = nil
        toast = ToastMessage(text: tr("Applied to all rooms", "تم التطبيق على كل الغرف"))
    }

    private func saveRoomHeight() {
        guard let id = heightRoomId, let mm = Fmt.positiveMillimeters(heightInput) else { return }
        pushUndo(snapshot)
        var p = project.plan
        var d = project.design
        RoomEdit.setHeight(id, mm / 1000, plan: &p, design: &d)
        project.plan = p
        project.design = d
        heightRoomId = nil
        persist()
    }

    private func deleteRoom() {
        guard let id = deletingRoomId else { return }
        pushUndo(snapshot)
        var p = project.plan
        var d = project.design
        RoomEdit.delete(id, plan: &p, design: &d)
        project.plan = p
        project.design = d
        deletingRoomId = nil
        picked = nil
        if selectedRoomId == id { selectedRoomId = nil }
        persist()
        toast = ToastMessage(text: tr("Room deleted", "تم حذف الغرفة"))
    }

    // MARK: - Scanned objects

    private func objectCard(_ f: FloorPlanData.Fixture) -> some View {
        let detail = "\(Fmt.mm(f.size.x)) × \(Fmt.mm(f.size.y)) × \(Fmt.mm(f.size.z)) \(L10n.millimeter)"
        return ElementCard(icon: "shippingbox", color: .gray, title: f.name, detail: detail, onClose: { picked = nil }) {
            CardAction(title: tr("Edit", "تعديل"), icon: "slider.horizontal.3") { editingObject = f }
            CardAction(title: tr("Move", "نقل"), icon: "arrow.up.and.down.and.arrow.left.and.right") { startPlacing(.moveObject(f.id)) }
            CardAction(title: tr("Rotate", "تدوير"), icon: "rotate.right") { changeObject(f.id) { $0.yaw += Double.pi / 2 } }
            CardAction(title: tr("Stairs", "درج"), icon: "figure.stairs") { objectToStair(f) }
            CardAction(title: tr("Delete", "حذف"), icon: "trash", role: .destructive) { deleteObject(f.id) }
        }
    }

    private func changeObject(_ id: String, _ change: (inout FloorPlanData.Fixture) -> Void) {
        guard let i = project.plan.fixtures.firstIndex(where: { $0.id == id }) else { return }
        pushUndo(snapshot)
        var f = project.plan.fixtures[i]
        change(&f)
        project.plan.fixtures[i] = f
        persist()
    }

    private func saveObject(_ object: FloorPlanData.Fixture) {
        changeObject(object.id) { f in f = object }
    }

    private func deleteObject(_ id: String) {
        pushUndo(snapshot)
        project.plan.fixtures.removeAll { $0.id == id }
        picked = nil
        persist()
    }

    private func objectToStair(_ f: FloorPlanData.Fixture) {
        pushUndo(snapshot)
        let id = Stair.newId(in: plan.stairs.map(\.id))
        project.plan.stairs.append(Stair.scanned(center: f.center.xy, size: f.size, yaw: f.yaw, id: id))
        project.plan.fixtures.removeAll { $0.id == f.id }
        persist()
        hiddenLayers.remove(PlanLayers.stair)
        picked = .stair(id)
    }

    // MARK: - Windows

    /// One window's glass, and what is above and below it, for every window
    func applyGlass(_ like: FloorPlanData.Opening) {
        pushUndo(snapshot)
        for i in project.plan.openings.indices where project.plan.openings[i].kind == .window {
            project.plan.openings[i].opacity = like.opacity
            project.plan.openings[i].above = like.above
            project.plan.openings[i].below = like.below
        }
        persist()
    }
}
