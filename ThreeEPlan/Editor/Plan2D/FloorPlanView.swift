import SwiftUI

/// Wall editing guides drawn over the plan: the wall being moved, the start of a wall being drawn, a distance label
struct PlanGuide {
    var segments: [(Vec2, Vec2)] = []
    var points: [Vec2] = []
    var label: String?
    var labelAt: Vec2?
}

/// The in-app floor plan: fills the view and supports pinch zoom; taps on openings and walls call back
struct FloorPlanView: View {
    let plan: FloorPlanData
    let highlightRoomId: String?
    var selectedOpeningId: String?
    var selectedWallId: String?
    var selectedColumnId: String?
    var onTap: (PlanHit) -> Void = { _ in }
    /// Drawn over the plan while a wall is moved or drawn
    var guide: PlanGuide? = nil
    /// While set, dragging on the plan reports where the drag started and where it is now (plan coordinates);
    /// the last call has `ended` true. Scrolling pauses meanwhile.
    var onDrag: ((_ start: Vec2, _ current: Vec2, _ ended: Bool) -> Void)? = nil
    /// While set, taps report the plan point itself instead of what was hit
    var onTapPoint: ((Vec2) -> Void)? = nil
    /// Layers left out, trade elements over the plan, and whether every element can be tapped
    var show = PlanShow()

    private struct RenderKey: Equatable {
        var plan: FloorPlanData
        var highlight: String?
        var opening: String?
        var wall: String?
        var column: String?
        var show: PlanShow
        var size: CGSize
    }

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let scale = zoom * pinch
            let layout = FloorPlanRenderer.screenLayout(plan, size: geo.size)
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        Color.white
                    }
                }
                .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                .overlay { if let guide { guideLayer(guide, layout: layout, scale: scale) } }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let point = CGPoint(x: location.x / scale, y: location.y / scale)
                    if let onTapPoint {
                        onTapPoint(layout.planPoint(point))
                    } else {
                        onTap(FloorPlanRenderer.hitTest(plan, layout: layout, at: point, show: show, zoom: scale))
                    }
                }
                .gesture(dragGesture(layout: layout, scale: scale), including: onDrag == nil ? .subviews : .all)
            }
            .scrollDisabled(onDrag != nil)
            .gesture(
                MagnificationGesture()
                    .updating($pinch) { value, state, _ in state = value }
                    .onEnded { zoom = min(max(zoom * $0, 1), 4) }
            )
            .task(id: RenderKey(plan: plan, highlight: highlightRoomId, opening: selectedOpeningId,
                                wall: selectedWallId, column: selectedColumnId, show: show, size: geo.size)) {
                guard geo.size.width > 0, geo.size.height > 0 else { return }
                // Render at the maximum zoom level so it stays sharp when zoomed in
                image = FloorPlanRenderer.screenImage(plan, size: geo.size, scale: displayScale * 2,
                                                      highlightRoomId: highlightRoomId,
                                                      selectedOpeningId: selectedOpeningId, selectedWallId: selectedWallId,
                                                      selectedColumnId: selectedColumnId, show: show)
            }
        }
        .background(Color.white)
        .overlay(alignment: .topTrailing) {
            // North from the compass: the plan's y is up on the screen
            if let north = plan.north, let u = north.unit {
                NorthArrow(direction: CGVector(dx: u.x, dy: -u.y), reliable: north.isReliable)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        // Keep the geometric coordinate system and hit-testing unmirrored.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func dragGesture(layout: PlanLayout, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let a = CGPoint(x: value.startLocation.x / scale, y: value.startLocation.y / scale)
                let b = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                onDrag?(layout.planPoint(a), layout.planPoint(b), false)
            }
            .onEnded { value in
                let a = CGPoint(x: value.startLocation.x / scale, y: value.startLocation.y / scale)
                let b = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                onDrag?(layout.planPoint(a), layout.planPoint(b), true)
            }
    }

    private func guideLayer(_ guide: PlanGuide, layout: PlanLayout, scale: CGFloat) -> some View {
        Canvas { ctx, _ in
            func screen(_ p: Vec2) -> CGPoint {
                let c = layout.pt(p)
                return CGPoint(x: c.x * scale, y: c.y * scale)
            }
            for (a, b) in guide.segments {
                var path = Path()
                path.move(to: screen(a))
                path.addLine(to: screen(b))
                ctx.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [10, 6]))
            }
            for p in guide.points {
                let c = screen(p)
                let r: CGFloat = 8
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.orange))
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.white), lineWidth: 2)
            }
            if let label = guide.label, let at = guide.labelAt {
                let text = Text(label).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                let resolved = ctx.resolve(text)
                let size = resolved.measure(in: CGSize(width: 400, height: 60))
                let c = screen(at)
                let box = CGRect(x: c.x - size.width / 2 - 8, y: c.y - size.height / 2 - 26, width: size.width + 16, height: size.height + 8)
                ctx.fill(Path(roundedRect: box, cornerRadius: 8), with: .color(.orange))
                ctx.draw(resolved, at: CGPoint(x: box.midX, y: box.midY))
            }
        }
        .allowsHitTesting(false)
    }
}
