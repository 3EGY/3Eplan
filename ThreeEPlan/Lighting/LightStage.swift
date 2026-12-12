import SceneKit
import SwiftUI
import UIKit

/// Something tapped in the lighting scene
struct LightHit {
    /// wall, floor, ceiling, trade element…
    var type: String
    var id: String
    var point: Vec3
}

/// The project lit by its lamps and the daylight. The light itself is worked out elsewhere (`LightWorker`); this shows
/// it, with a glow around the lamps and a small dot on each switch, and holds the camera.
@MainActor
final class LightStage: NSObject {
    struct Lamp {
        var id: UUID
        var level: Double
        var color: UIColor
        var lumens: Double
        var beam: Double
        var shape: LightShape
        var onCeiling: Bool
    }

    struct SwitchDot {
        var id: UUID
        var at: Vec3
        var isOn: Bool
    }

    private struct Piece {
        let node: SCNNode
        let points: SCNGeometrySource
        let faces: SCNGeometryElement
        let material: SCNMaterial
        let type: String
        let id: String
        let count: Int
    }

    /// Nodes that take taps
    private static let solid = 1
    private static let glow = 2

    let scene = SCNScene()
    var onTap: ([LightHit]) -> Void = { _ in }
    private(set) var inside = false

    private weak var view: LayoutAwareSCNView?
    private let model = SCNNode()
    private let marks = SCNNode()
    private let cameraNode = SCNNode()
    private var chosen: SCNNode?
    private var chosenId: String?
    private var pieces: [Piece] = []
    private var plan: FloorPlanData?
    private var framed = false
    private var ceilings = false
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var pan: UIPanGestureRecognizer?
    private var pinch: UIPinchGestureRecognizer?

