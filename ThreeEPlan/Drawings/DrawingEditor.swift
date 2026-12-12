import SwiftUI
import UIKit

/// The editor's tools
enum DrawingTool: String, CaseIterable, Identifiable {
    case select, line, rectangle, circle, text, erase

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return tr("Select", "تحديد")
        case .line: return tr("Line", "خط")
        case .rectangle: return tr("Rectangle", "مستطيل")
        case .circle: return tr("Circle", "دائرة")
        case .text: return tr("Text", "نص")
        case .erase: return tr("Eraser", "ممحاة")
        }
    }

    var icon: String {
        switch self {
        case .select: return "cursorarrow.rays"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .text: return "textformat"
        case .erase: return "eraser"
        }
    }

    var hint: String {
        switch self {
        case .select:
            return tr("Tap to select. Drag a line to move it. Drag on empty space: to the right picks what is inside, to the left what it touches. Two fingers move and zoom.",
                      "اضغط للتحديد. اسحب خطًا لنقله. اسحب في مكان فارغ: لليمين يحدد ما بداخل المستطيل، ولليسار ما يلمسه. إصبعان للتحريك والتكبير.")
        case .line:
            return tr("Tap or drag to draw lines one after another. Ends and middles snap. “Finish” ends the chain.",
                      "اضغط أو اسحب لرسم خطوط متتالية. الأطراف والمنتصفات تلتقط. «إنهاء» يوقف السلسلة.")
        case .rectangle:
            return tr("Tap two opposite corners, or drag from one to the other.", "اضغط ركنين متقابلين، أو اسحب من ركن للآخر.")
        case .circle:
            return tr("Tap the centre, then a point on the circle.", "اضغط المركز، ثم نقطة على الدائرة.")
        case .text:
            return tr("Tap where the text goes.", "اضغط حيث تريد كتابة النص.")
        case .erase:
            return tr("Drag over lines: only the parts you pass over are erased.", "اسحب فوق الخطوط: يُمسح فقط ما تمر عليه.")
        }
    }
}

/// The state of an edit: the drawing, what is selected, the tool and what it has placed so far, undo and redo.
/// Changes are saved a moment after they are made.
@MainActor
final class DrawingEditor: ObservableObject {
    @Published private(set) var drawing: CADDrawing
    @Published private(set) var paths: DrawingPaths
    @Published var selection: Set<Int> = []
    @Published var tool: DrawingTool = .select {
        didSet { resetDraft() }
    }
    /// Points placed by the line, rectangle or circle tool
    @Published private(set) var draft: [Vec2] = []
    /// Where the finger is while it drags a drawing tool
    @Published private(set) var hover: Vec2?
    /// The snap point the finger is on
    @Published private(set) var snapped: Vec2?
    /// Selection rectangle being dragged
    @Published private(set) var box: (start: Vec2, end: Vec2)?
    /// How far the selection is being dragged
    @Published private(set) var moveDelta: Vec2?
    /// The eraser's path while it is dragged
    @Published private(set) var stroke: [Vec2] = []
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var currentLayer: String
    /// Where a new text goes (asks for the words)
    @Published var textPoint: Vec2?
    @Published var message: String?
    @Published private(set) var clipboardCount = DrawingEditor.clipboard.count

    @Published var snapOn: Bool { didSet { UserDefaults.standard.set(snapOn, forKey: "drawingEditor.snap") } }
    @Published var ortho: Bool { didSet { UserDefaults.standard.set(ortho, forKey: "drawingEditor.ortho") } }
    /// Eraser radius in screen points
    @Published var brush: Double { didSet { UserDefaults.standard.set(brush, forKey: "drawingEditor.brush") } }
    /// The eraser takes away whole lines instead of the parts it passes over
    @Published var eraseWhole: Bool { didSet { UserDefaults.standard.set(eraseWhole, forKey: "drawingEditor.eraseWhole") } }

    /// Copied entities, shared by every drawing while the app is open
    private static var clipboard: [CADDrawing.Entity] = []

    let folder: URL
    private var undoStack: [CADDrawing] = []
    private var redoStack: [CADDrawing] = []
    private var snapPoints: [Vec2] = []
    private var saveTask: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var dirty = false

