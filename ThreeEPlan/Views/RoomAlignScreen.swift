import SwiftUI

/// Rooms scanned into an existing project, waiting to be placed
struct PendingAddition: Identifiable {
    let id = UUID()
    let output: ScanOutput
}

/// Places rooms scanned later into the project. Found on the saved room map, they are already in place.
/// Otherwise tap the shared door in the old plan (grey) and the same door in the new rooms (blue): the new
/// rooms turn and move so the two doors meet. Dragging and the turn buttons fine-tune it, then Merge.
struct RoomAlignScreen: View {
    let base: FloorPlanData
    let baseDesign: TradeDesign
    let output: ScanOutput
    let onMerge: (FloorPlanData, TradeDesign, PlanMerge.Report) -> Void
    let onCancel: () -> Void

    private let initial: PlanTransform
    @State private var transform: PlanTransform
    @State private var dragStart: PlanTransform?
    @State private var box: PlanBox
    @State private var baseDoor: String?
    @State private var newDoor: String?
    @State private var otherSide = false
    @State private var toast: ToastMessage?
    @State private var confirmOverlap = false

    init(base: FloorPlanData, baseDesign: TradeDesign, output: ScanOutput,
         onMerge: @escaping (FloorPlanData, TradeDesign, PlanMerge.Report) -> Void, onCancel: @escaping () -> Void) {
        self.base = base
        self.baseDesign = baseDesign
        self.output = output
        self.onMerge = onMerge
        self.onCancel = onCancel
        let start: PlanTransform = output.placedByMap ? .identity : PlanMerge.besidePlacement(base: base, addition: output.plan)
        initial = start
        _transform = State(initialValue: start)
        let placed: FloorPlanData = PlanMerge.transformed(output.plan, output.design, by: start).plan
        _box = State(initialValue: PlanBox.around(base, placed))
    }

    private func placedPlan(_ t: PlanTransform) -> FloorPlanData {
        PlanMerge.transformed(output.plan, output.design, by: t).plan
    }

