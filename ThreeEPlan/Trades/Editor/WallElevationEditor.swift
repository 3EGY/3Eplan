import SwiftUI

/// One wall drawn as you see it standing in the room: tap to add with the rules,
/// drag an element to move it, fine-tune it by the centimetre, and step to the next wall.
struct WallElevationEditor: View {
    let plan: FloorPlanData
    @Binding var design: TradeDesign
    let startWall: FloorPlanData.Wall
    @Binding var trade: Trade
    @Binding var typeId: String
    @Binding var status: ItemStatus

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var wallId: String = ""
    @State private var selectedId: UUID?
    @State private var drag: DragState?
    @State private var pending: PendingPlacement?
    @State private var toast: ToastMessage?
    @State private var editingItem: PlanItem?

    private struct DragState: Equatable {
        var itemId: UUID?
        var start: CGPoint
        var location: CGPoint
        var moved: Bool
    }

    private var settings: TradeSettings { settingsStore.settings }
    private var wall: FloorPlanData.Wall { plan.wall(wallId) ?? startWall }
    private var length: Double { max(0.01, PlacementEngine.wallLength(wall)) }
    private var height: Double { max(0.01, wall.height) }
    private var sign: Double { PlacementEngine.rightSign(wall) }
    private var roomWalls: [FloorPlanData.Wall] {
        guard let room = wall.roomIds.first else { return plan.walls }
        let list = plan.walls.filter { $0.roomIds.contains(room) }
        return list.isEmpty ? plan.walls : list
    }
    private var wallTrades: [Trade] {
        Trade.allCases.filter { t in t.placesItems && Catalog.items(for: t).contains { $0.mount == .wall } }
    }
    private var selected: PlanItem? { selectedId.flatMap { design.item($0) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                TradeBarFiltered(selection: $trade, trades: wallTrades)
                HStack {
                    StatusPicker(status: $status).frame(maxWidth: 220)
                    Spacer()
                }.padding(.horizontal)
                ItemPalette(trade: trade, selection: $typeId, mounts: [.wall])
                Text(tr("Tap the wall to add · drag an element to move it", "اضغط على الحائط للإضافة · اسحب العنصر لنقله"))
                    .font(.caption).foregroundStyle(.secondary)
                elevation
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toast($toast)
                if let item = selected {
                    inspector(item)
                    LampLinkStrip(item: item, plan: plan, design: design, onDesign: { design = $0 }).padding(.horizontal)
                }
                wallSwitcher
            }
            .navigationTitle(wallTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { dismiss() }.fontWeight(.semibold) }
            }
            .placementDialogs(pending: $pending, plan: plan, design: design, settings: settings, place: place)
            .sheet(item: $editingItem) { item in
                ItemForm(plan: plan, design: design, settings: settings, item: item,
                         onSave: { value, links in
                             var d = links ?? design
                             d.put(value)
                             TradeEditor.normalizeGroups(&d)
                             design = d
                             editingItem = nil
                         },
                         onDelete: { design.removeItem(item.id); selectedId = nil; editingItem = nil })
            }
            .onAppear {
                if wallId.isEmpty { wallId = startWall.id }
                if !wallTrades.contains(trade), let first = wallTrades.first { trade = first }
                if Catalog.item(typeId).mount != .wall || Catalog.item(typeId).trade != trade,
                   let first = Catalog.items(for: trade).first(where: { $0.mount == .wall }) { typeId = first.id }
            }
            .onChange(of: trade) { _, t in
                if Catalog.item(typeId).mount != .wall || Catalog.item(typeId).trade != t,
                   let first = Catalog.items(for: t).first(where: { $0.mount == .wall }) { typeId = first.id }
            }
        }
    }

    private var wallTitle: String {
        let room = wall.roomIds.first.flatMap { plan.room($0)?.name }
        return [room, tr("Wall \(wall.id)", "حائط \(wall.id)")].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Mapping between the wall and the screen

    private func layout(_ size: CGSize) -> (rect: CGRect, scale: CGFloat) {
        let scale = max(1, min((size.width - 56) / CGFloat(length), (size.height - 70) / CGFloat(height)))
        let rect = CGRect(x: (size.width - CGFloat(length) * scale) / 2, y: (size.height - CGFloat(height) * scale) / 2 + 6,
                          width: CGFloat(length) * scale, height: CGFloat(height) * scale)
        return (rect, scale)
    }

    /// Distance from the left corner (as seen from inside the room) for an offset along the wall.
    private func fromLeft(_ offset: Double) -> Double { sign > 0 ? offset : length - offset }
    private func offset(fromLeft d: Double) -> Double { sign > 0 ? d : length - d }

    private func screen(_ offset: Double, _ z: Double, _ l: (rect: CGRect, scale: CGFloat)) -> CGPoint {
        CGPoint(x: l.rect.minX + CGFloat(fromLeft(offset)) * l.scale, y: l.rect.maxY - CGFloat(z) * l.scale)
    }

    private func wallPoint(_ p: CGPoint, _ l: (rect: CGRect, scale: CGFloat)) -> (offset: Double, z: Double) {
        let d = min(max(Double((p.x - l.rect.minX) / l.scale), 0), length)
        let z = min(max(Double((l.rect.maxY - p.y) / l.scale), 0), height)
        return (offset(fromLeft: d), z)
    }

    private func position(of item: PlanItem) -> (offset: Double, z: Double) {
        (PlacementEngine.offset(of: item.position.xy, on: wall), item.position.z)
    }

    /// Where an element is drawn, including a drag in progress.
    private func displayed(_ item: PlanItem, _ l: (rect: CGRect, scale: CGFloat)) -> CGPoint {
        let base = screen(position(of: item).offset, item.position.z, l)
        guard let drag, drag.moved, let id = drag.itemId, let dragged = design.item(id) else { return base }
        let together = id == item.id || (dragged.groupId != nil && dragged.groupId == item.groupId)
        guard together else { return base }
        return CGPoint(x: base.x + drag.location.x - drag.start.x, y: base.y + drag.location.y - drag.start.y)
    }

    // MARK: - Drawing

    private var elevation: some View {
        GeometryReader { geo in
            let l = layout(geo.size)
            let items = design.items(onWall: wall.id)
            Canvas { ctx, _ in
                ctx.fill(Path(l.rect), with: .color(Color(white: 0.96)))
                ctx.stroke(Path(l.rect), with: .color(.gray), lineWidth: 2)
                // Floor line
                var floor = Path()
                floor.move(to: CGPoint(x: l.rect.minX - 12, y: l.rect.maxY))
                floor.addLine(to: CGPoint(x: l.rect.maxX + 12, y: l.rect.maxY))
                ctx.stroke(floor, with: .color(.primary), lineWidth: 3)
                for o in plan.openings(on: wall.id) {
                    let a = screen(o.centerOffset - o.width / 2, o.sillHeight + o.height, l)
                    let b = screen(o.centerOffset + o.width / 2, o.sillHeight, l)
                    let r = CGRect(x: min(a.x, b.x), y: a.y, width: abs(b.x - a.x), height: b.y - a.y)
                    ctx.fill(Path(r), with: .color(o.kind == .window ? Color.cyan.opacity(0.18) : Color.brown.opacity(0.16)))
                    ctx.stroke(Path(r), with: .color(.gray), lineWidth: 1)
                    ctx.draw(Text(o.kind == .window ? tr("Window", "شباك") : tr("Door", "باب")).font(.caption2).foregroundColor(.secondary),
                             at: CGPoint(x: r.midX, y: r.minY + 10))
                }
                for item in items.sorted(by: { ($0.trade == trade ? 1 : 0) < ($1.trade == trade ? 1 : 0) }) {
                    let c = displayed(item, l)
                    let focus = item.trade == trade
                    let color = item.color.opacity(focus ? 1 : 0.3)
                    let size = item.resolvedSize
                    let w = max(CGFloat(size.x) * l.scale, 22), h = max(CGFloat(size.z) * l.scale, 22)
                    let box = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
                    // The element's front as it looks (from its 3D shape), small ones enlarged to stay readable
                    ElevationShapes.draw(item, center: c, pointsPerMetre: l.scale, minimum: 22, context: &ctx, opacity: focus ? 1 : 0.35)
                    if item.id == selectedId || item.status == .existing {
                        ctx.stroke(Path(roundedRect: box.insetBy(dx: -3, dy: -3), cornerRadius: 5), with: .color(color),
                                   style: StrokeStyle(lineWidth: item.id == selectedId ? 2.5 : 1.2, dash: item.status == .existing ? [4, 3] : []))
                    }
                    if focus {
                        ctx.draw(Text(item.code).font(.system(size: 8)).foregroundColor(.secondary), at: CGPoint(x: c.x, y: box.maxY + 7))
                    }
                }
                if let item = selected {
                    dimensions(for: item, l, ctx: ctx)
                }
                ctx.draw(Text("\(Units.cm(length)) " + tr("cm", "سم")).font(.caption).foregroundColor(.gray),
                         at: CGPoint(x: l.rect.midX, y: l.rect.maxY + 16))
                ctx.draw(Text("\(Units.cm(height))").font(.caption).foregroundColor(.gray),
                         at: CGPoint(x: l.rect.minX - 18, y: l.rect.midY))
                ctx.draw(Text(tr("Left", "يسار")).font(.caption2).foregroundColor(.secondary), at: CGPoint(x: l.rect.minX + 16, y: l.rect.minY - 10))
                ctx.draw(Text(tr("Right", "يمين")).font(.caption2).foregroundColor(.secondary), at: CGPoint(x: l.rect.maxX - 16, y: l.rect.minY - 10))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if drag == nil {
                            let hit = hitItem(value.startLocation, l)
                            drag = DragState(itemId: hit?.id, start: value.startLocation, location: value.location, moved: false)
                            if let hit { selectedId = hit.id }
                        }
                        drag?.location = value.location
                        if let d = drag, hypot(d.location.x - d.start.x, d.location.y - d.start.y) > 6 { drag?.moved = true }
                    }
                    .onEnded { value in
                        defer { drag = nil }
                        guard let d = drag else { return }
                        if d.moved, let id = d.itemId {
                            finishDrag(id, dx: value.location.x - d.start.x, dy: value.location.y - d.start.y, l)
                        } else if !d.moved {
                            if let id = d.itemId { selectedId = id } else { tapped(value.location, l) }
                        }
                    }
            )
        }
        .padding(.horizontal, 4)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func dimensions(for item: PlanItem, _ l: (rect: CGRect, scale: CGFloat), ctx: GraphicsContext) {
        let c = displayed(item, l)
        var path = Path()
        path.move(to: CGPoint(x: l.rect.minX, y: c.y))
        path.addLine(to: CGPoint(x: c.x, y: c.y))
        path.move(to: CGPoint(x: c.x, y: c.y))
        path.addLine(to: CGPoint(x: c.x, y: l.rect.maxY))
        ctx.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        let d = Double((c.x - l.rect.minX) / l.scale), z = Double((l.rect.maxY - c.y) / l.scale)
        ctx.draw(Text("\(Units.cm(d))").font(.caption2.bold()).foregroundColor(.accentColor),
                 at: CGPoint(x: (l.rect.minX + c.x) / 2, y: c.y - 9))
        ctx.draw(Text("\(Units.cm(z))").font(.caption2.bold()).foregroundColor(.accentColor),
                 at: CGPoint(x: c.x + 16, y: (c.y + l.rect.maxY) / 2))
    }

    private func hitItem(_ p: CGPoint, _ l: (rect: CGRect, scale: CGFloat)) -> PlanItem? {
        design.items(onWall: wall.id).filter { $0.trade == trade }.map { item -> (PlanItem, CGFloat) in
            let c = screen(position(of: item).offset, item.position.z, l)
            return (item, hypot(c.x - p.x, c.y - p.y))
        }.filter { $0.1 <= 26 }.min { $0.1 < $1.1 }?.0
    }

    // MARK: - Actions

    private func tapped(_ p: CGPoint, _ l: (rect: CGRect, scale: CGFloat)) {
        guard l.rect.insetBy(dx: -10, dy: -10).contains(p) else { selectedId = nil; return }
        let item = Catalog.item(typeId)
        guard item.mount == .wall, item.trade == trade else {
            toast = ToastMessage(text: tr("Choose a wall element first", "اختر عنصر حائط أولًا"), isError: true); return
        }
        let at = wallPoint(p, l)
        let (draft, question) = PlacementEngine.begin(typeId: item.id, status: status, wall: wall, tapOffset: at.offset, tapHeight: at.z,
                                                      design: design, plan: plan, settings: settings, source: "elevation")
        if let question { pending = PendingPlacement(draft: draft, question: question) } else { place(draft) }
    }

    private func place(_ draft: PlacementDraft) {
        switch PlacementEngine.finalize(draft, design: design, plan: plan, settings: settings) {
        case .success(let element):
            var d = design
            PlacementEngine.commit(element, into: &d, partner: draft.groupWith)
            design = d
            selectedId = element.id
            toast = ToastMessage(text: PlacementText.added(element, notes: draft.notes))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    /// Moves the dragged element and every element on the same plate by the same amount.
    private func finishDrag(_ id: UUID, dx: CGFloat, dy: CGFloat, _ l: (rect: CGRect, scale: CGFloat)) {
        shift(id, along: Double(dx / l.scale), up: Double(-dy / l.scale))
    }

    /// `along` is measured to the right as seen from the room, `up` upwards; both in metres.
    private func shift(_ id: UUID, along: Double, up: Double) {
        guard let item = design.item(id) else { return }
        let members = design.items(onWall: wall.id).filter { $0.id == id || (item.groupId != nil && $0.groupId == item.groupId) }
        var d = design
        for m in members {
            let half = m.catalog.size.x / 2
            let current = position(of: m)
            let x = PlacementEngine.clampOffset(current.offset + along * sign, wall: wall, halfWidth: half)
            let z = min(max(current.z + up, 0), height)
            if m.status == .proposed, settings.electrical.avoidOpenings,
               let o = PlacementEngine.opening(containing: x, height: z, halfWidth: half, wall: wall, plan: plan) {
                toast = ToastMessage(text: PlacementError.insideOpening(o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب")).message, isError: true)
                return
            }
            var moved = m
            let xy = PlacementEngine.point(on: wall, offset: x)
            moved.position = Vec3(xy.x, xy.y, z)
            moved.autoAdjusted = false
            d.put(moved)
        }
        design = d
    }

    // MARK: - Inspector and wall switching

    private func inspector(_ item: PlanItem) -> some View {
        let p = position(of: item)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: item.catalog.icon).foregroundStyle(item.color)
                Text("\(item.code) · \(item.catalog.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                TradeBadge(text: item.status.title, color: item.color)
                Spacer()
                Button { editingItem = item } label: { Image(systemName: "slider.horizontal.3") }
                Button { duplicate(item) } label: { Image(systemName: "plus.square.on.square") }
                    .accessibilityLabel(tr("Duplicate beside", "نسخة بجانبه"))
                Button(role: .destructive) { design.removeItem(item.id); selectedId = nil } label: { Image(systemName: "trash") }
            }
            HStack(spacing: 6) {
                Text(tr("From left \(Units.cm(fromLeft(p.offset))) cm · height \(Units.cm(p.z)) cm",
                        "من اليسار \(Units.cm(fromLeft(p.offset))) سم · ارتفاع \(Units.cm(p.z)) سم"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                nudge("arrow.left") { shift(item.id, along: -0.01, up: 0) }
                nudge("arrow.right") { shift(item.id, along: 0.01, up: 0) }
                nudge("arrow.down") { shift(item.id, along: 0, up: -0.01) }
                nudge("arrow.up") { shift(item.id, along: 0, up: 0.01) }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// A copy of the element (and its plate) beside it on this wall: right when there is room, otherwise left.
    private func duplicate(_ item: PlanItem) {
        var d = design
        switch PlacementEngine.duplicate(item.id, design: &d, plan: plan, settings: settings) {
        case .success(let made):
            design = d
            selectedId = made.first?.id
            let codes = made.map(\.code).joined(separator: " + ")
            toast = ToastMessage(text: tr("Copied beside it: \(codes)", "تم النسخ بجانبه: \(codes)"))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    private func nudge(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 30, height: 26) }
            .buttonStyle(.bordered)
            .accessibilityLabel(tr("Move 1 cm", "تحريك ١ سم"))
    }

    private var wallSwitcher: some View {
        let walls = roomWalls
        let index = walls.firstIndex { $0.id == wall.id } ?? 0
        return HStack {
            Button { go(walls, index - 1) } label: { Label(tr("Previous wall", "الحائط السابق"), systemImage: "chevron.left") }
            Spacer()
            Text("\(index + 1) / \(walls.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Button { go(walls, index + 1) } label: { Label(tr("Next wall", "الحائط التالي"), systemImage: "chevron.right") }
        }
        .font(.subheadline)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func go(_ walls: [FloorPlanData.Wall], _ i: Int) {
        guard !walls.isEmpty else { return }
        let n = walls.count
        wallId = walls[((i % n) + n) % n].id
        selectedId = nil
    }
}

/// An element's front view on a wall elevation, drawn from its 3D shape: the plate and its rockers, the split unit and
/// its louvre, the basin and its pedestal. The elevation is seen from the room, so the shape's x runs right to left.
enum ElevationShapes {
    static func draw(_ item: PlanItem, center c: CGPoint, pointsPerMetre scale: CGFloat, minimum: CGFloat,
                     context ctx: inout GraphicsContext, opacity: Double) {
        let parts = ItemShapes.parts(for: item).sorted { $0.center.y < $1.center.y }
        let size = item.resolvedSize
        let largest = CGFloat(max(size.x, size.z)) * scale
        let k = largest < minimum ? minimum / max(largest, 1) : 1
        let s = scale * k
        let accent = item.status == .existing ? DrawingColor(0.20, 0.55, 0.30) : (Model3D.color(item.layer) ?? Model3D.color(item.trade))
        for part in parts {
            let wide: Double, tall: Double
            switch part.kind {
            case .box, .cylinderX, .cylinderZ: wide = part.size.x; tall = part.size.z
            case .cylinderY: wide = part.size.x; tall = part.size.z
            }
            let rect = CGRect(x: c.x - CGFloat(part.center.x + wide / 2) * s, y: c.y - CGFloat(part.center.z + tall / 2) * s,
                              width: CGFloat(wide) * s, height: CGFloat(tall) * s)
            guard rect.width >= 0.3 || rect.height >= 0.3 else { continue }
            let path = part.kind == .cylinderY ? Path(ellipseIn: rect) : Path(rect)
            let colour = Color(uiColor: ItemShapes.color(part.tone, typeId: item.typeId, accent: accent).ui)
            ctx.fill(path, with: .color(colour.opacity(opacity * (part.tone.opacity < 1 ? 0.6 : 1))))
            ctx.stroke(path, with: .color(Color.black.opacity(0.35 * opacity)), lineWidth: 0.6)
        }
    }
}