    // While dragging
    private var dragKind: DragKind = .none
    private var moveBase = Vec2(0, 0)
    private var moveTargets: [Vec2] = []
    private var eraseStart: CADDrawing?
    private var erased = false
    private var textSize = 1.0

    private enum DragKind { case none, move, box, erase, draw }

    init(drawing: CADDrawing, folder: URL) {
        self.drawing = drawing
        self.folder = folder
        paths = DrawingPaths.build(drawing)
        let defaults = UserDefaults.standard
        snapOn = defaults.object(forKey: "drawingEditor.snap") as? Bool ?? true
        ortho = defaults.bool(forKey: "drawingEditor.ortho")
        brush = defaults.object(forKey: "drawingEditor.brush") as? Double ?? 18
        eraseWhole = defaults.bool(forKey: "drawingEditor.eraseWhole")
        let firstVisible = drawing.layers.first { $0.visible }?.id
        currentLayer = firstVisible ?? drawing.layers.first?.id ?? "0"
        snapPoints = DrawingEdit.snapPoints(drawing)
    }

    // MARK: - Changing the drawing

    /// One step that Undo takes back
    func commit(_ change: (inout CADDrawing) -> Void) {
        let before = drawing
        var after = drawing
        change(&after)
        guard after != before else { return }
        undoStack.append(before)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack = []
        apply(after)
    }

    private func apply(_ d: CADDrawing) {
        drawing = d
        paths = DrawingPaths.build(d)
        snapPoints = DrawingEdit.snapPoints(d)
        selection = selection.filter { d.entities.indices.contains($0) }
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        scheduleSave()
    }

    func undo() {
        resetDraft()
        guard let last = undoStack.popLast() else { return }
        redoStack.append(drawing)
        selection = []
        apply(last)
    }

    func redo() {
        resetDraft()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(drawing)
        selection = []
        apply(next)
    }

    private func scheduleSave() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    /// Writes the drawing now (each write waits for the one before, so the last change is the one kept)
    func saveNow() async {
        saveTask?.cancel()
        if dirty {
            dirty = false
            var d = drawing
            d.updatedAt = Date()
            let folder = self.folder
            let previous = writing
            writing = Task.detached(priority: .utility) {
                await previous?.value
                try? DrawingLibrary.save(d, in: folder)
            }
        }
        await writing?.value
    }

    private func ensureLayer() {
        if drawing.layer(currentLayer) == nil {
            commit { d in d.layers.append(CADDrawing.Layer(id: currentLayer, aci: 7, visible: true)) }
        }
    }

    // MARK: - Points

    /// A point for the drawing tools: on a snap point near the finger, or else level/upright from the last point
    private func place(_ p: Vec2, upp: Double) -> Vec2 {
        if snapOn {
            let candidates: [Vec2] = snapPoints + draft
            if let s = CADDrawing.snap(p, to: candidates, radius: 22 * upp) {
                snapped = s
                return s
            }
        }
        snapped = nil
        if ortho, let last = draft.last { return DrawingEdit.ortho(p, from: last) }
        return p
    }

    // MARK: - Mouse, trackpad, Apple Pencil and keyboard

    /// An Apple Pencil was used: from now on the pencil works the tool and one finger moves the view
    @Published var pencilActive = false
    private var toolBeforeEraser: DrawingTool = .select

    /// The pointer (mouse, trackpad or a hovering Apple Pencil) moved without pressing: the shape being drawn follows it,
    /// and the snap mark shows where a click would land
    func pointerMoved(to p: Vec2, upp: Double) {
        guard dragKind == .none else { return }
        switch tool {
        case .line, .rectangle, .circle:
            let q = place(p, upp: upp)
            hover = draft.isEmpty ? nil : q
        case .text:
            _ = place(p, upp: upp)
        case .select, .erase:
            break
        }
    }

    func pointerLeft() {
        guard dragKind == .none else { return }
        hover = nil
        snapped = nil
    }

    /// Right click or Return, as in AutoCAD: finish what is being drawn, or let go of the selection
    func finishOrDeselect() {
        if !draft.isEmpty {
            if tool == .line && draft.count >= 2 { finishLine() } else { resetDraft() }
        } else if !selection.isEmpty {
            selection = []
        }
    }

