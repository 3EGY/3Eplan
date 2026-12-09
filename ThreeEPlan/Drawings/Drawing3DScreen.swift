import SwiftUI
import UIKit

/// The drawing in 3D. Each layer says what it is (walls, columns, doors, windows, furniture, a slab or lines on the floor)
/// with its height, thickness, level and colour; the model follows at once and is exported as GLB, OBJ or USDZ,
/// the same way as the project's 3D model.
struct Drawing3DScreen: View {
    var onSave: (CADDrawing) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var drawing: CADDrawing
    private let original: [String: Layer3D]?
    @State private var model: Model3D
    @State private var revision = 0
    @State private var framing = 0
    @State private var building = false
    @State private var rebuild: Task<Void, Never>?
    @State private var editingLayer: String?
    @State private var showLayers = false
    @State private var exporting = false
    @State private var shared: SharedFiles?
    @State private var message: String?

    init(drawing: CADDrawing, onSave: @escaping (CADDrawing) -> Void) {
        self.onSave = onSave
        _drawing = State(initialValue: drawing)
        original = drawing.layers3D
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
                    Layer3DForm(layer: layer, settings: binding(layer.id)) { editingLayer = nil }
                        .presentationDetents([.medium, .large])
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
            }
            .sheet(isPresented: $showLayers) { allLayers }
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
        if drawing.layer(part.name) != nil { editingLayer = part.name }
    }

    private func close() {
        if drawing.layers3D != original { onSave(drawing) }
        dismiss()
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

                if settings.role != .hidden {
                    Section {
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
