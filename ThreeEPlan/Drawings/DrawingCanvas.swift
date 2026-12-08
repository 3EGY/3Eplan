import SwiftUI
import UIKit

/// Which drawing point sits in the middle of the screen, and how many screen points one drawing unit takes
struct DrawingViewport: Equatable {
    var center = Vec2(0, 0)
    /// 0 until the drawing is fitted to the screen
    var scale = 0.0

    func screen(_ p: Vec2, in size: CGSize) -> CGPoint {
        let x = Double(size.width) / 2 + (p.x - center.x) * scale
        let y = Double(size.height) / 2 - (p.y - center.y) * scale
        return CGPoint(x: x, y: y)
    }

    func drawing(_ q: CGPoint, in size: CGSize) -> Vec2 {
        let x = center.x + (Double(q.x) - Double(size.width) / 2) / scale
        let y = center.y - (Double(q.y) - Double(size.height) / 2) / scale
        return Vec2(x, y)
    }

    func transform(in size: CGSize) -> CGAffineTransform {
        let tx = Double(size.width) / 2 - center.x * scale
        let ty = Double(size.height) / 2 + center.y * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: tx, ty: ty)
    }

    static func fit(_ bounds: (min: Vec2, max: Vec2)?, in size: CGSize) -> DrawingViewport {
        guard let b = bounds, size.width > 0, size.height > 0 else { return DrawingViewport(center: Vec2(0, 0), scale: 1) }
        let w = max(b.max.x - b.min.x, 1e-6)
        let h = max(b.max.y - b.min.y, 1e-6)
        let scale = min(Double(size.width) / w, Double(size.height) / h) * 0.92
        return DrawingViewport(center: (b.min + b.max) * 0.5, scale: scale)
    }

    /// Zoomed by `factor`, keeping the drawing point under `anchor` where it is
    func zoomed(_ factor: Double, anchor: CGPoint, in size: CGSize) -> DrawingViewport {
        let fixed = drawing(anchor, in: size)
        let newScale = min(max(scale * factor, 1e-9), 1e9)
        let x = fixed.x - (Double(anchor.x) - Double(size.width) / 2) / newScale
        let y = fixed.y + (Double(anchor.y) - Double(size.height) / 2) / newScale
        return DrawingViewport(center: Vec2(x, y), scale: newScale)
    }

    func panned(_ translation: CGSize) -> DrawingViewport {
        DrawingViewport(center: Vec2(center.x - Double(translation.width) / scale, center.y + Double(translation.height) / scale),
                        scale: scale)
    }
}

/// The lines of each layer as one path in drawing units, built once and drawn at any zoom
struct DrawingPaths {
    struct LayerPath {
        var id: String
        var color: Color
        var path: Path
    }

    var layers: [LayerPath] = []
    var texts: [CADDrawing.Entity] = []

    static func build(_ drawing: CADDrawing) -> DrawingPaths {
        var paths: [String: Path] = [:]
        var texts: [CADDrawing.Entity] = []
        for e in drawing.entities {
            if e.kind == .text {
                texts.append(e)
                continue
            }
            let points: [Vec2] = (e.kind == .arc || e.kind == .circle) ? e.arcPoints() : e.vertices
            guard points.count >= 2 else { continue }
            var path = paths[e.layer] ?? Path()
            path.move(to: CGPoint(x: points[0].x, y: points[0].y))
            for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
            if e.closed == true { path.closeSubpath() }
            paths[e.layer] = path
        }
        var result = DrawingPaths()
        for layer in drawing.layers {
            guard let path = paths[layer.id] else { continue }
            let c = CADDrawing.color(aci: layer.aci)
            result.layers.append(LayerPath(id: layer.id, color: Color(red: c.r, green: c.g, blue: c.b), path: path))
        }
        result.texts = texts
        return result
    }
}

/// Shows a drawing on paper-white, with pan and pinch; taps are handed over in drawing units
struct DrawingCanvasView: View {
    let drawing: CADDrawing
    let paths: DrawingPaths
    var underlay: UIImage?
    var showUnderlay = true
    @Binding var viewport: DrawingViewport
    /// Points picked for measuring or setting the scale, joined in order
    var marks: [Vec2] = []
    var closeMarks = false
    var markColor: Color = .orange
    /// Drawing point tapped, and drawing units per screen point (for snapping)
    var onTap: ((Vec2, Double) -> Void)?