    /// Right click with the select tool: the line under the pointer becomes the selection
    func secondaryClick(at p: Vec2, upp: Double) {
        if tool == .select, let i = DrawingEdit.pick(p, radius: 16 * upp, in: drawing) {
            if !selection.contains(i) { selection = [i] }
        } else {
            finishOrDeselect()
        }
    }

    /// Escape: stop what is under way, or let go of the selection
    func cancelAction() {
        if !draft.isEmpty || box != nil { resetDraft() } else { selection = [] }
    }

    /// Apple Pencil double tap: the eraser, and back to the tool before it
    func toggleEraser() {
        if tool == .erase {
            tool = toolBeforeEraser
        } else {
            toolBeforeEraser = tool
            tool = .erase
        }
    }

    func resetDraft() {
        draft = []
        hover = nil
        snapped = nil
        box = nil
        moveDelta = nil
        stroke = []
        dragKind = .none
    }

    // MARK: - Taps

    func tap(at p: Vec2, upp: Double) {
        switch tool {
        case .select:
            if let i = DrawingEdit.pick(p, radius: 16 * upp, in: drawing) {
                if selection.contains(i) { selection.remove(i) } else { selection.insert(i) }
            } else {
                selection = []
            }
        case .line, .rectangle, .circle:
            addPoint(place(p, upp: upp))
            snapped = nil
        case .text:
            textPoint = place(p, upp: upp)
            textSize = 14 * upp
            snapped = nil
        case .erase:
            commit { d in DrawingEdit.erase(along: [p], radius: brush * upp, whole: eraseWhole, in: &d) }
            selection = []
        }
    }

    /// The next point of a line chain, the second corner of a rectangle, or the edge of a circle
    func addPoint(_ q: Vec2) {
        switch tool {
        case .line:
            if let last = draft.last {
                guard (q - last).length > 1e-9 else { return }
                ensureLayer()
                let layer = currentLayer
                commit { d in d.entities.append(.line(last, q, layer: layer)) }
            }
            draft.append(q)
        case .rectangle:
            guard let first = draft.first else {
                draft = [q]
                return
            }
            guard abs(q.x - first.x) > 1e-9, abs(q.y - first.y) > 1e-9 else { return }
            ensureLayer()
            let layer = currentLayer
            commit { d in d.entities.append(DrawingEdit.rectangle(first, q, layer: layer)) }
            draft = []
        case .circle:
            guard let centre = draft.first else {
                draft = [q]
                return
            }
            let radius = (q - centre).length
            guard radius > 1e-9 else { return }
            ensureLayer()
            let layer = currentLayer
            commit { d in d.entities.append(.circle(centre, radius: radius, layer: layer)) }
            draft = []
        default:
            break
        }
        hover = nil
    }

    /// Ends the line chain
    func finishLine() { draft = [] }

    /// Closes the line chain back to its first point
    func closeLine() {
        guard tool == .line, draft.count >= 3, let first = draft.first else { return }
        addPoint(first)
        draft = []
    }

    /// The next line point `length` away (in drawing units) at `degrees`, or a circle of that radius
    func addTyped(length: Double, degrees: Double) {
        guard length > 0, let last = draft.last else { return }
        if tool == .circle {
            addPoint(last + Vec2(length, 0))
        } else {
            addPoint(DrawingEdit.point(from: last, length: length, degrees: degrees))
        }
    }

    func addText(_ value: String) {
        let words = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = textPoint, !words.isEmpty else {
            textPoint = nil
            return
        }
        ensureLayer()
        let layer = currentLayer
        let size = textSize
        commit { d in d.entities.append(.text(words, at: at, height: size, rotation: 0, layer: layer)) }
        textPoint = nil
    }

    // MARK: - Dragging

