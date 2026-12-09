import Metal
import SceneKit
import SwiftUI
import UIKit

/// The project's model seen from above a corner: as a picture (lists, widget) or turning slowly (the last project)
enum ModelSnapshot {
    struct Built {
        var scene: SCNScene
        /// Turns about the vertical axis through the middle of the plan
        var spin: SCNNode
        var camera: SCNNode
    }

    static let background = UIColor(red: 0.91, green: 0.94, blue: 0.98, alpha: 1)

    static func build(_ plan: FloorPlanData, background: UIColor?) -> Built {
        let scene = SCNScene()
        scene.background.contents = background
        let spin = SCNNode()
        scene.rootNode.addChildNode(spin)

        // The plan is Z up; SceneKit is Y up. Its middle goes to the origin, the floor stays at 0.
        let b = plan.bounds
        let cx: Double = (b.min.x + b.max.x) / 2
        let cy: Double = (b.min.y + b.max.y) / 2
        let container = SCNNode()
        container.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        container.position = SCNVector3(Float(-cx), 0, Float(cy))
        SceneBuilder.populate(container, plan: plan,
                              options: ViewOptions(showCeiling: false, showDimensions: false, includeAnnotations: false, showPhotos: false))
        spin.addChildNode(container)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 450
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 700
        sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        scene.rootNode.addChildNode(sun)

        let width: Double = b.max.x - b.min.x
        let depth: Double = b.max.y - b.min.y
        let height: Double = max(plan.maxHeight, 2.4)
        let reach: Double = (width * width + depth * depth).squareRoot() / 2
        let cam = SCNCamera()
        cam.usesOrthographicProjection = true
        cam.orthographicScale = max(reach * 0.78 + height * 0.25, 1.5)
        cam.zNear = 0.05
        cam.zFar = 1000
        let camera = SCNNode()
        camera.camera = cam
        let d = Float(max(reach, 2) * 4)
        camera.position = SCNVector3(d * 0.62, d * 0.72, d * 0.86)
        camera.look(at: SCNVector3(0, Float(height * 0.3), 0))
        scene.rootNode.addChildNode(camera)
        return Built(scene: scene, spin: spin, camera: camera)
    }

    /// A still picture, or nil where there is no GPU (some simulators)
    static func image(_ plan: FloorPlanData, size: CGSize) -> UIImage? {
        guard !plan.walls.isEmpty, let device = MTLCreateSystemDefaultDevice() else { return nil }
        let built = build(plan, background: background)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = built.scene
        renderer.pointOfView = built.camera
        renderer.autoenablesDefaultLighting = true
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}

/// Pictures of the projects' models, kept in Caches/Thumbnails and made again when a project changes
@MainActor
final class ProjectThumbnails: ObservableObject {
    static let shared = ProjectThumbnails()
    static let size = CGSize(width: 360, height: 270)

    @Published private(set) var images: [UUID: UIImage] = [:]
    /// Goes up with every picture made, so the widget copies new pictures
    @Published private(set) var version = 0
    private var made: [UUID: Date] = [:]
    private var queue: [Project] = []
    private var running = false

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Thumbnails", isDirectory: true)
    }

    nonisolated static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }

    func image(_ id: UUID) -> UIImage? { images[id] }

    /// Loads the saved picture, or makes a new one when the project changed after it
    func request(_ project: Project) {
        if let at = made[project.id], at >= project.updatedAt { return }
        let url = Self.file(project.id)
        let saved: Date? = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let saved, saved >= project.updatedAt, let image = UIImage(contentsOfFile: url.path) {
            images[project.id] = image
            made[project.id] = project.updatedAt
            return
        }
        queue.removeAll { $0.id == project.id }
        queue.append(project)
        runQueue()
    }

    /// One model at a time on the main thread (SceneKit scenes are built there), letting the list scroll in between
    private func runQueue() {
        guard !running else { return }
        running = true
        Task { @MainActor in
            while !queue.isEmpty {
                let project = queue.removeFirst()
                try? await Task.sleep(for: .milliseconds(30))
                if let image = ModelSnapshot.image(project.plan, size: Self.size) {
                    try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                    try? image.jpegData(compressionQuality: 0.85)?.write(to: Self.file(project.id), options: .atomic)
                    images[project.id] = image
                    version += 1
                }
                made[project.id] = project.updatedAt
            }
            running = false
        }
    }
}

/// Pictures of opened drawings (their lines), kept in Caches/DrawingThumbnails
@MainActor
final class DrawingThumbnails: ObservableObject {
    static let shared = DrawingThumbnails()

    @Published private(set) var images: [UUID: UIImage] = [:]
    private var made: [UUID: Date] = [:]
    private var pending: Set<UUID> = []

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("DrawingThumbnails", isDirectory: true)
    }

    nonisolated static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".png") }

    func image(_ id: UUID) -> UIImage? { images[id] }

    func request(_ item: DrawingItem) {
        if let at = made[item.id], at >= item.updatedAt { return }
        let url = Self.file(item.id)
        let saved: Date? = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let saved, saved >= item.updatedAt, let image = UIImage(contentsOfFile: url.path) {
            images[item.id] = image
            made[item.id] = item.updatedAt
            return
        }
        guard !pending.contains(item.id) else { return }
        pending.insert(item.id)
        let folder: URL = item.folder
        let id: UUID = item.id
        let stamp: Date = item.updatedAt
        Task.detached(priority: .utility) {
            let image: UIImage? = DrawingLibrary.load(folder).map { (drawing: CADDrawing) -> UIImage in
                DrawingThumbnail.make(drawing, size: CGSize(width: 120, height: 120))
            }
            if let image {
                try? FileManager.default.createDirectory(at: DrawingThumbnails.folder, withIntermediateDirectories: true)
                try? image.pngData()?.write(to: DrawingThumbnails.file(id), options: .atomic)
            }
            await MainActor.run {
                let cache = DrawingThumbnails.shared
                cache.pending.remove(id)
                cache.made[id] = stamp
                if let image { cache.images[id] = image }
            }
        }
    }
}

/// The model turning slowly about its middle (one turn in `secondsPerTurn`)
struct TurntableView: UIViewRepresentable {
    let plan: FloorPlanData
    var secondsPerTurn: Double = 24

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = true
        view.isUserInteractionEnabled = false
        view.preferredFramesPerSecond = 30
        context.coordinator.show(plan, in: view, seconds: secondsPerTurn)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if context.coordinator.plan != plan { context.coordinator.show(plan, in: view, seconds: secondsPerTurn) }
    }

    final class Coordinator {
        var plan: FloorPlanData?

        func show(_ plan: FloorPlanData, in view: SCNView, seconds: Double) {
            self.plan = plan
            let built = ModelSnapshot.build(plan, background: nil)
            view.scene = built.scene
            view.pointOfView = built.camera
            let turn = SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: max(seconds, 4))
            built.spin.runAction(SCNAction.repeatForever(turn))
            view.isPlaying = true
        }
    }
}
