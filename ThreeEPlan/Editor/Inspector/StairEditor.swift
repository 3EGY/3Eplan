import SwiftUI

/// Edit a stair: which way it goes up or down, its steps, shape and sizes, how it is built, and where it stands.
/// Lengths are metres.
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

    private var isThree: Bool { stair.shape == .threeFlights }
    private var hasCorners: Bool { stair.shape == .lShape || isThree }

    var body: some View {
        NavigationStack {
            Form {
                Section { StairPreview(stair: stair).frame(height: 190) }
                directionSection
                heightSection
                shapeSection
                sizeSection
                buildSection
                railSection
                placeSection
                if !isNew {
                    Section {
                        Button(tr("Delete this stair", "حذف هذا الدرج"), role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? tr("Add stairs", "إضافة درج") : tr("Stairs ", "درج ") + stair.id)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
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

    // MARK: - Which way it goes

    private var goesDown: Binding<Bool> {
        Binding(get: { stair.leadsDown }, set: { stair.base = $0 ? -stair.rise : 0 })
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

    // MARK: - Height and steps

    private var riser: Binding<Double> {
        Binding(get: { stair.riser }, set: { stair = stair.withRiser($0) })
    }
    private var rise: Binding<Double> {
        Binding(get: { stair.rise }, set: { stair = stair.withRise($0) })
    }
    private var steps: Binding<Int> {
        Binding(get: { stair.count }, set: { stair = stair.withSteps($0) })
    }
    private var keepLength: Binding<Bool> {
        Binding(get: { stair.keepsLength }, set: { stair.keepLength = $0 })
    }

    private var heightSection: some View {
        Section {
            StairLength(title: tr("Riser (height of a step)", "ارتفاع القائم"), value: riser, range: 0.08...0.3, step: 0.005)
            Stepper(tr("Steps: \(stair.count)", "عدد الدرجات: \(stair.count)"), value: steps, in: stair.fewestSteps...200)
            StairLength(title: tr("Total height", "الارتفاع الكلي"), value: rise, range: 0.1...20, step: 0.05)
            if !stair.leadsDown {
                StairLength(title: tr("Level of the bottom", "منسوب بداية الدرج"), value: $stair.base, range: 0...30, step: 0.05)
            }
            fitMenu
            Toggle(tr("Keep its size on the plan when the steps change", "ثبّت مساحته على المخطط عند تغيير العدد"), isOn: keepLength)
        } header: {
            Text(tr("Height and steps", "الارتفاع والدرجات"))
        } footer: {
            let comfort = stair.comfort
            Label(comfort.text, systemImage: comfort.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(comfort.good ? Color.green : Color.orange)
        }
    }

    /// As many steps as a riser needs to reach the same height
    private var fitMenu: some View {
        Menu {
            ForEach([17, 16, 15, 14, 13, 12], id: \.self) { (cm: Int) in
                Button(tr("\(cm) cm", "\(cm) سم")) { stair = stair.fitted(riser: Double(cm) / 100) }
            }
        } label: {
            Label(tr("Set the steps for a riser of…", "احسب عدد الدرجات لقائم…"), systemImage: "wand.and.stars")
        }
    }

    // MARK: - Shape

    private var shape: Binding<Stair.Shape> {
        Binding(get: { stair.shape }, set: { if $0 != stair.shape { stair = stair.reshaped($0) } })
    }
    private var winders: Binding<Int> {
        Binding(get: { stair.turnSteps >= 2 ? stair.turnSteps : 0 }, set: { stair = stair.withWinders($0) })
    }
    private var firstFlight: Binding<Int> {
        Binding(get: { stair.flightSteps[0] }, set: { value in
            if isThree { stair.middleSteps = stair.flightSteps[1] }
            stair.firstSteps = value
        })
    }
    private var middleFlight: Binding<Int> {
        Binding(get: { isThree ? stair.flightSteps[1] : 1 }, set: { value in
            stair.firstSteps = stair.flightSteps[0]
            stair.middleSteps = value
        })
    }

    private var shapeSection: some View {
        Section(tr("Shape", "الشكل")) {
            Picker(tr("Shape", "الشكل"), selection: shape) {
                ForEach(Stair.Shape.allCases) { shape in Text(shape.title).tag(shape) }
            }
            if stair.shape != .straight {
                Picker(tr("Turns", "يلف"), selection: $stair.turnsRight) {
                    Text(tr("To the right", "يمينًا")).tag(true)
                    Text(tr("To the left", "يسارًا")).tag(false)
                }
                .pickerStyle(.segmented)
            }
            if hasCorners {
                Picker(tr("At the corner", "عند الركن"), selection: winders) {
                    Text(tr("A landing", "بسطة")).tag(0)
                    Text(tr("2 winding steps", "درجتان مروحيتان")).tag(2)
                    Text(tr("3 winding steps", "3 درجات مروحية")).tag(3)
                    if stair.turnSteps > 3 { Text(tr("4 winding steps", "4 درجات مروحية")).tag(4) }
                }
            }
            if stair.shape != .straight { flightRows }
        }
    }

    @ViewBuilder
    private var flightRows: some View {
        let flights = stair.flightSteps
        let all = flights.reduce(0, +)
        let first = flights[0]
        let last = flights[flights.count - 1]
        let middle = isThree ? flights[1] : 0
        Stepper(tr("Steps of the first flight: \(first)", "درجات القلبة الأولى: \(first)"),
                value: firstFlight, in: 1...max(1, all - middle - 1))
        if isThree {
            Stepper(tr("Steps of the middle flight: \(middle)", "درجات القلبة الوسطى: \(middle)"),
                    value: middleFlight, in: 1...max(1, all - first - 1))
        }
        LabeledContent(tr("Steps of the last flight", "درجات القلبة الأخيرة"), value: "\(last)")
    }

    // MARK: - Sizes

    private var landing: Binding<Double> {
        Binding(get: { stair.landingDepth }, set: { stair.landing = $0 })
    }
    private var gap: Binding<Double> {
        Binding(get: { stair.flightGap }, set: { stair.gap = $0 })
    }
    private var landingTitle: String {
        switch stair.shape {
        case .lShape: return tr("Width of the second flight", "عرض القلبة الثانية")
        case .threeFlights: return tr("Width of the middle flight", "عرض القلبة الوسطى")
        default: return tr("Depth of the landing", "عمق البسطة")
        }
    }

    private var sizeSection: some View {
        Section(tr("Dimensions", "المقاسات")) {
            StairLength(title: tr("Width", "عرض القلبة"), value: $stair.width, range: 0.3...10, step: 0.05)
            StairLength(title: tr("Tread (depth of a step)", "عمق النائم"), value: $stair.tread, range: 0.1...2, step: 0.01)
            if stair.shape != .straight {
                StairLength(title: landingTitle, value: landing, range: 0.3...10, step: 0.05)
            }
            if stair.shape == .uShape || isThree {
                StairLength(title: isThree ? tr("Stair well", "فراغ بئر السلم") : tr("Gap between the flights", "الفراغ بين القلبتين"),
                            value: gap, range: 0...6, step: 0.05)
            }
        }
    }

    // MARK: - How it is built

    private var under: Binding<Stair.Underside> {
        Binding(get: { stair.under ?? .slab }, set: { stair.under = $0 })
    }
    private var waist: Binding<Double> {
        Binding(get: { stair.waist ?? 0.15 }, set: { stair.waist = $0 })
    }
    private var nosing: Binding<Double> {
        Binding(get: { stair.nosing ?? 0 }, set: { stair.nosing = $0 })
    }
    private var colour: Binding<Color> {
        Binding(get: {
            let usual = Layer3D.Role.stairs.color
            let c = stair.color ?? []
            guard c.count >= 3 else { return Color(red: usual.r, green: usual.g, blue: usual.b) }
            return Color(red: c[0], green: c[1], blue: c[2])
        }, set: { color in
            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            stair.color = [Double(r), Double(g), Double(b)].map { min(1, max(0, $0)) }
        })
    }

    private var buildSection: some View {
        Section(tr("How it is built", "طريقة البناء")) {
            Picker(tr("Under the steps", "تحت الدرجات"), selection: under) {
                ForEach(Stair.Underside.allCases) { kind in Text(kind.title).tag(kind) }
            }
            if (stair.under ?? .slab) == .slab {
                StairLength(title: tr("Thickness of the slab", "سُمك بلاطة الدرج"), value: waist, range: 0.05...0.6, step: 0.01)
            }
            StairLength(title: tr("Nosing", "بروز حافة الدرجة"), value: nosing, range: 0...0.08, step: 0.005)
            ColorPicker(tr("Colour", "اللون"), selection: colour, supportsOpacity: false)
            if stair.color != nil {
                Button(tr("Usual colour", "اللون المعتاد")) { stair.color = nil }
            }
        }
    }

    // MARK: - Rail

    private var rail: Binding<Stair.Rail> {
        Binding(get: { stair.rail ?? .off }, set: { stair.rail = $0 })
    }
    private var railHeight: Binding<Double> {
        Binding(get: { stair.railHeight ?? 0.9 }, set: { stair.railHeight = $0 })
    }

    private var railSection: some View {
        Section {
            Picker(tr("Rail", "الدرابزين"), selection: rail) {
                ForEach(Stair.Rail.allCases) { side in Text(side.title).tag(side) }
            }
            .pickerStyle(.segmented)
            if rail.wrappedValue != .off {
                StairLength(title: tr("Height of the rail", "ارتفاع الدرابزين"), value: railHeight, range: 0.3...1.5, step: 0.05)
            }
        } header: {
            Text(tr("Rail", "الدرابزين"))
        } footer: {
            Text(tr("Right and left as seen while climbing.", "اليمين واليسار بالنسبة للصاعد على الدرج."))
        }
    }

    // MARK: - Place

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
}

/// A length in centimetres, typed or stepped; `value` is metres
private struct StairLength: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    private static let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
        .grouping(.never)
        .precision(.fractionLength(0...1))

    private var centimetres: Binding<Double> {
        Binding(get: { (value * 1000).rounded() / 10 }, set: { set($0 / 100) })
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(2)
            Spacer(minLength: 4)
            Button { set(value - step) } label: { Image(systemName: "minus") }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel(tr("Less", "أقل"))
            TextField("", value: centimetres, format: Self.style)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .frame(width: 58)
            Text(tr("cm", "سم")).font(.caption).foregroundStyle(.secondary)
            Button { set(value + step) } label: { Image(systemName: "plus") }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel(tr("More", "أكثر"))
        }
    }

    private func set(_ metres: Double) {
        let even: Double = (metres * 1000).rounded() / 1000
        value = min(max(even, range.lowerBound), range.upperBound)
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
