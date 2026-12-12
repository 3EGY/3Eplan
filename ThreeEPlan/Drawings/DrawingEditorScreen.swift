import SwiftUI
import UIKit

/// Full editing of a drawing, above all one traced from a picture, to make it a clean AutoCAD drawing:
/// select, move, rotate, copy and paste, erase with a brush, and draw lines, rectangles, circles and texts with
/// snapping, ortho and typed lengths. One finger works the tool; two fingers move and zoom.
struct DrawingEditorScreen: View {
    let underlay: UIImage?
    var onDone: (CADDrawing) -> Void

    @StateObject private var editor: DrawingEditor
    @Environment(\.dismiss) private var dismiss
    @State private var viewport: DrawingViewport
    @State private var size: CGSize = .zero
    @AppStorage("drawingEditor.pictureOpacity") private var pictureOpacity = 0.35
    @State private var textInput = ""
    @State private var askLength = false
    @State private var lengthInput = ""
    @State private var angleInput = ""
    @State private var askAngle = false
    @State private var askLayer = false
    @State private var layerInput = ""
    @State private var showLayers = false
    @State private var closing = false

    init(folder: URL, drawing: CADDrawing, underlay: UIImage?, viewport: DrawingViewport, onDone: @escaping (CADDrawing) -> Void) {
        self.underlay = underlay
        self.onDone = onDone
        _editor = StateObject(wrappedValue: DrawingEditor(drawing: drawing, folder: folder))
        _viewport = State(initialValue: viewport)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack {
                    DrawingEditCanvas(editor: editor, underlay: underlay, pictureOpacity: pictureOpacity, viewport: viewport)
                    EditorTouchLayer(viewport: $viewport,
                                     onTap: { point, area in tapped(point, area) },
                                     onDrag: { phase, point, area in dragged(phase, point, area) },
                                     onHover: { point, area in hovered(point, area) },
                                     onSecondaryClick: { point, area in rightClicked(point, area) },
                                     onPencilTap: { editor.toggleEraser() },
                                     onPencilSeen: { if !editor.pencilActive { editor.pencilActive = true } })
                }
                .onAppear {
                    size = geo.size
                    if viewport.scale <= 0 { viewport = DrawingViewport.fit(editor.drawing.bounds, in: geo.size) }
                }
                .onChange(of: geo.size) { _, newSize in size = newSize }
            }
            .background(Color.white)
            .overlay(alignment: .top) { hintBar }
            .overlay(alignment: .bottom) { bottomOverlay }
            .background(shortcuts)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    actionBar
                    toolBar
                }
                .background(.bar)
            }
            .navigationTitle(tr("Edit drawing", "تحرير المخطط"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .background(dialogs)
        }
        .interactiveDismissDisabled()
    }

    // MARK: - Touches

    private func tapped(_ point: CGPoint, _ area: CGSize) {
        guard viewport.scale > 0 else { return }
        editor.tap(at: viewport.drawing(point, in: area), upp: 1 / viewport.scale)
        if editor.textPoint != nil { textInput = "" }
    }

    private func dragged(_ phase: EditorTouchLayer.Phase, _ point: CGPoint, _ area: CGSize) {
        guard viewport.scale > 0 else { return }
        let p = viewport.drawing(point, in: area)
        let upp = 1 / viewport.scale
        switch phase {
        case .began: editor.dragBegan(at: p, upp: upp)
        case .changed: editor.dragChanged(to: p, upp: upp)
        case .ended: editor.dragEnded(at: p, upp: upp)
        case .cancelled: editor.dragCancelled()
        }
    }

    private func hovered(_ point: CGPoint?, _ area: CGSize) {
        guard viewport.scale > 0 else { return }
        if let point {
            editor.pointerMoved(to: viewport.drawing(point, in: area), upp: 1 / viewport.scale)
        } else {
            editor.pointerLeft()
        }
    }

    private func rightClicked(_ point: CGPoint, _ area: CGSize) {
        guard viewport.scale > 0 else { return }
        editor.secondaryClick(at: viewport.drawing(point, in: area), upp: 1 / viewport.scale)
    }

    /// The details of what is selected, and undo and redo
    private var bottomOverlay: some View {
        VStack(alignment: .leading, spacing: 0) {
            undoRedo
            if editor.tool == .select, !editor.selection.isEmpty, editor.moveDelta == nil {
                DrawingDetailsPanel(rows: editor.details)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Big undo and redo arrows over the drawing
    private var undoRedo: some View {
        HStack(spacing: 0) {
            Button { editor.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 50, height: 46)
            }
            .disabled(!editor.canUndo)
            .accessibilityLabel(tr("Undo", "تراجع"))
            Divider().frame(height: 26)
            Button { editor.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 50, height: 46)
            }
            .disabled(!editor.canRedo)
            .accessibilityLabel(tr("Redo", "إعادة"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(12)
    }

    /// Keyboard shortcuts for a keyboard on iPad (and Mac): AutoCAD-like letters for the tools
    private var shortcuts: some View {
        ZStack {
            Group {
                Button("") { editor.undo() }.keyboardShortcut("z", modifiers: .command)
                Button("") { editor.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
                Button("") { editor.copySelection() }.keyboardShortcut("c", modifiers: .command)
                Button("") { editor.cutSelection() }.keyboardShortcut("x", modifiers: .command)
                Button("") { editor.paste(at: screenCentre) }.keyboardShortcut("v", modifiers: .command)
                Button("") {
                    editor.duplicate(offset: Vec2(24 / max(viewport.scale, 1e-9), -24 / max(viewport.scale, 1e-9)))
                }.keyboardShortcut("d", modifiers: .command)
                Button("") { editor.selectAll() }.keyboardShortcut("a", modifiers: .command)
                Button("") { editor.deleteSelection() }.keyboardShortcut(.delete, modifiers: [])
                Button("") { editor.cancelAction() }.keyboardShortcut(.escape, modifiers: [])
                Button("") { editor.finishOrDeselect() }.keyboardShortcut(.return, modifiers: [])
            }
            Group {
                Button("") { editor.tool = .select }.keyboardShortcut("v", modifiers: [])
                Button("") { editor.tool = .line }.keyboardShortcut("l", modifiers: [])
                Button("") { editor.tool = .rectangle }.keyboardShortcut("r", modifiers: [])
                Button("") { editor.tool = .circle }.keyboardShortcut("c", modifiers: [])
                Button("") { editor.tool = .text }.keyboardShortcut("t", modifiers: [])
                Button("") { editor.tool = .erase }.keyboardShortcut("e", modifiers: [])
                Button("") { editor.ortho.toggle() }.keyboardShortcut("o", modifiers: [])
                Button("") { editor.snapOn.toggle() }.keyboardShortcut("s", modifiers: [])
                Button("") { viewport = DrawingViewport.fit(editor.drawing.bounds, in: size) }.keyboardShortcut("0", modifiers: .command)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The drawing point in the middle of the screen
    private var screenCentre: Vec2 { viewport.center }

    // MARK: - Bars

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("Done", "تم")) { close() }
                .fontWeight(.semibold)
                .disabled(closing)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Section(tr("Draw on layer", "الرسم على طبقة")) {
                    ForEach(editor.drawing.layers) { layer in
                        Button {
                            editor.currentLayer = layer.id
                        } label: {
                            if layer.id == editor.currentLayer {
                                Label(layer.id, systemImage: "checkmark")
                            } else {
                                Text(layer.id)
                            }
                        }
                    }
                    Button(tr("New layer…", "طبقة جديدة…"), systemImage: "plus") {
                        layerInput = ""
                        askLayer = true
                    }
                    Button(tr("All layers: show, hide, move…", "كل الطبقات: إظهار وإخفاء ونقل…"), systemImage: "square.3.layers.3d") { showLayers = true }
                }
                if underlay != nil {
                    Section(tr("Picture under the lines", "الصورة تحت الخطوط")) {
                        ForEach([0.0, 0.2, 0.35, 0.6, 1.0], id: \.self) { value in
                            Button {
                                pictureOpacity = value
                            } label: {
                                let title = value == 0 ? tr("Hidden", "مخفية") : "\(Int(value * 100))%"
                                if abs(pictureOpacity - value) < 0.01 {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                }
                Button(tr("Fit to screen", "ملء الشاشة"), systemImage: "arrow.up.left.and.arrow.down.right") {
                    viewport = DrawingViewport.fit(editor.drawing.bounds, in: size)
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
            }
        }
    }

    private var hintBar: some View {
        VStack(spacing: 6) {
            Text(editor.tool.hint)
                .font(.caption)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .allowsHitTesting(false)
            if editor.pencilActive {
                Label(tr("Pencil draws, a finger moves the view, double-tap the pencil for the eraser",
                         "القلم يرسم، والإصبع يحرّك المخطط، والنقر المزدوج على القلم للممحاة"), systemImage: "applepencil")
                    .font(.caption2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
                    .allowsHitTesting(false)
            }
            if editor.tool != .erase && editor.tool != .text {
                HStack(spacing: 8) {
                    chip(tr("Snap", "التقاط"), icon: "scope", on: editor.snapOn) { editor.snapOn.toggle() }
                    chip(tr("Ortho", "تعامد"), icon: "angle", on: editor.ortho) { editor.ortho.toggle() }
                    Label(editor.currentLayer, systemImage: "square.3.layers.3d")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func chip(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Material.regularMaterial), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var toolBar: some View {
        HStack(spacing: 4) {
            ForEach(DrawingTool.allCases) { tool in
                Button {
                    editor.tool = tool
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tool.icon).font(.system(size: 18, weight: .semibold))
                        Text(tool.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(editor.tool == tool ? Color.white : Color.accentColor)
                    .background(editor.tool == tool ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                switch editor.tool {
                case .select: selectActions
                case .line, .rectangle, .circle: drawActions
                case .text: EmptyView()
                case .erase: eraseActions
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        Divider()
    }

    @ViewBuilder
    private var selectActions: some View {
        if editor.selection.isEmpty {
            action(tr("Select all", "تحديد الكل"), icon: "checkmark.circle") { editor.selectAll() }
            if editor.clipboardCount > 0 {
                action(tr("Paste", "لصق"), icon: "doc.on.clipboard") { editor.paste(at: screenCentre) }
            }
            action(tr("Layers", "الطبقات"), icon: "square.3.layers.3d") { showLayers = true }
            action(tr("Clean up all lines", "تنظيف كل الخطوط"), icon: "wand.and.stars") { editor.cleanUp() }
        } else {
            Text(tr("\(editor.selection.count) selected", "\(editor.selection.count) محدد"))
                .font(.caption.weight(.bold))
                .padding(.horizontal, 6)
            action(tr("Copy", "نسخ"), icon: "doc.on.doc") { editor.copySelection() }
            action(tr("Cut", "قص"), icon: "scissors") { editor.cutSelection() }
            if editor.clipboardCount > 0 {
                action(tr("Paste", "لصق"), icon: "doc.on.clipboard") { editor.paste(at: screenCentre) }
            }
            action(tr("Duplicate", "تكرار"), icon: "plus.square.on.square") {
                editor.duplicate(offset: Vec2(24 / max(viewport.scale, 1e-9), -24 / max(viewport.scale, 1e-9)))
            }
            action(tr("Turn left 90°", "تدوير يسار 90°"), icon: "rotate.left") { editor.rotateSelection(90) }
            action(tr("Turn right 90°", "تدوير يمين 90°"), icon: "rotate.right") { editor.rotateSelection(-90) }
            action(tr("Angle…", "زاوية…"), icon: "angle") {
                angleInput = ""
                askAngle = true
            }
            if editor.cornerPair != nil {
                action(tr("Join corner", "وصل الركن"), icon: "arrow.turn.down.right") { editor.joinCorner() }
            }
            action(tr("Clean up", "تنظيف"), icon: "wand.and.stars") { editor.cleanUp() }
            Menu {
                ForEach(editor.drawing.layers) { layer in
                    Button(layer.id) { editor.moveSelection(to: layer.id) }
                }
            } label: {
                actionLabel(tr("To layer", "إلى طبقة"), icon: "square.3.layers.3d")
            }
            action(tr("Make stairs", "درج"), icon: "figure.stairs") { editor.makeStairs() }
            action(tr("Delete", "حذف"), icon: "trash", role: .destructive) { editor.deleteSelection() }
            action(tr("Deselect", "إلغاء التحديد"), icon: "xmark.circle") { editor.selection = [] }
        }
    }

    @ViewBuilder
    private var drawActions: some View {
        if editor.draft.isEmpty {
            Text(editor.tool == .line ? tr("Tap the first point", "اضغط النقطة الأولى")
                 : editor.tool == .circle ? tr("Tap the centre", "اضغط المركز") : tr("Tap the first corner", "اضغط الركن الأول"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            if editor.tool == .line {
                action(tr("Finish", "إنهاء"), icon: "checkmark") { editor.finishLine() }
                if editor.draft.count >= 3 {
                    action(tr("Close", "إغلاق"), icon: "point.3.connected.trianglepath.dotted") { editor.closeLine() }
                }
            }
            if editor.tool != .rectangle {
                action(editor.tool == .circle ? tr("Radius…", "نصف القطر…") : tr("Length…", "الطول…"), icon: "ruler") {
                    lengthInput = ""
                    angleInput = ""
                    askLength = true
                }
            }
            action(tr("Cancel", "إلغاء"), icon: "xmark") { editor.resetDraft() }
        }
    }

    @ViewBuilder
    private var eraseActions: some View {
        Picker("", selection: $editor.eraseWhole) {
            Text(tr("Parts", "أجزاء")).tag(false)
            Text(tr("Whole lines", "خطوط كاملة")).tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: 190)
        Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.secondary)
        Slider(value: $editor.brush, in: 6...60)
            .frame(width: 150)
        Image(systemName: "circle.fill").font(.system(size: 20)).foregroundStyle(.secondary)
    }

    private func action(_ title: String, icon: String, role: ButtonRole? = nil, perform: @escaping () -> Void) -> some View {
        Button(role: role, action: perform) { actionLabel(title, icon: icon, destructive: role == .destructive) }
            .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, icon: String, destructive: Bool = false) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(destructive ? Color.red : Color.accentColor)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }

    // MARK: - Questions

    private var unitWord: String {
        editor.drawing.metresPerUnit == nil ? tr("drawing units", "وحدات الرسم") : tr("metres", "متر")
    }

    private var dialogs: some View {
        Color.clear
            .alert(tr("Text", "نص"), isPresented: Binding(get: { editor.textPoint != nil }, set: { if !$0 { editor.textPoint = nil } })) {
                TextField(tr("Text", "النص"), text: $textInput)
                Button(tr("Add", "إضافة")) { editor.addText(textInput) }
                Button(tr("Cancel", "إلغاء"), role: .cancel) { editor.textPoint = nil }
            }
            .alert(editor.tool == .circle ? tr("Radius", "نصف القطر") : tr("Length and angle", "الطول والزاوية"), isPresented: $askLength) {
                TextField(unitWord, text: $lengthInput).keyboardType(.decimalPad)
                if editor.tool == .line {
                    TextField(tr("Angle in degrees (0 = right, 90 = up)", "الزاوية بالدرجات (0 = يمين، 90 = أعلى)"), text: $angleInput)
                        .keyboardType(.numbersAndPunctuation)
                }
                Button(tr("Draw", "ارسم")) { applyLength() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("In \(unitWord).", "الوحدة: \(unitWord)."))
            }
            .alert(tr("Turn by an angle", "تدوير بزاوية"), isPresented: $askAngle) {
                TextField(tr("Degrees, counter-clockwise", "درجات، عكس عقارب الساعة"), text: $angleInput)
                    .keyboardType(.numbersAndPunctuation)
                Button(tr("Turn", "تدوير")) {
                    if let degrees = Self.number(angleInput) { editor.rotateSelection(degrees) }
                }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
            .alert(tr("New layer", "طبقة جديدة"), isPresented: $askLayer) {
                TextField(tr("Layer name", "اسم الطبقة"), text: $layerInput)
                Button(tr("Add", "إضافة")) { editor.newLayer(layerInput) }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("New lines, rectangles, circles and texts go on it.", "الخطوط والمستطيلات والدوائر والنصوص الجديدة تُرسم عليها."))
            }
            .alert(tr("Drawing", "المخطط"), isPresented: Binding(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(editor.message ?? "")
            }
            .sheet(isPresented: $showLayers) { layersSheet }
    }

    private var layersSheet: some View {
        DrawingLayersSheet(drawing: editor.drawing, change: { edit in editor.changeLayers(edit) }, current: editor.currentLayer,
                           onCurrent: { editor.currentLayer = $0 }, onSelect: { editor.selectLayer($0) }) {
            EmptyView()
        }
    }

    private static func number(_ text: String) -> Double? {
        let clean = text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "٫", with: ".")
            .trimmingCharacters(in: .whitespaces)
        return Double(clean)
    }

    private func applyLength() {
        guard let typed = Self.number(lengthInput), typed > 0 else { return }
        let units: Double = editor.drawing.metresPerUnit.map { typed / $0 } ?? typed
        let degrees: Double
        if let angle = Self.number(angleInput) {
            degrees = angle
        } else if editor.draft.count >= 2 {
            degrees = DrawingEdit.angle(from: editor.draft[editor.draft.count - 2], to: editor.draft[editor.draft.count - 1])
        } else {
            degrees = 0
        }
        editor.addTyped(length: units, degrees: degrees)
    }

    private func close() {
        closing = true
        Task {
            await editor.saveNow()
            onDone(editor.drawing)
            dismiss()
        }
    }
}

// MARK: - Canvas

/// The drawing being edited, with what is selected, being drawn, moved or erased on top
private struct DrawingEditCanvas: View {
    @ObservedObject var editor: DrawingEditor
    let underlay: UIImage?
    let pictureOpacity: Double
    let viewport: DrawingViewport

    var body: some View {
        Canvas { context, size in
            render(context, size)
        }
    }

    private func render(_ context: GraphicsContext, _ size: CGSize) {
        guard viewport.scale > 0 else { return }
        let drawing = editor.drawing
        if pictureOpacity > 0, let underlay, let r = drawing.underlayRect, r.count == 4 {
            let topLeft = viewport.screen(Vec2(r[0], r[1] + r[3]), in: size)
            let rect = CGRect(x: topLeft.x, y: topLeft.y, width: r[2] * viewport.scale, height: r[3] * viewport.scale)
            var faded = context
            faded.opacity = pictureOpacity
            faded.draw(Image(uiImage: underlay), in: rect)
        }
        let visible = drawing.visibleLayerIds
        var lines = context
        lines.concatenate(viewport.transform(in: size))
        let width = 1.2 / viewport.scale
        for layer in editor.paths.layers where visible.contains(layer.id) {
            lines.stroke(layer.path, with: .color(layer.color), lineWidth: width)
        }
        drawTexts(context, size, visible: visible)
        drawSelection(lines, width: width)
        drawBox(context, size)
        drawDraft(context, size)
        drawEraser(context, size)
        if let s = editor.snapped {
            let q = viewport.screen(s, in: size)
            let square = Path(CGRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14))
            context.stroke(square, with: .color(.orange), lineWidth: 2.5)
        }
    }

    private func drawTexts(_ context: GraphicsContext, _ size: CGSize, visible: Set<String>) {
        var drawn = 0
        let colors = Dictionary(editor.paths.layers.map { ($0.id, $0.color) }, uniquingKeysWith: { a, _ in a })
        for e in editor.paths.texts where visible.contains(e.layer) {
            guard drawn < 600, let value = e.text, let at = e.vertices.first else { continue }
            let height = e.textHeight * viewport.scale
            guard height >= 5, height < 400 else { continue }
            let p = viewport.screen(at, in: size)
            guard p.x > -400, p.y > -100, p.x < size.width + 100, p.y < size.height + 100 else { continue }
            var c = context
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .degrees(-e.textRotation))
            c.draw(Text(value).font(.system(size: height)).foregroundColor(colors[e.layer] ?? .black), at: .zero, anchor: .bottomLeading)
            drawn += 1
        }
    }

    private func drawSelection(_ lines: GraphicsContext, width: Double) {
        guard !editor.selection.isEmpty else { return }
        var path = Path()
        let entities = editor.drawing.entities
        for i in editor.selection where entities.indices.contains(i) {
            let e = entities[i]
            if e.kind == .text {
                guard let at = e.vertices.first else { continue }
                let h = max(e.textHeight, 8 * width)
                let w = h * 0.6 * Double(max(e.text?.count ?? 1, 1))
                path.addRect(CGRect(x: at.x, y: at.y, width: w, height: h))
                continue
            }
            let points: [Vec2] = (e.kind == .arc || e.kind == .circle) ? e.arcPoints() : e.vertices
            guard points.count >= 2 else { continue }
            path.move(to: CGPoint(x: points[0].x, y: points[0].y))
            for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
            if e.closed == true { path.closeSubpath() }
        }
        var c = lines
        if let d = editor.moveDelta { c.translateBy(x: d.x, y: d.y) }
        c.stroke(path, with: .color(Color.accentColor.opacity(0.9)), style: StrokeStyle(lineWidth: width * 3, lineCap: .round, lineJoin: .round))
    }

    private func drawBox(_ context: GraphicsContext, _ size: CGSize) {
        guard let box = editor.box else { return }
        let a = viewport.screen(box.start, in: size)
        let b = viewport.screen(box.end, in: size)
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let crossing = box.end.x < box.start.x
        let color: Color = crossing ? .green : .blue
        context.fill(Path(rect), with: .color(color.opacity(0.08)))
        context.stroke(Path(rect), with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: crossing ? [6, 4] : []))
    }

    private func drawDraft(_ context: GraphicsContext, _ size: CGSize) {
        let draft = editor.draft
        guard !draft.isEmpty else { return }
        let points = draft.map { viewport.screen($0, in: size) }
        let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [6, 4])
        if let hover = editor.hover {
            let h = viewport.screen(hover, in: size)
            let last = points[points.count - 1]
            switch editor.tool {
            case .rectangle:
                let rect = CGRect(x: min(last.x, h.x), y: min(last.y, h.y), width: abs(h.x - last.x), height: abs(h.y - last.y))
                context.stroke(Path(rect), with: .color(.orange), style: style)
            case .circle:
                let r = hypot(h.x - last.x, h.y - last.y)
                context.stroke(Path(ellipseIn: CGRect(x: last.x - r, y: last.y - r, width: 2 * r, height: 2 * r)), with: .color(.orange), style: style)
            default:
                var path = Path()
                path.move(to: last)
                path.addLine(to: h)
                context.stroke(path, with: .color(.orange), style: style)
            }
            context.fill(Path(ellipseIn: CGRect(x: h.x - 4, y: h.y - 4, width: 8, height: 8)), with: .color(.orange))
        }
        for p in points {
            let dot = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            context.fill(dot, with: .color(.white))
            context.stroke(dot, with: .color(.orange), lineWidth: 2.5)
        }
    }

    private func drawEraser(_ context: GraphicsContext, _ size: CGSize) {
        let stroke = editor.stroke
        guard let last = stroke.last else { return }
        let points = stroke.map { viewport.screen($0, in: size) }
        let radius = CGFloat(editor.brush)
        if points.count >= 2 {
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(Color.red.opacity(0.18)), style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round))
        }
        let q = viewport.screen(last, in: size)
        context.stroke(Path(ellipseIn: CGRect(x: q.x - radius, y: q.y - radius, width: radius * 2, height: radius * 2)),
                       with: .color(.red), lineWidth: 1.5)
    }
}

// MARK: - Touches

/// One finger goes to the tool (tap or drag); two fingers move the view and pinching zooms it.
/// A one-finger drag is called off when a second finger comes down.
/// Apple Pencil: once it is used, the pencil works the tool and one finger moves the view; double-tapping the pencil
/// switches to the eraser. Mouse and trackpad: click and drag work the tool, scrolling moves the view, ⌘ + scroll and
/// pinching zoom, right click finishes or picks, and the pointer shows where a click would land.
struct EditorTouchLayer: UIViewRepresentable {
    enum Phase { case began, changed, ended, cancelled }

    @Binding var viewport: DrawingViewport
    var onTap: (CGPoint, CGSize) -> Void
    var onDrag: (Phase, CGPoint, CGSize) -> Void
    var onHover: (CGPoint?, CGSize) -> Void = { _, _ in }
    var onSecondaryClick: (CGPoint, CGSize) -> Void = { _, _ in }
    var onPencilTap: () -> Void = {}
    var onPencilSeen: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let c = context.coordinator
        let toolTouches: [NSNumber] = [UITouch.TouchType.direct, .pencil, .indirectPointer].map { NSNumber(value: $0.rawValue) }

        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.allowedTouchTypes = toolTouches
        let rightClick = UITapGestureRecognizer(target: c, action: #selector(Coordinator.rightClicked(_:)))
        rightClick.buttonMaskRequired = .secondary
        rightClick.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        let one = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.dragged(_:)))
        one.maximumNumberOfTouches = 1
        one.allowedTouchTypes = toolTouches
        let two = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.panned(_:)))
        two.minimumNumberOfTouches = 2
        two.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinched(_:)))
        // Mouse wheel and two fingers on a trackpad: no touches, only scrolling
        let scroll = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        let hover = UIHoverGestureRecognizer(target: c, action: #selector(Coordinator.hovered(_:)))

        for g in [tap, one, two, pinch, scroll, rightClick] as [UIGestureRecognizer] { g.delegate = c }
        c.oneFinger = one
        for g in [tap, rightClick, one, two, pinch, scroll, hover] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }

        let pencil = UIPencilInteraction()
        pencil.delegate = c
        view.addInteraction(pencil)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        var parent: EditorTouchLayer
        weak var oneFinger: UIPanGestureRecognizer?
        private var start: DrawingViewport?
        private var translation: CGSize = .zero
        private var scale: CGFloat = 1
        private var anchor: CGPoint = .zero
        private var active = 0
        /// A pencil has been used here: a finger on its own then moves the view
        private var pencilSeen = false
        /// What touched last on the one-finger recognizer
        private var oneTouchType: UITouch.TouchType = .direct
        /// The current one-finger drag moves the view instead of working the tool
        private var fingerPans = false
        private var panStart: DrawingViewport?
        private var scrollStart: DrawingViewport?

        init(_ parent: EditorTouchLayer) {
            self.parent = parent
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.type == .pencil && !pencilSeen {
                pencilSeen = true
                parent.onPencilSeen()
            }
            if g === oneFinger { oneTouchType = touch.type }
            return true
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            parent.onTap(g.location(in: v), v.bounds.size)
        }

        @objc func rightClicked(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            parent.onSecondaryClick(g.location(in: v), v.bounds.size)
        }

        @objc func dragged(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            if g.state == .began {
                fingerPans = pencilSeen && oneTouchType == .direct
                panStart = parent.viewport
            }
            if fingerPans {
                let t = g.translation(in: v)
                if let s = panStart, g.state == .began || g.state == .changed {
                    parent.viewport = s.panned(CGSize(width: t.x, height: t.y))
                }
                if g.state != .began && g.state != .changed {
                    fingerPans = false
                    panStart = nil
                }
                return
            }
            let phase: Phase
            switch g.state {
            case .began: phase = .began
            case .changed: phase = .changed
            case .ended: phase = .ended
            default: phase = .cancelled
            }
            parent.onDrag(phase, g.location(in: v), v.bounds.size)
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let t = g.translation(in: v)
            update(g.state, size: v.bounds.size) { translation = CGSize(width: t.x, height: t.y) }
        }

        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            guard let v = g.view else { return }
            if g.state == .began, active == 0 || anchor == .zero { anchor = g.location(in: v) }
            update(g.state, size: v.bounds.size) { scale = g.scale }
        }

        /// Scrolling moves the view; with ⌘ or Ctrl held it zooms about the pointer
        @objc func scrolled(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            switch g.state {
            case .began:
                scrollStart = parent.viewport
            case .changed:
                guard let s = scrollStart else { return }
                let t = g.translation(in: v)
                if g.modifierFlags.contains(.command) || g.modifierFlags.contains(.control) {
                    let factor = Double(exp(-t.y / 240))
                    parent.viewport = s.zoomed(factor, anchor: g.location(in: v), in: v.bounds.size)
                } else {
                    parent.viewport = s.panned(CGSize(width: t.x, height: t.y))
                }
            default:
                scrollStart = nil
            }
        }

        @objc func hovered(_ g: UIHoverGestureRecognizer) {
            guard let v = g.view else { return }
            switch g.state {
            case .began, .changed: parent.onHover(g.location(in: v), v.bounds.size)
            default: parent.onHover(nil, v.bounds.size)
            }
        }

        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            guard UIPencilInteraction.preferredTapAction != .ignore else { return }
            parent.onPencilTap()
        }

        private func update(_ state: UIGestureRecognizer.State, size: CGSize, _ change: () -> Void) {
            switch state {
            case .began:
                if active == 0 {
                    start = parent.viewport
                    translation = .zero
                    scale = 1
                    // A second finger: the one-finger drag stops being a tool drag
                    if let one = oneFinger, one.state == .began || one.state == .changed {
                        one.isEnabled = false
                        one.isEnabled = true
                    }
                }
                active += 1
                change()
            case .changed:
                change()
            default:
                active = max(0, active - 1)
                if active == 0 {
                    start = nil
                    translation = .zero
                    scale = 1
                    anchor = .zero
                }
                return
            }
            guard let start else { return }
            parent.viewport = start.zoomed(Double(scale), anchor: anchor, in: size).panned(translation)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
