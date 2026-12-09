import SwiftUI
import UIKit

/// A drawing opened from DXF, PDF or a picture: zoom and move, show or hide layers, measure lengths and areas,
/// set the scale, and export it again as DXF, PDF or PNG.
struct DrawingScreen: View {
    /// The drawing's folder; it changes when the drawing is renamed
    @State var folder: URL
    var onChange: () -> Void = {}

    private enum Tool: Equatable { case look, measure, scale }

    @Environment(\.dismiss) private var dismiss
    @State private var drawing: CADDrawing?
    @State private var paths = DrawingPaths()
    @State private var underlay: UIImage?
    @State private var showUnderlay = true
    @State private var viewport = DrawingViewport()
    @State private var tool: Tool = .look
    @State private var marks: [Vec2] = []
    @State private var closeArea = false
    @State private var showLayers = false
    @State private var showScale = false
    @State private var askDistance = false
    @State private var distanceInput = ""
    @State private var renaming = false
    @State private var nameInput = ""
    @State private var exporting: DrawingExport.Kind?
    @State private var shared: SharedFiles?
    @State private var message: String?
    @State private var snapPoints: [Vec2] = []
    @State private var editing = false
    @State private var showing3D = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if let drawing {
                    DrawingCanvasView(drawing: drawing, paths: paths, underlay: underlay, showUnderlay: showUnderlay,
                                      viewport: $viewport, marks: marks, closeMarks: tool == .measure && closeArea,
                                      markColor: tool == .scale ? .purple : .orange, onTap: tapHandler)
                        .ignoresSafeArea(edges: .bottom)
                    readout(drawing)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                } else {
                    ProgressView(tr("Opening the drawing…", "جاري فتح المخطط…"))
                }
            }
            .navigationTitle(drawing?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { toolBar }
            .background(sheetsLayer)
        }
        .task { await load() }
    }

    // MARK: - Loading and saving

    private typealias Loaded = (CADDrawing, DrawingPaths, UIImage?, [Vec2])

    private func load() async {
        let folder = self.folder
        let loaded: Loaded? = await Task.detached(priority: .userInitiated) { () -> Loaded? in
            guard let d = DrawingLibrary.load(folder) else { return nil }
            return (d, DrawingPaths.build(d), DrawingLibrary.underlay(d, folder: folder), d.snapPoints(visibleOnly: false))
        }.value
        guard let loaded else {
            message = tr("This drawing can’t be read.", "تعذّرت قراءة هذا المخطط.")
            return
        }
        drawing = loaded.0
        paths = loaded.1
        underlay = loaded.2
        snapPoints = loaded.3
    }

    private func persist(_ updated: CADDrawing) {
        var d = updated
        d.updatedAt = Date()
        drawing = d
        let folder = self.folder
        Task.detached(priority: .utility) {
            try? DrawingLibrary.save(d, in: folder)
            await MainActor.run { onChange() }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("Close", "إغلاق")) { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section(tr("Export", "تصدير")) {
                    Button(tr("AutoCAD DXF", "ملف DXF لأوتوكاد"), systemImage: "square.3.layers.3d") { export(.dxf) }
                    Button(tr("PDF", "ملف PDF"), systemImage: "doc.richtext") { export(.pdf) }
                    Button(tr("Image (PNG)", "صورة (PNG)"), systemImage: "photo") { export(.png) }
                }
                Button(tr("Rename", "إعادة التسمية"), systemImage: "pencil") {
                    nameInput = drawing?.name ?? ""
                    renaming = true
                }
                Button(tr("Show in Files", "اعرضه في الملفات"), systemImage: "folder") { AppFolders.openInFiles(folder) }
            } label: {
                if exporting != nil {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            .disabled(drawing == nil || exporting != nil)
        }
    }

    private var toolBar: some View {
        HStack(spacing: 6) {
            toolButton(tr("Move", "تحريك"), icon: "hand.draw", selected: tool == .look) { setTool(.look) }
            toolButton(tr("Measure", "قياس"), icon: "ruler", selected: tool == .measure) { setTool(.measure) }
            toolButton(tr("Scale", "المقياس"), icon: "arrow.left.and.right.square", selected: tool == .scale) { showScale = true }
            toolButton(tr("Edit", "تحرير"), icon: "pencil.and.outline", selected: false) {
                setTool(.look)
                editing = true
            }
            toolButton("3D", icon: "cube", selected: false) {
                setTool(.look)
                showing3D = true
            }
            toolButton(tr("Layers", "الطبقات"), icon: "square.3.layers.3d", selected: false) { showLayers = true }
            toolButton(tr("Fit", "ملء الشاشة"), icon: "arrow.up.left.and.arrow.down.right", selected: false) {
                viewport = DrawingViewport()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func toolButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? Color.white : Color.accentColor)
            .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func setTool(_ new: Tool) {
        tool = new
        marks = []
        closeArea = false
    }

    // MARK: - Measuring and scale

    private var tapHandler: ((Vec2, Double) -> Void)? {
        if tool == .look { return nil }
        return { point, unitsPerPoint in tapped(point, unitsPerPoint: unitsPerPoint) }
    }

    private func tapped(_ point: Vec2, unitsPerPoint: Double) {
        let snapped = CADDrawing.snap(point, to: snapPoints, radius: 22 * unitsPerPoint) ?? point
        switch tool {
        case .look:
            break
        case .measure:
            marks.append(snapped)
        case .scale:
            if marks.count >= 2 { marks = [] }
            marks.append(snapped)
            if marks.count == 2 {
                distanceInput = ""
                askDistance = true
            }
        }
    }

    @ViewBuilder
    private func readout(_ drawing: CADDrawing) -> some View {
        switch tool {
        case .look:
            if drawing.metresPerUnit == nil {
                hintCard(tr("The scale is not set yet. Tap “Scale” to set it, then measure lengths and areas.",
                            "لم يُحدَّد المقياس بعد. اضغط «المقياس» لتحديده، ثم قِس الأطوال والمساحات."), icon: "exclamationmark.triangle")
            } else if drawing.source == .image || drawing.source == .scan {
                hintCard(tr("Tap “Edit” to erase, draw, move and clean up the traced lines before exporting to AutoCAD.",
                            "اضغط «تحرير» لمسح الخطوط المستخرجة ورسمها ونقلها وتنظيفها قبل التصدير إلى أوتوكاد."), icon: "pencil.and.outline")
            }
        case .scale:
            hintCard(marks.count < 2
                     ? tr("Tap the two ends of a distance you know (a wall, a door, a dimension line).",
                          "اضغط على طرفي مسافة تعرف طولها (حائط أو باب أو خط أبعاد).")
                     : tr("Enter the real distance.", "اكتب المسافة الحقيقية."), icon: "arrow.left.and.right")
        case .measure:
            measureCard(drawing)
        }
    }

    private func hintCard(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func measureCard(_ drawing: CADDrawing) -> some View {
        let length = CADDrawing.length(closeArea && marks.count >= 3 ? marks + [marks[0]] : marks)
        let area = CADDrawing.area(marks)
        return VStack(alignment: .leading, spacing: 8) {
            if marks.isEmpty {
                Text(tr("Tap points on the drawing; they snap to line ends.", "اضغط نقاطًا على الرسم؛ تلتصق بأطراف الخطوط."))
                    .font(.footnote)
            } else {
                HStack(spacing: 16) {
                    valueBlock(tr("Length", "الطول"), lengthText(length, drawing))
                    if closeArea, marks.count >= 3 { valueBlock(tr("Area", "المساحة"), areaText(area, drawing)) }
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 8) {
                Toggle(tr("Closed area", "مساحة مغلقة"), isOn: $closeArea)
                    .toggleStyle(.button)
                    .font(.footnote)
                Spacer(minLength: 0)
                Button(tr("Undo", "تراجع"), systemImage: "arrow.uturn.backward") {
                    if !marks.isEmpty { marks.removeLast() }
                }
                .font(.footnote)
                .disabled(marks.isEmpty)
                Button(tr("Clear", "مسح"), systemImage: "xmark.circle") { marks = [] }
                    .font(.footnote)
                    .disabled(marks.isEmpty)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func valueBlock(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
        }
    }

    private func lengthText(_ units: Double, _ drawing: CADDrawing) -> String {
        guard let m = drawing.metres(units) else {
            return String(format: "%.1f ", units) + tr("units", "وحدة")
        }
        return m < 1 ? String(format: "%.1f cm", m * 100) : String(format: "%.2f m", m)
    }

    private func areaText(_ units: Double, _ drawing: CADDrawing) -> String {
        guard let m = drawing.metresPerUnit else { return String(format: "%.0f ", units) + tr("sq. units", "وحدة²") }
        return String(format: "%.2f m²", units * m * m)
    }

    private func applyDistance() {
        guard var d = drawing, marks.count == 2 else { return }
        let text = distanceInput.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "٫", with: ".")
        let units = (marks[1] - marks[0]).length
        guard let metres = Double(text.trimmingCharacters(in: .whitespaces)), metres > 0, units > 0 else {
            message = tr("Enter the distance in metres, e.g. 3.25", "اكتب المسافة بالمتر، مثلًا 3.25")
            return
        }
        d.calibrate(units: units, metres: metres)
        persist(d)
        marks = []
        tool = .measure
    }

    // MARK: - Sheets

    private var sheetsLayer: some View {
        Color.clear
            .sheet(isPresented: $showLayers) { layersSheet }
            .fullScreenCover(isPresented: $showing3D) {
                if let drawing {
                    Drawing3DScreen(drawing: drawing) { updated in persist(updated) }
                }
            }
            .fullScreenCover(isPresented: $editing) {
                if let drawing {
                    DrawingEditorScreen(folder: folder, drawing: drawing, underlay: underlay, viewport: viewport) { edited in
                        self.drawing = edited
                        paths = DrawingPaths.build(edited)
                        snapPoints = edited.snapPoints(visibleOnly: false)
                        onChange()
                    }
                }
            }
            .sheet(isPresented: $showScale) { scaleSheet }
            .sheet(item: $shared) { files in ShareSheet(items: files.urls) }
            .alert(tr("Real distance", "المسافة الحقيقية"), isPresented: $askDistance) {
                TextField(tr("In metres, e.g. 3.25", "بالمتر، مثلًا 3.25"), text: $distanceInput)
                    .keyboardType(.decimalPad)
                Button(tr("Set the scale", "اضبط المقياس")) { applyDistance() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) { marks = [] }
            } message: {
                Text(tr("How long is the distance between the two points, in metres?",
                        "كم طول المسافة بين النقطتين بالمتر؟"))
            }
            .alert(tr("Rename drawing", "إعادة تسمية المخطط"), isPresented: $renaming) {
                TextField(tr("Name", "الاسم"), text: $nameInput)
                Button(tr("Save", "حفظ")) { rename() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
            .alert(tr("Drawing", "المخطط"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(message ?? "")
            }
    }

    private var layersSheet: some View {
        NavigationStack {
            List {
                if underlay != nil {
                    Section {
                        Toggle(tr("Picture under the lines", "الصورة تحت الخطوط"), isOn: $showUnderlay)
                    }
                }
                Section {
                    if let drawing {
                        ForEach(drawing.layers) { layer in
                            Toggle(isOn: layerBinding(layer.id)) {
                                HStack(spacing: 10) {
                                    Circle().fill(layerColor(layer)).frame(width: 14, height: 14)
                                    Text(layer.id).lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text(tr("Layers", "الطبقات"))
                } footer: {
                    Text(tr("Hidden layers are left out of measuring and of the PDF and image exports.",
                            "الطبقات المخفية لا تُستخدم في القياس ولا تظهر في تصدير PDF والصورة."))
                }
            }
            .navigationTitle(tr("Layers", "الطبقات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(tr("Show all", "إظهار الكل")) { setAllLayers(true) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "تم")) { showLayers = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func layerColor(_ layer: CADDrawing.Layer) -> Color {
        let c = CADDrawing.color(aci: layer.aci)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    private func layerBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { drawing?.layer(id)?.visible ?? true }, set: { visible in
            guard var d = drawing, let i = d.layers.firstIndex(where: { $0.id == id }) else { return }
            d.layers[i].visible = visible
            persist(d)
            snapPoints = d.snapPoints()
        })
    }

    private func setAllLayers(_ visible: Bool) {
        guard var d = drawing else { return }
        for i in d.layers.indices { d.layers[i].visible = visible }
        persist(d)
        snapPoints = d.snapPoints()
    }

    private var scaleSheet: some View {
        NavigationStack {
            List {
                Section {
                    Text(drawing?.scaleText ?? "").font(.headline)
                } header: {
                    Text(tr("Now", "الحالي"))
                }
                Section {
                    Button {
                        showScale = false
                        setTool(.scale)
                    } label: {
                        Label(tr("Pick two points of known distance", "اختر نقطتين بينهما مسافة معروفة"), systemImage: "hand.tap")
                    }
                } footer: {
                    Text(tr("The most reliable way: tap the ends of a wall or a dimension line and type its real length.",
                            "أدق طريقة: اضغط طرفي حائط أو خط أبعاد واكتب طوله الحقيقي."))
                }
                if let drawing, drawing.source == .pdf || drawing.source == .scan {
                    Section {
                        ForEach([20.0, 25, 50, 75, 100, 125, 150, 200, 250, 500, 1000], id: \.self) { paper in
                            Button("1:" + CADDrawing.number(paper)) { setPaperScale(paper) }
                        }
                    } header: {
                        Text(tr("Printed scale of the PDF", "مقياس الرسم المطبوع في ملف PDF"))
                    } footer: {
                        Text(tr("Only when the PDF is at its real paper size.", "فقط إذا كان ملف PDF بمقاس الورق الحقيقي."))
                    }
                }
                if let drawing, drawing.source == .dxf {
                    Section {
                        ForEach(Self.unitNames, id: \.self) { name in
                            Button(name) { setUnits(Self.unitMetres[name] ?? 0.001) }
                        }
                    } header: {
                        Text(tr("Drawing units", "وحدات الرسم"))
                    }
                }
            }
            .navigationTitle(tr("Scale", "المقياس"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "تم")) { showScale = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private static let unitNames = ["mm", "cm", "m", "inch", "ft"]
    private static let unitMetres: [String: Double] = ["mm": 0.001, "cm": 0.01, "m": 1, "inch": 0.0254, "ft": 0.3048]

    private func setPaperScale(_ paper: Double) {
        guard var d = drawing else { return }
        d.setScale(metresPerUnit: CADDrawing.pdfMetresPerPoint(paperScale: paper), source: .paperScale, paperScale: paper)
        persist(d)
        showScale = false
    }

    private func setUnits(_ metres: Double) {
        guard var d = drawing else { return }
        d.setScale(metresPerUnit: metres, source: .fileUnits)
        persist(d)
        showScale = false
    }

    private func rename() {
        let name = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var d = drawing, !name.isEmpty else { return }
        folder = DrawingLibrary.rename(&d, to: name, folder: folder)
        drawing = d
        onChange()
    }

    private func export(_ kind: DrawingExport.Kind) {
        guard let drawing else { return }
        exporting = kind
        let image = underlay
        Task.detached(priority: .userInitiated) {
            let result = Result { try DrawingExport.make(kind, drawing: drawing, underlay: image) }
            await MainActor.run {
                exporting = nil
                switch result {
                case .success(let url): shared = SharedFiles(urls: [url])
                case .failure(let error): message = tr("Export failed: ", "تعذّر التصدير: ") + error.localizedDescription
                }
            }
        }
    }
}