    var body: some View {
        let placed: FloorPlanData = placedPlan(transform)
        let overlap: Bool = PlanMerge.overlaps(base: base, addition: placed)
        return NavigationStack {
            VStack(spacing: 0) {
                guide(overlap: overlap)
                canvas(placed)
                controls
            }
            .navigationTitle(tr("Place the new rooms", "ضع الغرف الجديدة"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "إلغاء"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Merge", "دمج")) {
                        if overlap { confirmOverlap = true } else { merge() }
                    }
                    .bold()
                }
            }
            .confirmationDialog(tr("The new rooms overlap existing rooms", "الغرف الجديدة متداخلة مع غرف موجودة"),
                                isPresented: $confirmOverlap, titleVisibility: .visible) {
                Button(tr("Merge anyway", "ادمج على أي حال")) { merge() }
                Button(tr("Keep adjusting", "أكمل الضبط"), role: .cancel) {}
            } message: {
                Text(tr("Check that each room was scanned once and the doors are joined correctly.",
                        "تأكد أن كل غرفة ممسوحة مرة واحدة وأن الأبواب مربوطة صح."))
            }
            .toast($toast)
        }
    }

    // MARK: - Parts

    private func guide(overlap: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if output.placedByMap {
                Label(tr("Found on the saved room map: the new rooms (blue) are already in place. Check them, then Merge.",
                         "تم التعرّف عليها بالخريطة المحفوظة: الغرف الجديدة (الأزرق) في مكانها. راجعها ثم اضغط دمج."),
                      systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else {
                Label(tr("Tap the shared door in the old plan (grey), then the same door in the new rooms (blue). You can also drag and turn them.",
                         "اضغط على الباب المشترك في المخطط القديم (الرمادي)، ثم على نفس الباب في الغرف الجديدة (الأزرق). ويمكنك أيضًا سحبها ولفّها."),
                      systemImage: "hand.tap")
            }
            if overlap {
                Label(tr("The new rooms overlap existing rooms", "الغرف الجديدة متداخلة مع غرف موجودة"),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Text(tr("New: ", "الجديد: ") + output.plan.rooms.map(\.name).joined(separator: " · "))
                .foregroundStyle(.blue)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private func canvas(_ placed: FloorPlanData) -> some View {
        GeometryReader { geo in
            let fit = PlanFit(box: box, size: geo.size)
            Canvas { ctx, _ in
                drawPlan(ctx, plan: base, fit: fit, color: .gray, fill: 0.10, selectedDoor: baseDoor)
                drawPlan(ctx, plan: placed, fit: fit, color: .blue, fill: 0.16, selectedDoor: newDoor)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(fit))
            .simultaneousGesture(SpatialTapGesture().onEnded { value in tap(value.location, fit: fit, placed: placed) })
        }
        .background(Color(.systemBackground))
        .environment(\.layoutDirection, .leftToRight)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                turnButton("rotate.left", "90°", Double.pi / 2)
                turnButton("arrow.counterclockwise", "1°", Double.pi / 180)
                turnButton("arrow.clockwise", "1°", -Double.pi / 180)
                turnButton("rotate.right", "90°", -Double.pi / 2)
            }
            HStack(spacing: 8) {
                if baseDoor != nil && newDoor != nil {
                    Button {
                        otherSide.toggle()
                        joinDoors()
                    } label: {
                        Label(tr("Other side", "الجهة الأخرى"), systemImage: "arrow.left.arrow.right")
                    }
                }
                Button { refit(transform) } label: {
                    Label(tr("Fit", "ملاءمة"), systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Button { reset() } label: {
                    Label(tr("Start again", "من جديد"), systemImage: "arrow.uturn.backward")
                }
            }
            .buttonStyle(.bordered)
            .font(.footnote)
        }
        .padding()
        .background(.bar)
    }

    private func turnButton(_ icon: String, _ title: String, _ delta: Double) -> some View {
        Button {
            let b = placedPlan(transform).bounds
            let pivot = Vec2((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2)
            transform = transform.rotated(by: delta, about: pivot)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
    }

    // MARK: - Drawing

    private func drawPlan(_ ctx: GraphicsContext, plan: FloorPlanData, fit: PlanFit, color: Color, fill: Double,
                          selectedDoor: String?) {
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            var path = Path()
            path.addLines(room.floorPolygon.map { (p: Vec2) -> CGPoint in fit.point(p) })
            path.closeSubpath()
            ctx.fill(path, with: .color(color.opacity(fill)))
            let c: CGPoint = fit.point(Geo.centroid(room.floorPolygon))
            ctx.draw(Text(room.name).font(.caption2.weight(.semibold)).foregroundStyle(color), at: c)
        }
        for wall in plan.walls {
            var path = Path()
            path.move(to: fit.point(wall.start))
            path.addLine(to: fit.point(wall.end))
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        for o in plan.openings {
            guard let seg = plan.segment(of: o) else { continue }
            var path = Path()
            path.move(to: fit.point(seg.0))
            path.addLine(to: fit.point(seg.1))
            let tint: Color = o.kind == .window ? .cyan : .orange
            ctx.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 5))
        }
        for o in PlanMerge.joinOpenings(plan) {
            guard let c = PlanMerge.center(of: o, in: plan) else { continue }
            let p: CGPoint = fit.point(c)
            let selected: Bool = o.id == selectedDoor
            let r: CGFloat = selected ? 14 : 11
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(selected ? color : Color(.systemBackground)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 2.5)
            let glyph = Text(Image(systemName: "door.left.hand.open")).font(.system(size: selected ? 12 : 10))
                .foregroundStyle(selected ? Color.white : color)
            ctx.draw(glyph, at: p)
        }
    }

    // MARK: - Gestures

    private func tap(_ q: CGPoint, fit: PlanFit, placed: FloorPlanData) {
        func nearest(_ plan: FloorPlanData) -> (id: String, distance: CGFloat)? {
            var best: (id: String, distance: CGFloat)?
            for o in PlanMerge.joinOpenings(plan) {
                guard let c = PlanMerge.center(of: o, in: plan) else { continue }
                let p: CGPoint = fit.point(c)
                let d: CGFloat = hypot(p.x - q.x, p.y - q.y)
                if d < (best?.distance ?? .infinity) { best = (o.id, d) }
            }
            return best
        }
        let limit: CGFloat = 32
        let b = nearest(base)
        let n = nearest(placed)
        if let n, n.distance <= limit, n.distance <= (b?.distance ?? .infinity) {
            newDoor = n.id
        } else if let b, b.distance <= limit {
            baseDoor = b.id
        } else {
            return
        }
        otherSide = false
        joinDoors()
    }

    private func joinDoors() {
        guard let b = baseDoor, let n = newDoor else {
            toast = ToastMessage(text: baseDoor == nil
                                 ? tr("Now tap the same door in the old plan (grey)", "الآن اضغط على نفس الباب في المخطط القديم (الرمادي)")
                                 : tr("Now tap the same door in the new rooms (blue)", "الآن اضغط على نفس الباب في الغرف الجديدة (الأزرق)"))
            return
        }
        guard let t = PlanMerge.alignByDoors(base: base, baseDoorId: b, addition: output.plan, additionDoorId: n,
                                             otherSide: otherSide) else { return }
        transform = t
        refit(t)
        toast = ToastMessage(text: tr("Joined at the door. Drag or turn to fine-tune, then Merge.",
                                      "تم الربط عند الباب. اسحب أو لِفّ للضبط ثم اضغط دمج."))
    }

    private func dragGesture(_ fit: PlanFit) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start: PlanTransform = dragStart ?? transform
                if dragStart == nil { dragStart = transform }
                let dx: Double = Double(value.translation.width) / fit.scale
                let dy: Double = -Double(value.translation.height) / fit.scale
                transform = start.moved(by: Vec2(dx, dy))
            }
            .onEnded { _ in
                dragStart = nil
                let b = placedPlan(transform).bounds
                if b.min.x < box.lo.x || b.min.y < box.lo.y || b.max.x > box.hi.x || b.max.y > box.hi.y { refit(transform) }
            }
    }

    private func refit(_ t: PlanTransform) {
        box = PlanBox.around(base, placedPlan(t))
    }

    private func reset() {
        transform = initial
        baseDoor = nil
        newDoor = nil
        otherSide = false
        refit(initial)
    }

    private func merge() {
        let moved = PlanMerge.transformed(output.plan, output.design, by: transform)
        let result = PlanMerge.merge(base: base, baseDesign: baseDesign, addition: moved.plan, additionDesign: moved.design)
        onMerge(result.plan, result.design, result.report)
    }
}

/// The part of the plan shown on screen
private struct PlanBox {
    var lo: Vec2
    var hi: Vec2

    static func around(_ a: FloorPlanData, _ b: FloorPlanData) -> PlanBox {
        let ba = a.bounds
        let bb = b.bounds
        let lo = Vec2(min(ba.min.x, bb.min.x) - 0.5, min(ba.min.y, bb.min.y) - 0.5)
        let hi = Vec2(max(ba.max.x, bb.max.x) + 0.5, max(ba.max.y, bb.max.y) + 0.5)
        return PlanBox(lo: lo, hi: hi)
    }
}

/// Plan metres (Y up) → screen points (Y down), fitted and centred
private struct PlanFit {
    let lo: Vec2
    let top: Double
    let scale: Double
    let originX: Double
    let originY: Double

    init(box: PlanBox, size: CGSize) {
        let pad: Double = 20
        let width: Double = max(box.hi.x - box.lo.x, 0.5)
        let height: Double = max(box.hi.y - box.lo.y, 0.5)
        let sx: Double = (Double(size.width) - 2 * pad) / width
        let sy: Double = (Double(size.height) - 2 * pad) / height
        let s: Double = max(min(sx, sy), 1)
        scale = s
        lo = box.lo
        top = box.lo.y + height
        originX = (Double(size.width) - width * s) / 2
        originY = (Double(size.height) - height * s) / 2
    }

    func point(_ p: Vec2) -> CGPoint {
        let x: Double = originX + (p.x - lo.x) * scale
        let y: Double = originY + (top - p.y) * scale
        return CGPoint(x: x, y: y)
    }
}
