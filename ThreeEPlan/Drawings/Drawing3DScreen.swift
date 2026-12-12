import SwiftUI
import UIKit

/// The drawing in 3D. Each layer says what it is (walls, columns, doors, windows, furniture, a slab or lines on the floor)
/// with its height, thickness, level and colour; the model follows at once and is exported as GLB, OBJ or USDZ,
/// the same way as the project's 3D model.
struct Drawing3DScreen: View {
    var onSave: (CADDrawing) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var drawing: CADDrawing
    private let original: CADDrawing
    @State private var model: Model3D
    @State private var revision = 0
    @State private var framing = 0
    @State private var building = false
    @State private var rebuild: Task<Void, Never>?
    @State private var editingLayer: String?
    @State private var showLayers = false
    @State private var showStairs = false
    @State private var editingStair: Stair?
    @State private var exporting = false
    @State private var shared: SharedFiles?
    @State private var message: String?

    init(drawing: CADDrawing, onSave: @escaping (CADDrawing) -> Void) {
        self.onSave = onSave
        _drawing = State(initialValue: drawing)
        original = drawing
        _model = State(initialValue: Model3D(name: drawing.name))
    }

    /// Layers that have something to show, in the drawing's order
    private var usedLayers: [CADDrawing.Layer] {
        let used = Set(drawing.entities.filter { $0.kind != .text }.map(\.layer))
        return drawing.layers.filter { used.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Model3DView(model: model, revision: revision, framing: framing) { index in tapped(index) }
                    .ignoresSafeArea(edges: .bottom)
                if building {
                    ProgressView()
                        .padding(14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                layerStrip
            }
            .overlay(alignment: .top) { scaleNote }
            .navigationTitle(tr("Drawing in 3D", "المخطط ثلاثي الأبعاد"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: Binding(get: { editingLayer.map(LayerRef.init) }, set: { editingLayer = $0?.id })) { ref in
                if let layer = drawing.layer(ref.id) {
                    Layer3DForm(layer: layer, wallLayers: Drawing3D.wallLayers(drawing), settings: binding(layer.id)) { editingLayer = nil }
                        .presentationDetents([.medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
            }
            .sheet(isPresented: $showLayers) { allLayers }
            .background(stairsLayer)
            .sheet(item: $shared) { files in ShareSheet(items: files.urls) }
            .alert(tr("3D", "3D"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(message ?? "")
            }
        }
        .task { build(now: true) }
    }

    private struct LayerRef: Identifiable { let id: String }

    // MARK: - Model

    private func binding(_ id: String) -> Binding<Layer3D> {
        Binding(get: { drawing.settings3D(id) }, set: { value in
            var all = drawing.layers3D ?? [:]
            all[id] = value
            drawing.layers3D = all
            build(now: false)
        })
    }

    private func build(now: Bool) {
        rebuild?.cancel()
        let d = drawing
        building = true
        rebuild = Task {
            if !now { try? await Task.sleep(nanoseconds: 250_000_000) }
            if Task.isCancelled { return }
            let made: Model3D = await Task.detached(priority: .userInitiated) { Drawing3D.model(d) }.value
            if Task.isCancelled { return }
            model = made
            revision += 1
            building = false
        }
    }

    private func tapped(_ index: Int?) {
        guard let index, model.parts.indices.contains(index) else { return }
        let part = model.parts[index]
        if part.info.contains(where: { $0.0 == "type" && $0.1 == "stairs" }), let id = part.info.first(where: { $0.0 == "id" })?.1 {
            editStair(id)
        } else if drawing.layer(part.name) != nil {
            editingLayer = part.name
        }
    }

    private func close() {
        if drawing.layers3D != original.layers3D || drawing.stairs != original.stairs { onSave(drawing) }
        dismiss()
    }

    // MARK: - Stairs

    /// The drawing's stairs: the ones kept with it, or the ones found in its lines
    private var stairs: [Stair] { drawing.stairs ?? Drawing3D.findStairs(drawing) }

    private var metresPerUnit: Double { Drawing3D.scale(drawing).metresPerUnit }

    private func editStair(_ id: String) {
        guard let s = stairs.first(where: { $0.id == id }) else { return }
        editingStair = s.scaled(metresPerUnit)
    }

    private func change(_ edit: (inout [Stair]) -> Void) {
        var all = stairs
        edit(&all)
        drawing.stairs = all
        build(now: true)
    }

    /// `changed` is in metres, the drawing's stairs in its own units
    private func save(_ changed: Stair) {
        let unscaled = changed.unscaled(metresPerUnit)
        change { all in
            if let i = all.firstIndex(where: { $0.id == changed.id }) { all[i] = unscaled } else { all.append(unscaled) }
        }
    }

    /// Stairs list and form, kept out of `body` so the compiler checks them separately
    private var stairsLayer: some View {
        Color.clear
            .sheet(isPresented: $showStairs) { stairsSheet }
            .sheet(item: $editingStair) { s in
                StairEditor(stair: s, onSave: { save($0) }, onDelete: { change { $0.removeAll { $0.id == s.id } } })
                    .presentationDetents([.medium, .large])
            }
    }

    private var stairsSheet: some View {
        NavigationStack {
            List {
                Section {
                    let k = metresPerUnit
                    ForEach(stairs) { s in stairRow(s, scale: k) }
                        .onDelete { rows in change { $0.remove(atOffsets: rows) } }
                    if stairs.isEmpty {
                        Text(tr("No stairs were found.", "لم يُعثر على درج.")).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(tr("Stairs are found in the drawing’s lines. To mark one yourself: “Edit”, select its steps or the rectangle around it, then “Make stairs”. The arrow points up.",
                            "يُتعرف على الدرج من خطوط المخطط. لتحديده يدويًا: «تحرير» ثم حدِّد درجاته أو المستطيل المحيط به ثم «درج». السهم يشير إلى جهة الصعود."))
                }
                Section {
                    Button { addStair() } label: { Label(tr("Add stairs", "إضافة درج"), systemImage: "plus") }
                    Button {
                        drawing.stairs = nil
                        build(now: true)
                    } label: {
                        Label(tr("Find them again", "التعرف من جديد"), systemImage: "wand.and.stars")
                    }
                }
            }
            .navigationTitle(tr("Stairs", "الدرج"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { showStairs = false } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private func stairRow(_ s: Stair, scale k: Double) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Stairs ", "درج ") + s.id + " · " + s.shape.title).font(.subheadline.weight(.semibold))
                Text(tr("\(s.count) steps · ", "\(s.count) درجة · ") + riserText(s) + (s.leadsDown ? tr("goes down", "ينزل لأسفل") : tr("goes up", "يصعد لأعلى")))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { flip(s.id) } label: { Image(systemName: "arrow.up.arrow.down") }
                .buttonStyle(.bordered)
                .accessibilityLabel(tr("Swap the bottom and the top", "اعكس جهة الصعود"))
            Button {
                showStairs = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editingStair = s.scaled(k) }
            } label: { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(.bordered)
                .accessibilityLabel(tr("Edit", "تعديل"))
        }
    }

    /// The height of one step
    private func riserText(_ s: Stair) -> String {
        let cm = Units.meters(s.riser * 100, digits: 1)
        return tr("riser \(cm) cm · ", "القائم \(cm) سم · ")
    }

    private func flip(_ id: String) {
        change { all in
            if let i = all.firstIndex(where: { $0.id == id }) { all[i] = all[i].flipped() }
        }
    }

    /// A stair in the middle of the drawing, opened to set its size and place
    private func addStair() {
        guard let b = drawing.bounds else { return }
        let k = metresPerUnit
        let middle: Vec2 = (b.min + b.max) * 0.5
        let walls = Drawing3D.wallLayers(drawing).first.map { drawing.settings3D($0).height } ?? 3
        let made = Stair.placed(at: middle * k, yaw: Double.pi / 2, height: walls, id: Stair.newId(in: stairs.map(\.id)))
        save(made)
        showStairs = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editingStair = made }
    }

    // MARK: - Bars

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("Done", "تم")) { close() }
                .fontWeight(.semibold)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { framing += 1 } label: { Image(systemName: "viewfinder") }
                .accessibilityLabel(tr("Show all", "عرض الكل"))
            Menu {
                Section(tr("Export the 3D model", "تصدير المجسم")) {
                    ForEach(Model3DScene.Format.allCases) { format in
                        Button(format.title) { export([format]) }
                    }
                    Button(tr("All three", "الثلاثة معًا")) { export(Model3DScene.Format.allCases) }
                }
            } label: {
                if exporting {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            .disabled(exporting || model.parts.isEmpty)
        }
    }

    @ViewBuilder
    private var scaleNote: some View {
        let scale = Drawing3D.scale(drawing)
        if scale.guessed {
            Label(tr("The scale is not set, so 1 unit is taken as \(CADDrawing.unitName(metresPerUnit: scale.metresPerUnit)). Set it with “Scale” for true sizes.",
                     "المقياس غير محدد، فاعتُبرت الوحدة = \(CADDrawing.unitName(metresPerUnit: scale.metresPerUnit)). حدِّده من «المقياس» لتكون الأبعاد صحيحة."),
                  systemImage: "exclamationmark.triangle")
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 12)
                .padding(.top, 6)
        }
    }

    private var layerStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("Tap a layer, or a part of the model, to set what it is", "اضغط طبقة أو جزءًا من المجسم لتحدد ماذا يمثل"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { showStairs = true } label: { Label(tr("Stairs", "الدرج"), systemImage: "figure.stairs") }
                    .font(.caption.weight(.semibold))
                Button(tr("All layers", "كل الطبقات")) { showLayers = true }
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(usedLayers) { layer in
                        layerChip(layer)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func layerChip(_ layer: CADDrawing.Layer) -> some View {
        let s = drawing.settings3D(layer.id)
        let c = s.displayColor(layerACI: layer.aci)
        return Button {
            editingLayer = layer.id
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Color(red: c.r, green: c.g, blue: c.b)).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.primary.opacity(0.2)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(layer.id).font(.caption.weight(.semibold)).lineLimit(1)
                    Label(s.role.title, systemImage: s.role.icon).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            .opacity(layer.visible ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }

    private var allLayers: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(usedLayers) { layer in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(layer.id).lineLimit(1)
                                if !layer.visible {
                                    Text(tr("Hidden in the drawing", "مخفية في المخطط")).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Picker("", selection: Binding(get: { drawing.settings3D(layer.id).role }, set: { role in
                                binding(layer.id).wrappedValue = Layer3D.standard(role)
                            })) {
                                ForEach(Layer3D.Role.allCases) { role in
                                    Label(role.title, systemImage: role.icon).tag(role)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                    }
                } footer: {
                    Text(tr("Layers hidden in the drawing are not shown in 3D. Tap a layer in the strip under the model for its height, thickness, level and colour.",
                            "الطبقات المخفية في المخطط لا تظهر في 3D. اضغط الطبقة في الشريط أسفل المجسم لضبط ارتفاعها وسماكتها ومنسوبها ولونها."))
                }
                Section {
                    Button(tr("Guess again from the layer names", "خمّن من جديد من أسماء الطبقات"), role: .destructive) {
                        drawing.layers3D = nil
                        build(now: true)
                    }
                }
            }
            .navigationTitle(tr("3D layers", "طبقات 3D"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { showLayers = false } }
            }
        }
    }

    // MARK: - Export

    private func export(_ formats: [Model3DScene.Format]) {
        exporting = true
        let model = self.model
        let name = drawing.name
        let stamp = DrawingDXF.stamp(for: drawing)
        Task {
            let result: Result<[URL], Error> = await Task.detached(priority: .userInitiated) {
                Result { try Model3DScene.files(model, formats: formats, base: stamp.fileBase + "_3D", stamp: stamp, keepIn: name) }
            }.value
            exporting = false
            switch result {
            case .success(let urls): shared = SharedFiles(urls: urls)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
}

// MARK: - One layer

/// What a layer is in 3D and its sizes, changed live under the model
struct Layer3DForm: View {
    let layer: CADDrawing.Layer
    /// Wall layers a window's masonry can follow
    let wallLayers: [String]
    @Binding var settings: Layer3D
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("This layer is", "هذه الطبقة"), selection: Binding(get: { settings.role }, set: { role in
                        var next = Layer3D.standard(role)
                        next.color = settings.color
                        settings = next
                    })) {
                        ForEach(Layer3D.Role.allCases) { role in
                            Label(role.title, systemImage: role.icon).tag(role)
                        }
                    }
                } header: {
                    Text(tr("What it shows", "ماذا تمثل"))
                }

                if settings.role.isExtruded {
                    Section {
                        metres(tr("Height", "الارتفاع"), $settings.height, step: 0.1, range: 0.01...100)
                        metres(settings.role == .windows ? tr("Sill height", "ارتفاع الجلسة") : tr("Starts at", "يبدأ من ارتفاع"),
                               $settings.base, step: 0.1, range: -50...100)
                        metres(tr("Thickness of each line", "سماكة كل خط"), $settings.thickness, step: 0.01, range: 0.005...5)
                        Toggle(tr("Closed shapes are solid blocks", "الأشكال المغلقة كتل مصمتة"), isOn: $settings.solid)
                        if settings.role == .walls {
                            Toggle(tr("Fill double wall lines", "ملء الحائط المرسوم بخطين"), isOn: Binding(get: { settings.pairGap > 0 }, set: {
                                settings.pairGap = $0 ? 0.45 : 0
                            }))
                            if settings.pairGap > 0 {
                                metres(tr("Thickest wall", "أقصى سماكة للحائط"), $settings.pairGap, step: 0.05, range: 0.05...2)
                            }
                        }
                    } header: {
                        Text(tr("Sizes in metres", "الأبعاد بالمتر"))
                    } footer: {
                        Text(settings.role == .walls
                             ? tr("Walls drawn as two parallel lines become one solid wall between them. A wall drawn as one line in its middle takes the thickness above: set it to the wall's thickness.",
                                  "الحائط المرسوم بخطين متوازيين يصبح حائطًا مصمتًا بينهما. الحائط المرسوم بخط واحد في منتصفه يأخذ السماكة أعلاه: اجعلها سماكة الحائط.")
                             : tr("Lines become thin walls of this thickness; closed shapes and circles become blocks when “solid” is on.",
                                  "الخطوط تصبح ألواحًا بهذه السماكة، والأشكال المغلقة والدوائر تصبح كتلًا عند تفعيل «مصمتة»."))
                    }
                } else if settings.role == .slab {
                    Section {
                        metres(tr("Level of the top", "منسوب السطح العلوي"), $settings.base, step: 0.1, range: -50...100)
                        metres(tr("Thickness", "السماكة"), $settings.thickness, step: 0.01, range: 0.01...5)
                    } header: {
                        Text(tr("Sizes in metres", "الأبعاد بالمتر"))
                    } footer: {
                        Text(tr("Closed shapes and circles on this layer become floors, slabs or roofs.",
                                "الأشكال المغلقة والدوائر في هذه الطبقة تصبح أرضيات أو بلاطات أو أسقفًا."))
                    }
                } else if settings.role == .lines {
                    Section {
                        metres(tr("Line width", "عرض الخط"), $settings.thickness, step: 0.01, range: 0.002...1)
                        metres(tr("Level", "المنسوب"), $settings.base, step: 0.1, range: -50...100)
                    } header: {
                        Text(tr("Sizes in metres", "الأبعاد بالمتر"))
                    }
                }

                if settings.role == .windows { masonrySection }

                if settings.role != .hidden {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(tr("Transparency", "الشفافية"), value: "\(Int(((1 - settings.shownOpacity) * 100).rounded()))%")
                            Slider(value: transparency, in: 0...0.95)
                        }
                        ColorPicker(tr("Colour", "اللون"), selection: colour, supportsOpacity: false)
                        if settings.color != nil {
                            Button(tr("Usual colour", "اللون المعتاد")) { settings.color = nil }
                        }
                    }
                }
            }
            .navigationTitle(layer.id)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { onDone() } }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Usual sizes", "الأبعاد المعتادة")) { settings = Layer3D.standard(settings.role) }
                }
            }
        }
    }

    private var transparency: Binding<Double> {
        Binding(get: { 1 - settings.shownOpacity }, set: { settings.opacity = 1 - $0 })
    }

    /// What closes the wall above and below the windows, and which walls it follows
    private var masonrySection: some View {
        Section {
            fillPicker(tr("Above the windows", "فوق الشبابيك"), Binding(get: { settings.fillAbove }, set: { settings.above = $0 }))
            if settings.fillAbove == .wall { wallPicker(Binding(get: { settings.aboveLayer ?? "" }, set: { settings.aboveLayer = $0.isEmpty ? nil : $0 })) }
            fillPicker(tr("Below the windows", "تحت الشبابيك"), Binding(get: { settings.fillBelow }, set: { settings.below = $0 }))
            if settings.fillBelow == .wall { wallPicker(Binding(get: { settings.belowLayer ?? "" }, set: { settings.belowLayer = $0.isEmpty ? nil : $0 })) }
        } header: {
            Text(tr("Masonry above and below", "المباني فوق الشبابيك وتحتها"))
        } footer: {
            Text(tr("Masonry takes the height and colour of the wall layer you choose.", "المباني تأخذ ارتفاع ولون طبقة الحوائط التي تختارها."))
        }
    }

    private func fillPicker(_ title: String, _ value: Binding<OpeningFill>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            Picker(title, selection: value) {
                ForEach(OpeningFill.allCases) { fill in Text(fill.title).tag(fill) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    @ViewBuilder
    private func wallPicker(_ value: Binding<String>) -> some View {
        if wallLayers.count > 1 {
            Picker(tr("Like the walls of", "مثل حوائط الطبقة"), selection: value) {
                Text(tr("The main walls", "الحوائط الرئيسية")).tag("")
                ForEach(wallLayers, id: \.self) { id in Text(id).tag(id) }
            }
        }
    }

    private var colour: Binding<Color> {
        Binding(get: {
            let c = settings.displayColor(layerACI: layer.aci)
            return Color(red: c.r, green: c.g, blue: c.b)
        }, set: { color in
            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            settings.color = [Double(r), Double(g), Double(b)].map { min(1, max(0, $0)) }
        })
    }

    private func metres(_ title: String, _ value: Binding<Double>, step: Double, range: ClosedRange<Double>) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                TextField("", value: value, format: .number.precision(.fractionLength(0...3)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text(tr("m", "م")).foregroundStyle(.secondary)
            }
        }
    }
}
