import SceneKit
import SwiftUI
import UIKit

/// The last project on the home page, lit by every one of its lamps at noon with the daylight turned down to 5%, turning
/// slowly. The light is worked out once (the model shows while it is) and kept while the app runs.
struct LitTurntableView: UIViewRepresentable {
    let project: Project
    let folder: URL
    var secondsPerTurn: Double = 24

    func makeCoordinator() -> LitTurntable { LitTurntable() }

    func makeUIView(context: Context) -> LayoutAwareSCNView {
        let view = context.coordinator.makeView(seconds: secondsPerTurn)
        context.coordinator.show(project, folder: folder)
        return view
    }

    func updateUIView(_ view: LayoutAwareSCNView, context: Context) {
        context.coordinator.show(project, folder: folder)
    }

    static func dismantleUIView(_ view: LayoutAwareSCNView, coordinator: LitTurntable) {
        coordinator.stop()
    }
}

@MainActor
final class LitTurntable {
    /// Noon, every button on and every lamp lit whether its runs are laid or not, daylight at 5%
    static var state: LightingState {
        var s = LightingState()
        s.hour = 12
        s.daylight = 0.05
        s.needsRuns = false
        return s
    }

    private struct Kept {
        var key: String
        var mesh: LightMesh
        var beams: [LightBaker.Beam]
        var colors: [Data]
        var sky: DrawingColor
    }

    /// The last light worked out: going back to the list shows it at once
    private static var kept: Kept?

    private let stage = LightStage()
    private let worker = LightWorker()
    /// Turns about the vertical line through the middle of the model, carrying the camera
    private let rig = SCNNode()
    private let camera = SCNNode()
    private weak var view: LayoutAwareSCNView?
    private var key = ""
    private var project: Project?
    private var mesh: LightMesh?
    private var beams: [LightBaker.Beam] = []

    init() {
        let c = SCNCamera()
        c.fieldOfView = 30
        c.zNear = 0.05
        c.zFar = 1000
        camera.camera = c
        rig.addChildNode(camera)
        stage.scene.rootNode.addChildNode(rig)
        worker.onMesh = { [weak self] mesh in MainActor.assumeIsolated { self?.take(mesh) } }
        worker.onBeams = { [weak self] beams in MainActor.assumeIsolated { self?.take(beams) } }
        worker.onPicture = { [weak self] colors, sky, progress in MainActor.assumeIsolated { self?.take(colors, sky, progress) } }
    }

    func makeView(seconds: Double) -> LayoutAwareSCNView {
        let v = LayoutAwareSCNView()
        v.scene = stage.scene
        v.pointOfView = camera
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling4X
        v.autoenablesDefaultLighting = false
        v.isUserInteractionEnabled = false
        v.preferredFramesPerSecond = 30
        v.onLayout = { [weak self] in self?.place() }
        let turn = SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: max(seconds, 4))
        rig.runAction(SCNAction.repeatForever(turn))
        v.isPlaying = true
        view = v
        return v
    }

    func show(_ project: Project, folder: URL) {
        let key = project.id.uuidString + "/\(project.updatedAt.timeIntervalSince1970)"
        guard key != self.key else { return }
        self.key = key
        self.project = project
        if let k = Self.kept, k.key == key {
            worker.stop()
            take(k.mesh)
            take(k.beams)
            stage.paint(k.colors, sky: k.sky)
            return
        }
        IESLibrary.shared.useProject(folder)
        worker.start(project.plan, photometry: IESLibrary.shared.photometry, points: 24_000,
                     order: LightWorker.Order(design: project.design, state: Self.state, look: LightPainter.Look()))
    }

    func stop() { worker.stop() }

    private func take(_ mesh: LightMesh) {
        guard let project else { return }
        self.mesh = mesh
        stage.load(mesh, plan: project.plan)
        place()
    }

    private func take(_ beams: [LightBaker.Beam]) {
        self.beams = beams
        markLamps()
    }

    private func take(_ colors: [Data], _ sky: DrawingColor, _ progress: Double) {
        stage.paint(colors, sky: sky)
        if progress >= 1, let mesh { Self.kept = Kept(key: key, mesh: mesh, beams: beams, colors: colors, sky: sky) }
    }

    /// A glow around every lamp that is on
    private func markLamps() {
        guard let design = project?.design else { return }
        let levels = LightingCircuits.build(design).levels(Self.state, design: design)
        var lamps: [LightStage.Lamp] = []
        for item in design.items where item.isLamp {
            let spec = item.lightSpec
            let color = (DrawingColor(hex: spec.swatch) ?? DrawingColor(1, 1, 1)).ui
            lamps.append(LightStage.Lamp(id: item.id, level: levels[item.id] ?? 0, color: color, lumens: spec.lumens, beam: spec.beam, shape: spec.shape,
                                         onCeiling: item.catalog.mount == .ceiling))
        }
        stage.setLamps(lamps, beams: beams, switches: [], halo: true, cones: false, hidden: false)
    }

    /// From above a corner, close enough to fill the picture as the model turns
    private func place() {
        guard let plan = project?.plan, let view, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let b = plan.bounds
        let height: Double = max(plan.maxHeight, 2)
        rig.position = SCNVector3(Float((b.min.x + b.max.x) / 2), Float(height / 2), Float(-(b.min.y + b.max.y) / 2))
        let width: Double = b.max.x - b.min.x
        let depth: Double = b.max.y - b.min.y
        let reach: Double = max((width * width + depth * depth).squareRoot() / 2, 1)
        let aspect = Double(view.bounds.width / view.bounds.height)
        let half: Double = tan(15 * Double.pi / 180)
        let tilt: Double = 38 * Double.pi / 180
        let up: Double = reach * sin(tilt) + height / 2 * cos(tilt)
        let distance: Double = max(up / half, reach / (half * aspect)) + reach * 0.35
        let way = simd_normalize(simd_float3(0.62, 0.72, 0.86))
        camera.simdPosition = way * Float(distance)
        camera.look(at: rig.worldPosition)
    }
}