    func dragBegan(at p: Vec2, upp: Double) {
        switch tool {
        case .select:
            if let i = DrawingEdit.pick(p, radius: 16 * upp, in: drawing) {
                if !selection.contains(i) { selection = [i] }
                dragKind = .move
                let chosen = DrawingEdit.copy(selection, in: drawing)
                let own = DrawingEdit.snapPoints(CADDrawing(name: "", source: drawing.source, layers: drawing.layers, entities: chosen))
                moveBase = snapOn ? (CADDrawing.snap(p, to: own, radius: 22 * upp) ?? p) : p
                moveTargets = snapOn ? DrawingEdit.snapPoints(drawing, excluding: selection) : []
                moveDelta = Vec2(0, 0)
            } else {
                dragKind = .box
                box = (p, p)
            }
        case .line, .rectangle, .circle:
            dragKind = .draw
            if draft.isEmpty { draft = [place(p, upp: upp)] }
            hover = place(p, upp: upp)
        case .text:
            dragKind = .none
        case .erase:
            dragKind = .erase
            eraseStart = drawing
            erased = false
            stroke = [p]
            if DrawingEdit.erase(along: [p], radius: brush * upp, whole: eraseWhole, in: &drawing) {
                erased = true
                paths = DrawingPaths.build(drawing)
            }
        }
    }

    func dragChanged(to p: Vec2, upp: Double) {
        switch dragKind {
        case .move:
            var target = p
            if snapOn, let s = CADDrawing.snap(p, to: moveTargets, radius: 22 * upp) {
                target = s
                snapped = s
            } else {
                snapped = nil
            }
            if ortho, snapped == nil { target = DrawingEdit.ortho(target, from: moveBase) }
            moveDelta = target - moveBase
        case .box:
            if let b = box { box = (b.start, p) }
        case .draw:
            hover = place(p, upp: upp)
        case .erase:
            guard let last = stroke.last else { return }
            stroke.append(p)
            if DrawingEdit.erase(along: [last, p], radius: brush * upp, whole: eraseWhole, in: &drawing) {
                erased = true
                paths = DrawingPaths.build(drawing)
            }
        case .none:
            break
        }
    }

    func dragEnded(at p: Vec2, upp: Double) {
        let kind = dragKind
        dragKind = .none
        switch kind {
        case .move:
            let delta = moveDelta ?? Vec2(0, 0)
            moveDelta = nil
            snapped = nil
            if delta.length > 0 {
                let chosen = selection
                commit { d in DrawingEdit.move(chosen, by: delta, in: &d) }
            }
        case .box:
            if let b = box {
                let crossing = b.end.x < b.start.x
                selection.formUnion(DrawingEdit.select(from: b.start, to: b.end, crossing: crossing, in: drawing))
            }
            box = nil
        case .draw:
            if let end = hover {
                if let first = draft.first, draft.count == 1, (end - first).length < 1e-9 {
                    // Pressed without moving: the first point stays, the next tap finishes the shape
                } else {
                    addPoint(end)
                }
            }
            hover = nil
            snapped = nil
        case .erase:
            stroke = []
            finishErase()
        case .none:
            break
        }
    }

    /// Two fingers took over: whatever the drag was doing is undone
    func dragCancelled() {
        if dragKind == .erase, let start = eraseStart, erased {
            drawing = start
            paths = DrawingPaths.build(start)
        }
        if dragKind == .draw, draft.count == 1 { draft = [] }
        eraseStart = nil
        erased = false
        dragKind = .none
        hover = nil
        snapped = nil
        box = nil
        moveDelta = nil
        stroke = []
    }

    private func finishErase() {
        defer {
            eraseStart = nil
            erased = false
        }
        guard erased, let start = eraseStart else { return }
        undoStack.append(start)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack = []
        selection = []
        apply(drawing)
    }

    // MARK: - The selection

    func selectAll() {
        let visible = drawing.visibleLayerIds
        selection = Set(drawing.entities.indices.filter { visible.contains(drawing.entities[$0].layer) })
    }

    func copySelection() {
        DrawingEditor.clipboard = DrawingEdit.copy(selection, in: drawing)
        clipboardCount = DrawingEditor.clipboard.count
    }

    func cutSelection() {
        copySelection()
        deleteSelection()
    }

    func deleteSelection() {
        let chosen = selection
        commit { d in DrawingEdit.delete(chosen, in: &d) }
        selection = []
    }

    /// Pastes in the middle of the screen; the pasted entities are selected, ready to be dragged into place
    func paste(at centre: Vec2) {
        let items = DrawingEditor.clipboard
        guard !items.isEmpty else { return }
        var made = Set<Int>()
        commit { d in made = DrawingEdit.paste(items, at: centre, in: &d) }
        selection = made
        tool = .select
    }