    override init() {
        super.init()
        scene.background.contents = UIColor(red: 0.02, green: 0.024, blue: 0.04, alpha: 1)
        scene.rootNode.addChildNode(model)
        scene.rootNode.addChildNode(marks)
        let camera = SCNCamera()
        camera.zNear = 0.03
        camera.zFar = 300
        camera.fieldOfView = 50
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 10, 10)
        cameraNode.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(cameraNode)
    }

    func makeView() -> LayoutAwareSCNView {
        let v = LayoutAwareSCNView()
        v.onLayout = { [weak self] in self?.frameIfNeeded() }
        v.scene = scene
        v.pointOfView = cameraNode
        v.backgroundColor = .black
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = false
        v.antialiasingMode = .multisampling4X
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        v.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.isEnabled = false
        v.addGestureRecognizer(pan)
        self.pan = pan
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.isEnabled = false
        v.addGestureRecognizer(pinch)
        self.pinch = pinch
        view = v
        return v
    }

    // MARK: - The model

    private static func place(_ v: Vec3) -> SCNVector3 { SCNVector3(Float(v.x), Float(v.z), Float(-v.y)) }
    private static func unplace(_ v: SCNVector3) -> Vec3 { Vec3(Double(v.x), Double(-v.z), Double(v.y)) }

    func load(_ mesh: LightMesh, plan: FloorPlanData) {
        self.plan = plan
        for child in model.childNodes { child.removeFromParentNode() }
        pieces = []
        var made: [String: SCNMaterial] = [:]
        for part in mesh.model.parts {
            let points = part.positions.map { Self.place($0) }
            let indices = part.indices.map { UInt32($0) }
            guard !points.isEmpty, !indices.isEmpty else {
                let nowhere = SCNGeometrySource(vertices: [SCNVector3(0, 0, 0)])
                let nothing = SCNGeometryElement(indices: [UInt32(0), 0, 0], primitiveType: .triangles)
                pieces.append(Piece(node: SCNNode(), points: nowhere, faces: nothing, material: SCNMaterial(), type: "", id: "", count: 0))
                continue
            }
            var type = "", id = ""
            for (key, value) in part.info {
                if key == "type" { type = value }
                if key == "id" { id = value }
            }
            var opacity = 1.0
            if mesh.model.materials.indices.contains(part.material), type != "ceiling" { opacity = mesh.model.materials[part.material].opacity }
            let key = String(Int(opacity * 100))
            let material = made[key] ?? Self.surface(opacity)
            made[key] = material
            let node = SCNNode()
            node.name = "part:\(pieces.count)"
            node.categoryBitMask = Self.solid
            if opacity < 0.999 { node.renderingOrder = 10 }
            let source = SCNGeometrySource(vertices: points)
            let faces = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let black = Data(count: points.count * 12)
            node.geometry = Self.geometry(source, faces, black, points.count, material)
            model.addChildNode(node)
            pieces.append(Piece(node: node, points: source, faces: faces, material: material, type: type, id: id, count: points.count))
        }
        showCeilings(ceilings)
        choose(chosenId)
        frameIfNeeded()
    }

    /// Its colour is all in its points: the light on them is worked out beforehand
    private static func surface(_ opacity: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.isDoubleSided = true
        if opacity < 0.999 {
            // The colours of the points alone decide how solid SceneKit draws it, so it is told here
            let share = String(format: "%.3f", opacity)
            m.shaderModifiers = [.fragment: "#pragma transparent\n#pragma body\n_output.color *= \(share);"]
            m.transparency = 0.99
            m.blendMode = .alpha
            m.writesToDepthBuffer = false
        }
        return m
    }

    private static func geometry(_ points: SCNGeometrySource, _ faces: SCNGeometryElement, _ colors: Data, _ count: Int, _ material: SCNMaterial) -> SCNGeometry {
        let color = SCNGeometrySource(data: colors, semantic: .color, vectorCount: count, usesFloatComponents: true,
                                      componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let g = SCNGeometry(sources: [points, color], elements: [faces])
        g.materials = [material]
        return g
    }

    /// Colours of each part, as `LightPainter` made them
    func paint(_ colors: [Data], sky: DrawingColor) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        for (i, p) in pieces.enumerated() where i < colors.count && p.count > 0 && colors[i].count == p.count * 12 {
            p.node.geometry = Self.geometry(p.points, p.faces, colors[i], p.count, p.material)
        }
        scene.background.contents = sky.ui
        SCNTransaction.commit()
    }

    func showCeilings(_ on: Bool) {
        ceilings = on
        for p in pieces where p.type == "ceiling" { p.node.isHidden = !(on || inside) }
    }

    // MARK: - Lamps and switches

    /// White in the middle, fading to black: added to what is behind it
    private static let halo: UIImage = {
        let size = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let stops: [(CGFloat, CGFloat)] = [(0, 0.9), (0.12, 0.45), (0.4, 0.1), (1, 0)]
            let colors = stops.map { UIColor(white: $0.1, alpha: 1).cgColor } as CFArray
            let places = stops.map { $0.0 }
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: places) else { return }
            let centre = CGPoint(x: 64, y: 64)
            context.cgContext.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 64, options: [])
        }
    }()

    /// Bright at the lamp, dark at the floor
    private static let ray: UIImage = {
        let size = CGSize(width: 4, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(white: 0.5, alpha: 1).cgColor, UIColor(white: 0.12, alpha: 1).cgColor, UIColor.black.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1]) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
        }
    }()

    private static func added(_ image: UIImage, _ color: UIColor, _ strength: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.diffuse.intensity = CGFloat(strength)
        m.multiply.contents = color
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// A glow that always faces the camera. It is drawn as if it were `ahead` metres nearer, or what the lamp hangs on
    /// would cut it in half.
    private static func glowing(_ at: Vec3, size: Double, color: UIColor, strength: Double, ahead: Double) -> SCNNode {
        let plane = SCNPlane(width: CGFloat(size), height: CGFloat(size))
        let m = added(halo, color, strength)
        let nearer = String(format: "%.2f", ahead)
        m.shaderModifiers = [.geometry: """
        float4 seen = scn_node.modelViewTransform * _geometry.position;
        float share = max(1.0 - \(nearer) / max(length(seen.xyz), 0.01), 0.7);
        seen.xyz *= share;
        _geometry.position = scn_node.inverseModelViewTransform * seen;
        """]
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.position = place(at)
        node.constraints = [SCNBillboardConstraint()]
        node.renderingOrder = 20
        node.categoryBitMask = glow
        return node
    }

    func setLamps(_ lamps: [Lamp], beams: [LightBaker.Beam], switches: [SwitchDot], halo showHalo: Bool, cones: Bool, hidden: Bool) {
        for child in marks.childNodes { child.removeFromParentNode() }
        guard !hidden else { return }
        var place: [UUID: LightBaker.Beam] = [:]
        for b in beams { place[b.id] = b }
        for lamp in lamps {
            guard lamp.level > 0, let b = place[lamp.id] else { continue }
            if showHalo {
                let power = min(1.6, (lamp.lumens * lamp.level / 900).squareRoot())
                marks.addChildNode(Self.glowing(b.at, size: 0.35 + 0.5 * power, color: lamp.color, strength: 0.7, ahead: lamp.onCeiling ? 0.9 : 0.3))
            }
            if cones, lamp.beam < 150, lamp.shape != .round {
                marks.addChildNode(Self.cone(b, lamp, 1))
                if lamp.shape == .upDown { marks.addChildNode(Self.cone(b, lamp, -1)) }
            }
        }
        for s in switches {
            let color = s.isOn ? UIColor(red: 0.19, green: 0.88, blue: 0.44, alpha: 1) : UIColor(red: 1, green: 0.54, blue: 0.12, alpha: 1)
            let ball = SCNSphere(radius: 0.011)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = color
            ball.materials = [m]
            let dot = SCNNode(geometry: ball)
            dot.position = Self.place(s.at)
            dot.categoryBitMask = Self.glow
            marks.addChildNode(dot)
            let shine = Self.glowing(s.at, size: 0.13, color: color, strength: 0.8, ahead: 0.08)
            marks.addChildNode(shine)
            // Easier to hit than the switch itself
            let target = SCNNode(geometry: SCNSphere(radius: 0.07))
            let clear = SCNMaterial()
            clear.lightingModel = .constant
            clear.colorBufferWriteMask = []
            clear.writesToDepthBuffer = false
            target.geometry?.materials = [clear]
            target.position = Self.place(s.at)
            target.name = "switch:" + s.id.uuidString
            target.categoryBitMask = Self.solid
            marks.addChildNode(target)
        }
    }

    private static func cone(_ b: LightBaker.Beam, _ lamp: Lamp, _ way: Float) -> SCNNode {
        let a = place(b.axis), at = place(b.at)
        var axis = simd_float3(a.x, a.y, a.z) * way
        axis = simd_length(axis) > 0.001 ? simd_normalize(axis) : simd_float3(0, -1, 0)
        // Down to the floor, or a step ahead
        let height: Float = axis.y < -0.2 ? min(4, max(at.y, 0.1) / -axis.y) : 1.2
        let angle = Float(min(lamp.beam, 130) / 2 * Double.pi / 180)
        let shape = SCNCone(topRadius: 0.01, bottomRadius: CGFloat(tan(angle) * height), height: CGFloat(height))
        let clear = SCNMaterial()
        clear.colorBufferWriteMask = []
        clear.writesToDepthBuffer = false
        shape.materials = [added(ray, lamp.color, 0.5 * max(0.25, lamp.level)), clear, clear]
        let node = SCNNode(geometry: shape)
        let down = simd_float3(0, -1, 0)
        node.simdOrientation = simd_dot(down, axis) < -0.999 ? simd_quatf(angle: .pi, axis: simd_float3(1, 0, 0)) : simd_quatf(from: down, to: axis)
        node.simdPosition = simd_float3(at.x, at.y, at.z) + axis * (height / 2)
        node.renderingOrder = 15
        node.categoryBitMask = glow
        return node
    }

    /// A frame around the element in hand
    func choose(_ id: String?) {
        chosenId = id
        chosen?.removeFromParentNode()
        chosen = nil
        guard let id else { return }
        var low = simd_float3(repeating: .infinity), high = simd_float3(repeating: -.infinity)
        for p in pieces where p.id == id {
            let box = p.node.boundingBox
            low = simd_min(low, simd_float3(box.min.x, box.min.y, box.min.z))
            high = simd_max(high, simd_float3(box.max.x, box.max.y, box.max.z))
        }
        guard low.x <= high.x else { return }
        let size = high - low + simd_float3(repeating: 0.08)
        let box = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.systemOrange
        m.fillMode = .lines
        m.isDoubleSided = true
        box.materials = [m]
        let node = SCNNode(geometry: box)
        node.simdPosition = (low + high) / 2
        node.categoryBitMask = Self.glow
        scene.rootNode.addChildNode(node)
        chosen = node
    }

    // MARK: - Camera

    /// Once the view has its real size and there is something to show
    private func frameIfNeeded() {
        guard !framed, !pieces.isEmpty, let view, view.bounds.width > 0, view.bounds.height > 0 else { return }
        framed = true
        overview()
    }

    func overview() {
        guard let plan, let view else { return }
        inside = false
        pan?.isEnabled = false
        pinch?.isEnabled = false
        showCeilings(ceilings)
        let b = plan.bounds
        let height = max(plan.maxHeight, 2)
        let middle = Vec3((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, height / 2)
        // From the south, a little from the west, high enough to see into the rooms
        let way = Vec3(0.28, 0.72, -0.95)
        let ahead = way * (1 / way.length)
        let side = Vec3(ahead.y, -ahead.x, 0) * (1 / max(Vec2(ahead.x, ahead.y).length, 1e-6))
        let up = Vec3(side.y * ahead.z, -side.x * ahead.z, side.x * ahead.y - side.y * ahead.x)
        // Far enough to see all of it, however narrow the view
        let tall = tan(25 * Double.pi / 180) * 0.9
        let wide = tall * Double(view.bounds.width / max(view.bounds.height, 1))
        var far = 3.0
        for x in [b.min.x, b.max.x] {
            for y in [b.min.y, b.max.y] {
                for z in [0, height] {
                    let c = Vec3(x, y, z) - middle
                    let depth = Self.dot(c, ahead)
                    let across = abs(Self.dot(c, side)) / wide - depth
                    let over = abs(Self.dot(c, up)) / tall - depth
                    far = max(far, max(across, over))
                }
            }
        }
        let target = Self.place(middle)
        cameraNode.camera?.fieldOfView = 50
        cameraNode.position = Self.place(middle - ahead * far)
        cameraNode.look(at: target)
        view.pointOfView = cameraNode
        view.allowsCameraControl = true
        view.defaultCameraController.target = target
    }

    private static func dot(_ a: Vec3, _ b: Vec3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

    /// Stands at a spot of the plan, at eye height, looking toward another
    func stand(_ at: Vec2, look: Vec2? = nil) {
        guard let view else { return }
        let walking = inside && look == nil
        if !inside {
            inside = true
            view.allowsCameraControl = false
            pan?.isEnabled = true
            pinch?.isEnabled = true
            showCeilings(ceilings)
            cameraNode.camera?.fieldOfView = 68
        }
        view.pointOfView = cameraNode
        if let look {
            let d = look - at
            yaw = Float(atan2(-d.x, d.y))
            pitch = -0.08
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = walking ? 0.45 : 0
        cameraNode.position = Self.place(Vec3(at.x, at.y, 1.6))
        SCNTransaction.commit()
        turn()
    }

    private func turn() {
        pitch = min(max(pitch, -1.45), 1.45)
        let around = simd_quatf(angle: yaw, axis: simd_float3(0, 1, 0))
        let up = simd_quatf(angle: pitch, axis: simd_float3(1, 0, 0))
        cameraNode.simdOrientation = around * up
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard inside, let view, view.bounds.height > 0 else { return }
        let d = g.translation(in: view)
        g.setTranslation(.zero, in: view)
        let fov = Float(cameraNode.camera?.fieldOfView ?? 60) * .pi / 180
        let k = fov / Float(view.bounds.height)
        yaw += Float(d.x) * k
        pitch += Float(d.y) * k
        turn()
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard inside, let camera = cameraNode.camera else { return }
        camera.fieldOfView = min(max(camera.fieldOfView / g.scale, 28), 95)
        g.scale = 1
    }

    // MARK: - Taps and pictures

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let view else { return }
        let found = view.hitTest(g.location(in: view), options: [
            .categoryBitMask: Self.solid,
            .searchMode: SCNHitTestSearchMode.all.rawValue,
            .ignoreHiddenNodes: true,
            .backFaceCulling: false,
        ])
        var hits: [LightHit] = []
        for h in found {
            guard let name = h.node.name else { continue }
            let point = Self.unplace(h.worldCoordinates)
            if name.hasPrefix("switch:") {
                hits.append(LightHit(type: "trade element", id: String(name.dropFirst(7)), point: point))
            } else if name.hasPrefix("part:"), let i = Int(name.dropFirst(5)), pieces.indices.contains(i) {
                hits.append(LightHit(type: pieces[i].type, id: pieces[i].id, point: point))
            }
        }
        onTap(hits)
    }

    func picture() -> UIImage? { view?.snapshot() }
}

/// Shows a `LightStage`
struct LightSceneView: UIViewRepresentable {
    let stage: LightStage

    func makeUIView(context: Context) -> LayoutAwareSCNView { stage.makeView() }
    func updateUIView(_ view: LayoutAwareSCNView, context: Context) {}
}
