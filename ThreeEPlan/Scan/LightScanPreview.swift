import ARKit
import RoomPlan
import SceneKit
import SwiftUI

/// The camera picture only, at 30 frames a second, without the live 3D model: the light preview for cooling and power saving
struct LightCameraView: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.scene = SCNScene()
        view.preferredFramesPerSecond = 30
        view.antialiasingMode = .none
        view.rendersCameraGrain = false
        view.rendersMotionBlur = false
        view.automaticallyUpdatesLighting = false
        view.autoenablesDefaultLighting = false
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {
        if view.session !== session { view.session = session }
    }
}

/// The room found so far, seen from above, for the light preview: walls, doors, windows, openings, objects and the phone
struct LiveSketch: Equatable {
    struct Line: Equatable {
        var a: CGPoint
        var b: CGPoint
    }

    var walls: [Line] = []
    var doors: [Line] = []
    var windows: [Line] = []
    var openings: [Line] = []
    var objects: [[CGPoint]] = []
    var camera: CGPoint?
    var heading: CGPoint?

    var isEmpty: Bool { walls.isEmpty && objects.isEmpty }

    /// Plan points are (x, z) of the AR world, metres; z grows towards the bottom of the sketch
    static func make(_ room: CapturedRoom, camera: simd_float4x4?) -> LiveSketch {
        var s = LiveSketch()
        func line(_ t: simd_float4x4, _ width: Float) -> Line {
            let c = t.columns.3
            let r = t.columns.0
            let h = width / 2
            return Line(a: CGPoint(x: CGFloat(c.x - r.x * h), y: CGFloat(c.z - r.z * h)),
                        b: CGPoint(x: CGFloat(c.x + r.x * h), y: CGFloat(c.z + r.z * h)))
        }
        s.walls = room.walls.map { line($0.transform, $0.dimensions.x) }
        s.doors = room.doors.map { line($0.transform, $0.dimensions.x) }
        s.windows = room.windows.map { line($0.transform, $0.dimensions.x) }
        s.openings = room.openings.map { line($0.transform, $0.dimensions.x) }
        s.objects = room.objects.map { o in
            let c = o.transform.columns.3
            let r = o.transform.columns.0
            let f = o.transform.columns.2
            let w = o.dimensions.x / 2
            let d = o.dimensions.z / 2
            let corners: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
            return corners.map { ij -> CGPoint in
                let (i, j) = ij
                return CGPoint(x: CGFloat(c.x + r.x * w * i + f.x * d * j), y: CGFloat(c.z + r.z * w * i + f.z * d * j))
            }
        }
        if let camera {
            let p = camera.columns.3
            let forward = -camera.columns.2
            s.camera = CGPoint(x: CGFloat(p.x), y: CGFloat(p.z))
            let length = max(0.0001, (forward.x * forward.x + forward.z * forward.z).squareRoot())
            s.heading = CGPoint(x: CGFloat(forward.x / length), y: CGFloat(forward.z / length))
        }
        return s
    }
}

/// The sketch drawn small in a corner, fitted to what has been found
struct LiveSketchView: View {
    let sketch: LiveSketch

    var body: some View {
        Canvas { context, size in
            draw(context, size)
        }
        .frame(width: 170, height: 170)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topLeading) {
            Label(tr("Light preview", "معاينة خفيفة"), systemImage: "leaf.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
                .padding(8)
        }
        .allowsHitTesting(false)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        var points: [CGPoint] = sketch.walls.flatMap { [$0.a, $0.b] } + sketch.objects.flatMap { $0 }
        if let c = sketch.camera { points.append(c) }
        guard let first = points.first else { return }
        var lo = first
        var hi = first
        for p in points {
            lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y))
            hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y))
        }
        let span = max(hi.x - lo.x, hi.y - lo.y, 1)
        let inset: CGFloat = 18
        let scale = (min(size.width, size.height) - 2 * inset) / span
        let ox = (size.width - (hi.x - lo.x) * scale) / 2
        let oy = (size.height - (hi.y - lo.y) * scale) / 2 + 6
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: ox + (p.x - lo.x) * scale, y: oy + (p.y - lo.y) * scale) }
        func stroke(_ lines: [LiveSketch.Line], _ color: Color, _ width: CGFloat) {
            var path = Path()
            for l in lines {
                path.move(to: place(l.a))
                path.addLine(to: place(l.b))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        var objects = Path()
        for o in sketch.objects where o.count == 4 {
            objects.addLines(o.map(place))
            objects.closeSubpath()
        }
        context.stroke(objects, with: .color(.white.opacity(0.5)), lineWidth: 1)
        stroke(sketch.walls, .white, 3)
        stroke(sketch.openings, .gray, 3)
        stroke(sketch.doors, .orange, 4)
        stroke(sketch.windows, .cyan, 4)
        if let c = sketch.camera {
            let p = place(c)
            if let h = sketch.heading {
                var ray = Path()
                ray.move(to: p)
                ray.addLine(to: CGPoint(x: p.x + h.x * 18, y: p.y + h.y * 18))
                context.stroke(ray, with: .color(.blue), lineWidth: 2)
            }
            context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.blue))
        }
    }
}

extension RoomCaptureSession.Instruction {
    /// What RoomPlan asks for, shown in the light preview (the full preview shows it by itself)
    var text: String? {
        switch self {
        case .moveCloseToWall: return tr("Move closer to the wall", "اقترب من الحائط")
        case .moveAwayFromWall: return tr("Move away from the wall", "ابتعد عن الحائط")
        case .slowDown: return tr("Slow down", "تحرّك ببطء")
        case .turnOnLight: return tr("More light is needed", "الإضاءة غير كافية")
        case .lowTexture: return tr("Aim at walls with more detail", "وجّه الكاميرا إلى أسطح فيها تفاصيل أكثر")
        case .normal: return nil
        @unknown default: return nil
        }
    }
}