    @State private var gestureStart: DrawingViewport?
    @State private var dragTranslation: CGSize = .zero
    @State private var magnification = 1.0
    @State private var pinchAnchor: CGPoint = .zero
    @State private var dragging = false
    @State private var pinching = false
    @State private var size: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Canvas { context, canvasSize in
                render(context, canvasSize)
            }
            .background(Color.white)
            .contentShape(Rectangle())
            .gesture(panAndZoom(geo.size))
            .onTapGesture(coordinateSpace: .local) { location in
                guard viewport.scale > 0 else { return }
                onTap?(viewport.drawing(location, in: geo.size), 1 / viewport.scale)
            }
            .onAppear { fitIfNeeded(geo.size) }
            .onChange(of: geo.size) { _, newSize in
                size = newSize
                fitIfNeeded(newSize)
            }
            .onChange(of: viewport.scale) { _, scale in
                if scale == 0 { fitIfNeeded(geo.size) }
            }
        }
    }

    private func fitIfNeeded(_ newSize: CGSize) {
        size = newSize
        if viewport.scale == 0, newSize.width > 0 { viewport = DrawingViewport.fit(drawing.bounds, in: newSize) }
    }

    /// Drag to move and pinch to zoom, together: both start from the view as it was when the gesture began
    private func panAndZoom(_ size: CGSize) -> some Gesture {
        let drag = DragGesture(minimumDistance: 6)
            .onChanged { value in
                begin()
                dragging = true
                dragTranslation = value.translation
                apply(size)
            }
            .onEnded { _ in
                dragging = false
                end()
            }
        let pinch = MagnifyGesture()
            .onChanged { value in
                begin()
                if !pinching { pinchAnchor = value.startLocation }
                pinching = true
                magnification = Double(value.magnification)
                apply(size)
            }
            .onEnded { _ in
                pinching = false
                end()
            }
        return SimultaneousGesture(drag, pinch)
    }

    private func begin() {
        if gestureStart == nil { gestureStart = viewport }
    }

    private func apply(_ size: CGSize) {
        guard let start = gestureStart else { return }
        viewport = start.zoomed(magnification, anchor: pinchAnchor, in: size).panned(dragTranslation)
    }

    private func end() {
        guard !dragging, !pinching else { return }
        gestureStart = nil
        dragTranslation = .zero
        magnification = 1
    }

    private func render(_ context: GraphicsContext, _ canvasSize: CGSize) {
        guard viewport.scale > 0 else { return }
        if showUnderlay, let underlay, let r = drawing.underlayRect, r.count == 4 {
            let topLeft = viewport.screen(Vec2(r[0], r[1] + r[3]), in: canvasSize)
            let rect = CGRect(x: topLeft.x, y: topLeft.y, width: r[2] * viewport.scale, height: r[3] * viewport.scale)
            var faded = context
            faded.opacity = 0.35
            faded.draw(Image(uiImage: underlay), in: rect)
        }
        let visible = drawing.visibleLayerIds
        var lines = context
        lines.concatenate(viewport.transform(in: canvasSize))
        let width = 1.0 / viewport.scale
        for layer in paths.layers where visible.contains(layer.id) {
            lines.stroke(layer.path, with: .color(layer.color), lineWidth: width)
        }
        drawTexts(context, canvasSize, visible: visible)
        drawMarks(context, canvasSize)
    }

    private func drawTexts(_ context: GraphicsContext, _ canvasSize: CGSize, visible: Set<String>) {
        var drawn = 0
        let colors = Dictionary(paths.layers.map { ($0.id, $0.color) }, uniquingKeysWith: { a, _ in a })
        for e in paths.texts where visible.contains(e.layer) {
            guard drawn < 600, let value = e.text, let at = e.vertices.first else { continue }
            let size = e.textHeight * viewport.scale
            guard size >= 5, size < 400 else { continue }
            let p = viewport.screen(at, in: canvasSize)
            guard p.x > -400, p.y > -100, p.x < canvasSize.width + 100, p.y < canvasSize.height + 100 else { continue }
            var c = context
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .degrees(-e.textRotation))
            c.draw(Text(value).font(.system(size: size)).foregroundColor(colors[e.layer] ?? .black), at: .zero, anchor: .bottomLeading)
            drawn += 1
        }
    }

    private func drawMarks(_ context: GraphicsContext, _ canvasSize: CGSize) {
        guard !marks.isEmpty else { return }
        let points = marks.map { viewport.screen($0, in: canvasSize) }
        if points.count >= 2 {
            var path = Path()
            path.addLines(points)
            if closeMarks, points.count >= 3 { path.closeSubpath() }
            if closeMarks, points.count >= 3 { context.fill(path, with: .color(markColor.opacity(0.15))) }
            context.stroke(path, with: .color(markColor), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        for p in points {
            let dot = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
            context.fill(dot, with: .color(.white))
            context.stroke(dot, with: .color(markColor), lineWidth: 3)
        }
    }
}

/// Grey picture of a drawing for the list (lines only), rendered off the main thread
enum DrawingThumbnail {
    static func make(_ drawing: CADDrawing, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            DrawingExport.draw(drawing, in: context.cgContext, rect: CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3), underlay: nil)
        }
    }
}
