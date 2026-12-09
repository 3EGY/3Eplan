import SceneKit
import SwiftUI
import UIKit

/// `Model3D` in SceneKit, to show it in the app and to write it as USDZ (Quick Look and AR on iPhone and iPad)
enum Model3DScene {
    /// One node per part, named "part:<index>", Y up like SceneKit, with a normal per face so flat surfaces light evenly
    static func node(_ model: Model3D) -> SCNNode {
        let root = SCNNode()
        root.name = "model"
        let materials: [SCNMaterial] = model.materials.map { m in
            let mat = SCNMaterial()
            mat.name = m.name
            mat.diffuse.contents = UIColor(red: CGFloat(m.color.r), green: CGFloat(m.color.g), blue: CGFloat(m.color.b), alpha: 1)
            mat.transparency = CGFloat(m.opacity)
            mat.isDoubleSided = true
            mat.lightingModel = .blinn
            if m.opacity < 0.999 {
                mat.blendMode = .alpha
                mat.writesToDepthBuffer = false
            }
            return mat
        }
        for (index, part) in model.parts.enumerated() {
            guard let geometry = geometry(part) else { continue }
            if materials.indices.contains(part.material) { geometry.materials = [materials[part.material]] }
            let node = SCNNode(geometry: geometry)
            node.name = "part:\(index)"
            if model.materials.indices.contains(part.material), model.materials[part.material].opacity < 0.999 {
                node.renderingOrder = 10
            }
            root.addChildNode(node)
        }
        return root
    }

    static func geometry(_ part: Model3D.Part) -> SCNGeometry? {
        let p = part.positions
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        vertices.reserveCapacity(part.indices.count)
        normals.reserveCapacity(part.indices.count)
        var k = 0
        while k + 2 < part.indices.count {
            let a = p[part.indices[k]]
            let b = p[part.indices[k + 1]]
            let c = p[part.indices[k + 2]]
            let n = normal(a, b, c)
            for v in [a, b, c] {
                vertices.append(SCNVector3(Float(v.x), Float(v.z), Float(-v.y)))
                normals.append(n)
            }
            k += 3
        }
        guard !vertices.isEmpty else { return nil }
        let indices: [UInt32] = Array(0..<UInt32(vertices.count))
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)], elements: [element])
    }

    /// Face normal, turned from Z up to Y up like the points
    private static func normal(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> SCNVector3 {
        let u = b - a
        let v = c - a
        let n = Vec3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        let l = n.length
        guard l > 0 else { return SCNVector3(0, 1, 0) }
        return SCNVector3(Float(n.x / l), Float(n.z / l), Float(-n.y / l))
    }

    /// Writes USDZ; false when SceneKit can't
    static func writeUSDZ(_ model: Model3D, to url: URL) -> Bool {
        let scene = SCNScene()
        scene.rootNode.addChildNode(node(model))
        return scene.write(to: url, options: nil, delegate: nil, progressHandler: nil)
    }

    enum Format: String, CaseIterable, Identifiable {
        case glb, obj, usdz
        var id: String { rawValue }
        var title: String {
            switch self {
            case .glb: return tr("GLB (Blender, web, AI tools)", "GLB (بلندر والويب وأدوات الذكاء الاصطناعي)")
            case .obj: return tr("OBJ + MTL (AutoCAD, 3ds Max, SketchUp)", "OBJ + MTL (أوتوكاد و3ds Max وسكتش أب)")
            case .usdz: return tr("USDZ (view in AR on iPhone and iPad)", "USDZ (عرض بالواقع المعزز على الآيفون والآيباد)")
            }
        }
    }

    /// The model's files named "<base>.glb", "<base>.obj" + ".mtl" and "<base>.usdz", also kept in Files under `keepIn`
    static func files(_ model: Model3D, formats: [Format], base: String, stamp: ExportStamp?, keepIn projectName: String?) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Model-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var urls: [URL] = []
        for format in formats {
            switch format {
            case .glb:
                let url = dir.appendingPathComponent(base + ".glb")
                try model.glb(stamp: stamp).write(to: url, options: .atomic)
                urls.append(url)
            case .obj:
                let objURL = dir.appendingPathComponent(base + ".obj")
                let mtlURL = dir.appendingPathComponent(base + ".mtl")
                let files = model.obj(materialFile: mtlURL.lastPathComponent, stamp: stamp)
                try files.obj.write(to: objURL, atomically: true, encoding: .utf8)
                try files.mtl.write(to: mtlURL, atomically: true, encoding: .utf8)
                urls += [objURL, mtlURL]
            case .usdz:
                let url = dir.appendingPathComponent(base + ".usdz")
                if writeUSDZ(model, to: url) { urls.append(url) }
            }
        }
        if urls.isEmpty { throw ExportDocuments.ExportError.nothingToExport }
        guard let projectName else { return urls }
        let kept = AppFolders.keep(urls, projectName: projectName)
        return kept.count == urls.count ? kept : urls
    }
}

// MARK: - Viewer

/// A turning 3D view of a model: one finger turns it, two fingers move it, pinching zooms. Tapping a part reports its index.
struct Model3DView: UIViewRepresentable {
    let model: Model3D
    /// Changes whenever the model does, so the scene is rebuilt only then
    let revision: Int
    /// Changes to bring the camera back around the whole model
    var framing: Int = 0
    var onTapPart: (Int?) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = .secondarySystemBackground
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        let ambient = SCNNode()
        let light = SCNLight()
        light.type = .ambient
        light.intensity = 450
        ambient.light = light
        scene.rootNode.addChildNode(ambient)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        context.coordinator.show(model, revision: revision)
        context.coordinator.frame(model, framing: framing)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let first = c.revision < 0 || (c.shownParts == 0 && !model.parts.isEmpty)
        if c.revision != revision { c.show(model, revision: revision) }
        if c.framing != framing || first { c.frame(model, framing: framing) }
    }

    final class Coordinator: NSObject {
        var parent: Model3DView
        weak var view: SCNView?
        var revision = -1
        var framing = -1
        var shownParts = 0

        init(_ parent: Model3DView) {
            self.parent = parent
        }

        func show(_ model: Model3D, revision: Int) {
            guard let root = view?.scene?.rootNode else { return }
            root.childNode(withName: "model", recursively: false)?.removeFromParentNode()
            root.addChildNode(Model3DScene.node(model))
            self.revision = revision
            shownParts = model.parts.count
        }

        func frame(_ model: Model3D, framing: Int) {
            guard let view, let root = view.scene?.rootNode, let b = model.bounds else { return }
            self.framing = framing
            let centre = SCNVector3(Float((b.min.x + b.max.x) / 2), Float((b.min.z + b.max.z) / 2), Float(-(b.min.y + b.max.y) / 2))
            let size = max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z, 1)
            root.childNode(withName: "camera", recursively: false)?.removeFromParentNode()
            let camera = SCNCamera()
            camera.zNear = max(0.01, size / 2000)
            camera.zFar = size * 60
            camera.fieldOfView = 50
            let node = SCNNode()
            node.name = "camera"
            node.camera = camera
            node.position = SCNVector3(centre.x + Float(size * 0.55), centre.y + Float(size * 0.75), centre.z + Float(size * 0.95))
            root.addChildNode(node)
            node.look(at: centre)
            view.pointOfView = node
            view.defaultCameraController.target = centre
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            for hit in hits {
                if let name = hit.node.name, name.hasPrefix("part:"), let index = Int(name.dropFirst(5)) {
                    parent.onTapPart(index)
                    return
                }
            }
            parent.onTapPart(nil)
        }
    }
}
