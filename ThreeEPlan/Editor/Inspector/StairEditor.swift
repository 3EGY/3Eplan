import SwiftUI

/// Edit a stair: which way it goes up or down, its shape, steps and sizes, and where it stands. Lengths are metres.
struct StairEditor: View {
    @State private var stair: Stair
    let isNew: Bool
    var onSave: (Stair) -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(stair: Stair, isNew: Bool = false, onSave: @escaping (Stair) -> Void, onDelete: @escaping () -> Void) {
        _stair = State(initialValue: stair)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var goesDown: Binding<Bool> {
        Binding(get: { stair.leadsDown }, set: { stair.base = $0 ? -stair.rise : 0 })
    }

    private func mm(_ keyPath: WritableKeyPath<Stair, Double>) -> Binding<Int> {
        Binding(get: { Int((stair[keyPath: keyPath] * 1000).rounded()) },
                set: { stair[keyPath: keyPath] = Double(max($0, 10)) / 1000 })
    }

    private var rise: Binding<Int> {
        Binding(get: { Int((stair.rise * 1000).rounded()) }, set: { value in
            let down = stair.leadsDown
            stair.rise = Double(max(value, 50)) / 1000
            stair.base = down ? -stair.rise : 0
        })
    }

    private var landing: Binding<Int> {
        Binding(get: { Int((stair.landingDepth * 1000).rounded()) }, set: { stair.landing = Double(max($0, 100)) / 1000 })
    }

    private var gap: Binding<Int> {
        Binding(get: { Int((stair.flightGap * 1000).rounded()) }, set: { stair.gap = Double(max($0, 0)) / 1000 })
    }

    private var firstSteps: Binding<Int> {
        Binding(get: { stair.flights.first }, set: { stair.firstSteps = $0 })
    }

    private var hasLanding: Bool { stair.shape != .straight }

    var body: some View {
        NavigationStack {
            Form {
                Section { StairPreview(stair: stair).frame(height: 190) }
                directionSection
                shapeSection
                sizeSection
                placeSection
                if !isNew {
                    Section {
                        Button(tr("Delete this stair", "حذف هذا الدرج"), role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? tr("Add stairs", "إضافة درج") : tr("Stairs ", "درج ") + stair.id)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "إلغاء")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save", "حفظ")) {
                        onSave(stair.sane())
                        dismiss()
                    }
                }
            }
            .confirmationDialog(tr("Delete this stair?", "حذف هذا الدرج؟"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
        }
    }

    private var directionSection: some View {
        Section {
            Picker(tr("Direction", "الاتجاه"), selection: goesDown) {
                Text(tr("Goes up", "يصعد لأعلى")).tag(false)
                Text(tr("Goes down", "ينزل لأسفل")).tag(true)
            }
            .pickerStyle(.segmented)
            Button { stair = stair.flipped() } label: {
                Label(tr("Swap the bottom and the top", "اعكس جهة الصعود"), systemImage: "arrow.up.arrow.down")
            }
        } header: {
            Text(tr("Up and down", "الصعود والنزول"))
        } footer: {
            Text(tr("The arrow points up the stair. A stair that goes down sinks below this floor.",
                    "السهم يشير إلى جهة الصعود. والدرج النازل يهبط تحت هذا الدور."))
        }
    }

    private var shapeSection: some View {
        Section(tr("Shape", "الشكل")) {
            Picker(tr("Shape", "الشكل"), selection: $stair.shape) {
                ForEach(Stair.Shape.allCases) { shape in Text(shape.title).tag(shape) }
            }
            .pickerStyle(.segmented)
            if hasLanding {
                Picker(tr("Turns", "يلف"), selection: $stair.turnsRight) {
                    Text(tr("To the right", "يمينًا")).tag(true)
                    Text(tr("To the left", "يسارًا")).tag(false)
                }
                .pickerStyle(.segmented)
            }
            Stepper(tr("Steps: \(stair.count)", "عدد الدرجات: \(stair.count)"), value: $stair.steps, in: (hasLanding ? 3 : 2)...200)
            if hasLanding {
                Stepper(tr("Before the landing: \(stair.flights.first)", "قبل البسطة: \(stair.flights.first)"),
                        value: firstSteps, in: 1...max(1, stair.count - 2))
            }
        }
    }

    private var sizeSection: some View {
        Section {
            numberRow(tr("Height climbed", "الارتفاع الكلي"), rise)
            numberRow(tr("Width", "العرض"), mm(\.width))
            numberRow(tr("Depth of a step", "عمق الدرجة"), mm(\.tread))
            if hasLanding { numberRow(tr("Depth of the landing", "عمق البسطة"), landing) }
            if stair.shape == .uShape { numberRow(tr("Between the flights", "بين القلبتين"), gap) }
        } header: {
            Text(tr("Dimensions", "المقاسات"))
        } footer: {
            let riser = Int((stair.riser * 1000).rounded())
            Text(tr("Each step is \(riser) mm high.", "ارتفاع كل درجة \(riser) مم."))
        }
    }

    private var placeSection: some View {
        Section {
            HStack {
                Button { turn(90) } label: { Label(tr("Left 90°", "يسار 90°"), systemImage: "rotate.left").frame(maxWidth: .infinity) }
                Button { turn(-90) } label: { Label(tr("Right 90°", "يمين 90°"), systemImage: "rotate.right").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
            NudgePad { d in stair = stair.moved(by: d) }
        } header: {
            Text(tr("Place", "المكان"))
        }
    }

    private func turn(_ degrees: Double) { stair = stair.rotated(by: degrees * .pi / 180) }

    private func numberRow(_ title: String, _ value: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                Text("mm").foregroundStyle(.secondary)
            }
        }
    }
}

/// Four arrows that move something 5 cm on the plan at a time
struct NudgePad: View {
    var onMove: (Vec2) -> Void

    var body: some View {
        HStack {
            Spacer()
            Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Color.clear.frame(width: 44, height: 1)
                    arrow("chevron.up", Vec2(0, 0.05))
                    Color.clear.frame(width: 44, height: 1)
                }
                GridRow {
                    arrow("chevron.left", Vec2(-0.05, 0))
                    Text(tr("5 cm", "5 سم")).font(.caption).foregroundStyle(.secondary)
                    arrow("chevron.right", Vec2(0.05, 0))
                }
                GridRow {
                    Color.clear.frame(width: 44, height: 1)
                    arrow("chevron.down", Vec2(0, -0.05))
                    Color.clear.frame(width: 44, height: 1)
                }
            }
            Spacer()
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func arrow(_ icon: String, _ d: Vec2) -> some View {
        Button { onMove(d) } label: { Image(systemName: icon).frame(width: 44, height: 32) }
            .buttonStyle(.bordered)
    }
}

/// The stair from above: its steps and the arrow that points up
struct StairPreview: View {
    let stair: Stair

    var body: some View {
        Canvas { ctx, size in draw(ctx, size) }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let steps = stair.stepList
        let points = steps.flatMap(\.polygon)
        guard let first = points.first, size.width > 40, size.height > 40 else { return }
        var lo = first
        var hi = first
        for p in points {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        let room = CGSize(width: size.width - 40, height: size.height - 40)
        let k = min(room.width / CGFloat(max(hi.x - lo.x, 0.1)), room.height / CGFloat(max(hi.y - lo.y, 0.1)))
        let mid = (lo + hi) * 0.5
        func at(_ p: Vec2) -> CGPoint {
            CGPoint(x: size.width / 2 + CGFloat(p.x - mid.x) * k, y: size.height / 2 - CGFloat(p.y - mid.y) * k)
        }
        for s in steps {
            var path = Path()
            path.addLines(s.polygon.map(at))
            path.closeSubpath()
            ctx.fill(path, with: .color(Color.brown.opacity(s.isLanding ? 0.22 : 0.10)))
            ctx.stroke(path, with: .color(.brown), lineWidth: 1)
        }
        let line = stair.path.map(at)
        guard line.count >= 2 else { return }
        var walk = Path()
        walk.addLines(line)
        ctx.stroke(walk, with: .color(.orange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        let tip = line[line.count - 1]
        let before = line[line.count - 2]
        let angle = atan2(tip.y - before.y, tip.x - before.x)
        var head = Path()
        head.move(to: tip)
        for turn in [2.6, -2.6] {
            let way: CGFloat = angle + CGFloat(turn)
            head.addLine(to: CGPoint(x: tip.x + 14 * cos(way), y: tip.y + 14 * sin(way)))
        }
        head.closeSubpath()
        ctx.fill(head, with: .color(.orange))
        ctx.fill(Path(ellipseIn: CGRect(x: line[0].x - 4, y: line[0].y - 4, width: 8, height: 8)), with: .color(.orange))
        // The word beside the end you are at: the bottom of a stair going up, the top of one going down
        let end = stair.leadsDown ? tip : line[0]
        let word = stair.leadsDown ? tr("Down", "نزول") : tr("Up", "صعود")
        let text = ctx.resolve(Text(word).font(.caption.weight(.bold)).foregroundColor(.orange))
        let x = min(max(end.x, 30), size.width - 30)
        let y = end.y > size.height / 2 ? min(end.y + 14, size.height - 8) : max(end.y - 14, 8)
        ctx.draw(text, at: CGPoint(x: x, y: y))
    }
}

/// Edit an object the scanner saw: its name, size and place, or turn it into a stair
struct ObjectEditor: View {
    @State private var object: FloorPlanData.Fixture
    var onSave: (FloorPlanData.Fixture) -> Void
    var onStair: (FloorPlanData.Fixture) -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    init(object: FloorPlanData.Fixture, onSave: @escaping (FloorPlanData.Fixture) -> Void,
         onStair: @escaping (FloorPlanData.Fixture) -> Void, onDelete: @escaping () -> Void) {
        _object = State(initialValue: object)
        self.onSave = onSave
        self.onStair = onStair
        self.onDelete = onDelete
    }

    private func mm(_ keyPath: WritableKeyPath<Vec3, Double>) -> Binding<Int> {
        Binding(get: { Int((object.size[keyPath: keyPath] * 1000).rounded()) },
                set: { object.size[keyPath: keyPath] = Double(max($0, 20)) / 1000 })
    }

    /// Height keeps the bottom where it is
    private var tall: Binding<Int> {
        Binding(get: { Int((object.size.z * 1000).rounded()) }, set: { value in
            let bottom = object.center.z - object.size.z / 2
            object.size.z = Double(max(value, 20)) / 1000
            object.center.z = bottom + object.size.z / 2
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Name", "الاسم")) { TextField(tr("Name", "الاسم"), text: $object.name) }
                Section(tr("Dimensions", "المقاسات")) {
                    numberRow(tr("Width", "العرض"), mm(\.x))
                    numberRow(tr("Depth", "العمق"), mm(\.y))
                    numberRow(tr("Height", "الارتفاع"), tall)
                }
                Section(tr("Place", "المكان")) {
                    Button { object.yaw += .pi / 2 } label: { Label(tr("Rotate 90°", "تدوير 90°"), systemImage: "rotate.right") }
                    NudgePad { d in
                        object.center.x += d.x
                        object.center.y += d.y
                    }
                }
                Section {
                    Button { onStair(object); dismiss() } label: {
                        Label(tr("This is a stair", "هذا درج"), systemImage: "figure.stairs")
                    }
                    Button(tr("Delete", "حذف"), role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle(object.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save", "حفظ")) {
                        onSave(object)
                        dismiss()
                    }
                }
            }
        }
    }

    private func numberRow(_ title: String, _ value: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                Text("mm").foregroundStyle(.secondary)
            }
        }
    }
}