    /// A copy beside the original, selected
    func duplicate(offset: Vec2) {
        let items = DrawingEdit.copy(selection, in: drawing)
        guard !items.isEmpty, let centre = DrawingEdit.center(of: selection, in: drawing) else { return }
        var made = Set<Int>()
        commit { d in made = DrawingEdit.paste(items, at: centre + offset, in: &d) }
        selection = made
    }

    func rotateSelection(_ degrees: Double) {
        guard let centre = DrawingEdit.center(of: selection, in: drawing) else { return }
        let chosen = selection
        commit { d in DrawingEdit.rotate(chosen, about: centre, degrees: degrees, in: &d) }
    }

    func moveSelection(to layer: String) {
        let chosen = selection
        commit { d in DrawingEdit.setLayer(chosen, to: layer, in: &d) }
    }

    /// Exactly two lines are selected: they can be joined at a corner
    var cornerPair: (Int, Int)? {
        guard selection.count == 2 else { return nil }
        let pair = selection.sorted()
        guard drawing.entities[pair[0]].kind == .line, drawing.entities[pair[1]].kind == .line else { return nil }
        return (pair[0], pair[1])
    }

    func joinCorner() {
        guard let pair = cornerPair else { return }
        commit { d in DrawingEdit.corner(pair.0, pair.1, in: &d) }
    }

    /// Straightens, joins and closes the gaps of the selected lines (or all lines)
    func cleanUp() {
        guard let b = drawing.bounds else { return }
        let size = (b.max - b.min).length
        let tolerance = max(size * 0.004, 1e-6)
        let chosen = selection
        var result: (made: Set<Int>, before: Int) = ([], 0)
        commit { d in result = DrawingEdit.cleanUp(chosen, tolerance: tolerance, in: &d) }
        if result.before == 0 {
            message = tr("There are no straight lines to clean up here.", "لا توجد خطوط مستقيمة لتنظيفها هنا.")
            return
        }
        selection = chosen.isEmpty ? [] : result.made
        message = tr("\(result.before) lines became \(result.made.count): straightened, joined and meeting at the corners.",
                     "\(result.before) خطًا أصبحت \(result.made.count): مستقيمة ومتصلة وتلتقي عند الأركان.")
    }

    // MARK: - Layers

    func newLayer(_ name: String) {
        var id = ""
        commit { d in id = DrawingEdit.addLayer(name, in: &d) }
        if !id.isEmpty { currentLayer = id }
    }

    func setLayerVisible(_ id: String, _ visible: Bool) {
        commit { d in
            if let i = d.layers.firstIndex(where: { $0.id == id }) { d.layers[i].visible = visible }
        }
        dropHidden()
    }

    /// One change from the layers list: what is no longer on the screen is let go of
    func changeLayers(_ change: (inout CADDrawing) -> Void) {
        let before = drawing.entities.count
        commit(change)
        if drawing.entities.count != before { selection = [] }
        if drawing.layer(currentLayer) == nil {
            let firstVisible = drawing.layers.first { $0.visible }?.id
            currentLayer = firstVisible ?? drawing.layers.first?.id ?? "0"
        }
        dropHidden()
    }

    private func dropHidden() {
        let visible = drawing.visibleLayerIds
        selection = selection.filter { drawing.entities.indices.contains($0) && visible.contains(drawing.entities[$0].layer) }
    }

    /// Everything on one layer, shown if it was hidden
    func selectLayer(_ id: String) {
        if drawing.layer(id)?.visible == false { setLayerVisible(id, true) }
        tool = .select
        selection = Set(drawing.entities.indices.filter { drawing.entities[$0].layer == id })
    }

    // MARK: - Details and stairs

    /// Everything known about what is selected
    var details: [DetailRow] { DrawingEdit.details(selection, in: drawing) }

    /// The selected lines become a stair of the 3D model
    func makeStairs() {
        let chosen = selection
        var made = 0
        commit { d in made = DrawingEdit.makeStairs(chosen, in: &d) }
        message = made > 0
            ? tr("Stairs made. Open “3D” to see them and to choose which way is up.", "تم إنشاء الدرج. افتح «3D» لرؤيته وتحديد جهة الصعود.")
            : tr("No stair can be made of these lines. Select its steps, or the rectangle around it.",
                 "لا يمكن تكوين درج من هذه الخطوط. حدِّد درجاته أو المستطيل المحيط به.")
    }
}
