import ARKit
import SwiftUI

extension SpatialAlign.SeenWall {
    /// A vertical surface ARKit found, when it looks like a wall: reaching above furniture height, not a door or window
    init?(_ plane: ARPlaneAnchor, floorY: Double) {
        guard plane.alignment == .vertical else { return nil }
        switch plane.classification {
        case .door, .window, .seat, .table, .floor, .ceiling: return nil
        default: break
        }
        let t = plane.transform
        // A plane's normal is its anchor's y axis; along the wall is level and square to it
        let normal = Vec2(Double(t.columns.1.x), Double(-t.columns.1.z))
        guard normal.length > 0.9 else { return nil }
        let along = normal.normalized.perpendicular
        let points = plane.geometry.boundaryVertices.map { v -> SIMD3<Float> in
            let w = t * SIMD4<Float>(v, 1)
            return SIMD3<Float>(w.x, w.y, w.z)
        }
        guard points.count >= 3 else { return nil }
        let ys = points.map { Double($0.y) }
        let s = points.map { along.dot(SpatialMapping.flat($0)) }
        guard let top = ys.max(), let bottom = ys.min(), let lo = s.min(), let hi = s.max(),
              top - bottom >= 0.5, top - floorY >= 1.2 else { return nil }
        let o = SpatialMapping.flat(SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z))
        self.init(center: o + along * ((lo + hi) / 2 - along.dot(o)), direction: along, length: hi - lo)
    }
}

/// How the camera knows where the plan is
enum AlignStage: Equatable {
    /// ARKit looks for the saved room map (a few seconds, then two corners)
    case recognizing
    /// Tapping the two ends of a wall
    case corners
    /// Lined up: by the scan's own session, the recognised room map, or two corners
    case aligned
}

/// The plan small while lining up: the room, the wall to tap with its ends 1 and 2, north, and where the camera looks.
/// Tap a wall to choose it.
struct AlignMiniMap: View {
    let plan: FloorPlanData
    /// Walls shown (one room, or the whole plan)
    let walls: [FloorPlanData.Wall]
    let face: WallFace?
    /// North on the plan
    var north: Vec2?
    /// Where the camera looks, on the plan (known from north)
    var camera: Vec2?
    var onPick: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let frame = fit(geo.size)
            Canvas { context, _ in
                draw(context, frame)
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                let p = frame.plan(value.location)
                if let w = PlanGeometry.nearestWall(p, in: walls, tolerance: 14 / frame.scale) { onPick(w.id) }
            })
        }
        .frame(width: 150, height: 150)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(tr("Plan: tap a wall to choose it", "المخطط: اضغط على حائط لاختياره"))
    }

    private struct Frame {
        var lo: Vec2
        var hi: Vec2
        var scale: Double
        var offset: CGPoint

        func screen(_ p: Vec2) -> CGPoint {
            CGPoint(x: offset.x + (p.x - lo.x) * scale, y: offset.y + (hi.y - p.y) * scale)
        }

        func plan(_ s: CGPoint) -> Vec2 {
            Vec2(lo.x + (s.x - offset.x) / scale, hi.y - (s.y - offset.y) / scale)
        }
    }

    private func fit(_ size: CGSize) -> Frame {
        let points = walls.flatMap { [$0.start, $0.end] }
        guard var lo = points.first else { return Frame(lo: Vec2(0, 0), hi: Vec2(1, 1), scale: 1, offset: .zero) }
        var hi = lo
        for p in points {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        let inset = 22.0
        let span = max(hi.x - lo.x, hi.y - lo.y, 0.5)
        let scale = (min(size.width, size.height) - 2 * inset) / span
        let offset = CGPoint(x: (size.width - (hi.x - lo.x) * scale) / 2, y: (size.height - (hi.y - lo.y) * scale) / 2)
        return Frame(lo: lo, hi: hi, scale: scale, offset: offset)
    }

    private func draw(_ context: GraphicsContext, _ f: Frame) {
        var lines = Path()
        for w in walls where w.id != face?.wallId {
            lines.move(to: f.screen(w.start))
            lines.addLine(to: f.screen(w.end))
        }
        context.stroke(lines, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        if let face {
            var chosen = Path()
            chosen.move(to: f.screen(face.left))
            chosen.addLine(to: f.screen(face.right))
            context.stroke(chosen, with: .color(.orange), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            for (index, p) in [face.left, face.right].enumerated() {
                let c = f.screen(p)
                context.fill(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(.orange))
                context.draw(Text(verbatim: "\(index + 1)").font(.caption2.bold()).foregroundColor(.black), at: c)
            }
            // The person faces the wall from the room
            if let camera {
                let mid = f.screen((face.left + face.right) * 0.5)
                let back = (face.outward * -1)
                let stand = CGPoint(x: mid.x + back.x * 34, y: mid.y - back.y * 34)
                var ray = Path()
                ray.move(to: stand)
                ray.addLine(to: CGPoint(x: stand.x + camera.x * 22, y: stand.y - camera.y * 22))
                context.stroke(ray, with: .color(.blue), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                context.fill(Path(ellipseIn: CGRect(x: stand.x - 5, y: stand.y - 5, width: 10, height: 10)), with: .color(.blue))
            }
        }
        if let north {
            let base = CGPoint(x: 18, y: 20)
            let tip = CGPoint(x: base.x + north.x * 12, y: base.y - north.y * 12)
            let tail = CGPoint(x: base.x - north.x * 8, y: base.y + north.y * 8)
            var arrow = Path()
            arrow.move(to: tail)
            arrow.addLine(to: tip)
            context.stroke(arrow, with: .color(.red), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            context.draw(Text(verbatim: "N").font(.system(size: 10, weight: .heavy)).foregroundColor(.red),
                         at: CGPoint(x: tip.x + north.x * 7, y: tip.y - north.y * 7))
        }
    }
}

/// North on a plan view: a small compass arrow in a corner, turned with the plan
struct NorthArrow: View {
    /// North on the screen (y down)
    let direction: CGVector
    var reliable = true

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) / 2 - 6
                let d = direction
                let len = max(0.0001, (d.dx * d.dx + d.dy * d.dy).squareRoot())
                let u = CGVector(dx: d.dx / len, dy: d.dy / len)
                let side = CGVector(dx: -u.dy, dy: u.dx)
                var head = Path()
                head.move(to: CGPoint(x: c.x + u.dx * (r - 8), y: c.y + u.dy * (r - 8)))
                head.addLine(to: CGPoint(x: c.x + side.dx * 5, y: c.y + side.dy * 5))
                head.addLine(to: CGPoint(x: c.x - side.dx * 5, y: c.y - side.dy * 5))
                head.closeSubpath()
                context.fill(head, with: .color(reliable ? .red : .orange))
                var tail = Path()
                tail.move(to: CGPoint(x: c.x - u.dx * (r - 8), y: c.y - u.dy * (r - 8)))
                tail.addLine(to: CGPoint(x: c.x + side.dx * 5, y: c.y + side.dy * 5))
                tail.addLine(to: CGPoint(x: c.x - side.dx * 5, y: c.y - side.dy * 5))
                tail.closeSubpath()
                context.fill(tail, with: .color(.secondary))
                context.draw(Text(verbatim: "N").font(.system(size: 9, weight: .heavy)).foregroundColor(reliable ? .red : .orange),
                             at: CGPoint(x: c.x + u.dx * (r - 1), y: c.y + u.dy * (r - 1)))
            }
        }
        .frame(width: 48, height: 48)
        .accessibilityLabel(tr("North", "الشمال"))
    }
}
