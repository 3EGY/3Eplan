import ARKit
import SceneKit
import SwiftUI
import UIKit

/// Plan coordinates (metres, Z up) ↔ AR world (Y up) of a camera session. In the session the room was scanned in
/// (or one that recognised its saved map) the plan lies as it is; after lining up with two corners it is turned and
/// shifted on the floor.
struct SpatialMapping: Equatable {
    var floorY: Double
    var placement: PlanPlacement = .identity

    func world(_ p: Vec3) -> SIMD3<Float> {
        let q = placement.apply(p.xy)
        return SIMD3<Float>(Float(q.x), Float(p.z + floorY), Float(-q.y))
    }

    func plan(_ w: SIMD3<Float>) -> Vec3 {
        let p = placement.inverse(Self.flat(w))
        return Vec3(p.x, p.y, Double(w.y) - floorY)
    }

    /// A plan direction in the AR world
    func worldDirection(_ d: Vec2) -> SIMD3<Float> {
        let q = placement.applyDirection(d)
        return SIMD3<Float>(Float(q.x), 0, Float(-q.y))
    }

    /// A world point in the session's horizontal axes (x, −z), as PlanPlacement uses them
    static func flat(_ w: SIMD3<Float>) -> Vec2 { Vec2(Double(w.x), Double(-w.z)) }

    /// The plan's frame as an ARKit anchor: plan (x, y, z) sits at anchor (x, z, −y). ARKit keeps the anchor in step with
    /// the room as it corrects itself, and saves it in a room map.
    var anchorTransform: simd_float4x4 {
        let c = Float(cos(placement.yaw)), s = Float(sin(placement.yaw))
        return simd_float4x4(SIMD4<Float>(c, 0, -s, 0), SIMD4<Float>(0, 1, 0, 0), SIMD4<Float>(s, 0, c, 0),
                             SIMD4<Float>(Float(placement.origin.x), Float(floorY), Float(-placement.origin.y), 1))
    }
}

extension SpatialMapping {
    /// Where an anchor made from `anchorTransform` says the plan is now
    init(anchor t: simd_float4x4) {
        let x = t.columns.0
        self.init(floorY: Double(t.columns.3.y),
                  placement: PlanPlacement(yaw: atan2(Double(-x.z), Double(x.x)),
                                           origin: Vec2(Double(t.columns.3.x), Double(-t.columns.3.z))))
    }
}

/// What a tap in the camera view touched, nearest first.
enum PlacementHit {
    case item(UUID)
    case wall(String, Vec3)
    case ceiling(Vec3)
    case floor(Vec3)
}

enum TrackingInfo: Equatable {
    case ready, initializing, relocalizing, tooFast, lowDetail, unavailable

    var message: String? {
        switch self {
        case .ready: return nil
        case .initializing: return tr("Getting ready… move the phone slowly", "جارٍ التجهيز… حرّك الهاتف ببطء")
        case .relocalizing: return tr("Point at the same room slowly until it is recognised", "وجّه الكاميرا إلى نفس الغرفة ببطء حتى يتعرّف عليها")
        case .tooFast: return tr("Move the phone more slowly", "حرّك الهاتف أبطأ")
        case .lowDetail: return tr("Not enough light or detail; aim at the walls", "الإضاءة أو التفاصيل غير كافية؛ وجّه الكاميرا إلى الحوائط")
        case .unavailable: return tr("Camera tracking is not available", "تتبع الكاميرا غير متاح")
        }
    }

    init(_ state: ARCamera.TrackingState) {
        switch state {
        case .normal: self = .ready
        case .notAvailable: self = .unavailable
        case .limited(let reason):
            switch reason {
            case .initializing: self = .initializing
            case .relocalizing: self = .relocalizing
            case .excessiveMotion: self = .tooFast
            case .insufficientFeatures: self = .lowDetail
            @unknown default: self = .initializing
            }
        }
    }
}

/// Camera view that overlays the scanned walls, ceilings and floors and the elements of the design.
struct ARPlacementView: UIViewRepresentable {
    let session: ARSession
    let plan: FloorPlanData
    let mapping: SpatialMapping
    let design: TradeDesign
    let selectedId: UUID?
    /// The chosen room or wall is highlighted; the rest fades
    var target: PlacementTarget = .anywhere
    /// The plan is drawn only once the camera is lined up with it
    var showModel = true
    /// Lining up: taps report the real point they hit instead
    var aligning = false
    /// Points tapped while lining up
    var marks: [SIMD3<Float>] = []
    let onTap: ([PlacementHit]) -> Void
    let onTracking: (TrackingInfo) -> Void
    /// Lining up: the real point tapped (nil when nothing was hit) and the tap's x on the screen
    var onAlignTap: ((SIMD3<Float>?, CGFloat) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = true
        view.autoenablesDefaultLighting = true
        view.rendersContinuously = true
        context.coordinator.view = view
        context.coordinator.buildSurfaces()
        context.coordinator.renderItems()
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        context.coordinator.startPolling()
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let moved = c.lastMapping != mapping || c.lastShowModel != showModel
        if moved || c.lastTarget != target { c.buildSurfaces() }
        if moved || c.lastDesign != design || c.lastSelected != selectedId { c.renderItems() }
        c.lastMapping = mapping
        c.lastShowModel = showModel
        if c.lastMarks != marks { c.renderMarks() }
    }

    static func dismantleUIView(_ view: ARSCNView, coordinator: Coordinator) {
        coordinator.stopPolling()
        view.isPlaying = false
        // Detach without pausing a session that belongs to the scan
        view.session = ARSession()
    }

    final class Coordinator: NSObject {
        var parent: ARPlacementView
        weak var view: ARSCNView?
        var lastDesign: TradeDesign?
        var lastSelected: UUID?
        var lastTarget: PlacementTarget?
        var lastMapping: SpatialMapping?
        var lastShowModel: Bool?
        var lastMarks: [SIMD3<Float>] = []
        private var timer: Timer?
        private var lastTracking: TrackingInfo?

        init(parent: ARPlacementView) { self.parent = parent }

        func startPolling() {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self else { return }
                let info = self.parent.session.currentFrame.map { TrackingInfo($0.camera.trackingState) } ?? .initializing
                if info != self.lastTracking {
                    self.lastTracking = info
                    self.parent.onTracking(info)
                }
            }
        }

        func stopPolling() { timer?.invalidate(); timer = nil }

        // MARK: Surfaces

        func buildSurfaces() {
            lastTarget = parent.target
            guard let root = view?.scene.rootNode else { return }
            root.childNode(withName: "surfaces", recursively: false)?.removeFromParentNode()
            guard parent.showModel else { return }
            let group = SCNNode()
            group.name = "surfaces"
            let mapping = parent.mapping
            let target = parent.target
            let targetRoom: String? = target.room(in: parent.plan)?.id
            for wall in parent.plan.walls {
                let length = PlacementEngine.wallLength(wall)
                guard length > 0.05, wall.height > 0.1 else { continue }
                let plane = SCNPlane(width: CGFloat(length), height: CGFloat(wall.height))
                let inTarget: Bool = target.accepts(wall: wall)
                let chosenWall: Bool = target.wallId == wall.id
                let fill: UIColor = chosenWall ? UIColor.systemOrange.withAlphaComponent(0.22)
                    : UIColor.systemCyan.withAlphaComponent(inTarget ? 0.10 : 0.03)
                plane.materials = [Self.material(fill)]
                let node = SCNNode(geometry: plane)
                node.name = "wall:" + wall.id
                let mid = wall.midpoint
                let center = mapping.world(Vec3(mid.x, mid.y, wall.height / 2))
                let x = simd_normalize(mapping.worldDirection(wall.direction))
                let y = SIMD3<Float>(0, 1, 0)
                let z = simd_cross(x, y)
                node.simdTransform = simd_float4x4(SIMD4<Float>(x, 0), SIMD4<Float>(y, 0), SIMD4<Float>(z, 0), SIMD4<Float>(center, 1))
                let outlineColor: UIColor = chosenWall ? UIColor.systemOrange : UIColor.systemCyan.withAlphaComponent(inTarget ? 0.8 : 0.2)
                node.addChildNode(Self.outline(width: Float(length), height: Float(wall.height), color: outlineColor))
                group.addChildNode(node)
            }
            for room in parent.plan.rooms where room.floorPolygon.count >= 3 && (targetRoom == nil || targetRoom == room.id) {
                for (prefix, z, alpha) in [("floor:", 0.0, 0.05), ("ceil:", room.height, 0.04)] {
                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: room.floorPolygon[0].x, y: room.floorPolygon[0].y))
                    for p in room.floorPolygon.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
                    path.close()
                    let shape = SCNShape(path: path, extrusionDepth: 0)
                    shape.materials = [Self.material(UIColor.systemTeal.withAlphaComponent(alpha))]
                    let node = SCNNode(geometry: shape)
                    node.name = prefix + room.id
                    // Local XY is the plan; local Z points up
                    let origin = mapping.world(Vec3(0, 0, z))
                    node.simdTransform = simd_float4x4(SIMD4<Float>(mapping.worldDirection(Vec2(1, 0)), 0),
                                                       SIMD4<Float>(mapping.worldDirection(Vec2(0, 1)), 0),
                                                       SIMD4<Float>(0, 1, 0, 0), SIMD4<Float>(origin, 1))
                    group.addChildNode(node)
                }
            }
            root.addChildNode(group)
        }

        private static func material(_ color: UIColor) -> SCNMaterial {
            let m = SCNMaterial()
            m.diffuse.contents = color
            m.isDoubleSided = true
            m.lightingModel = .constant
            m.writesToDepthBuffer = false
            return m
        }

        private static func outline(width: Float, height: Float, color: UIColor) -> SCNNode {
            let w = width / 2, h = height / 2
            let corners = [SCNVector3(-w, -h, 0), SCNVector3(w, -h, 0), SCNVector3(w, h, 0), SCNVector3(-w, h, 0)]
            let source = SCNGeometrySource(vertices: corners)
            let indices: [UInt16] = [0, 1, 1, 2, 2, 3, 3, 0]
            let element = SCNGeometryElement(indices: indices, primitiveType: .line)
            let geometry = SCNGeometry(sources: [source], elements: [element])
            let m = SCNMaterial()
            m.diffuse.contents = color
            m.lightingModel = .constant
            geometry.materials = [m]
            return SCNNode(geometry: geometry)
        }

        // MARK: Elements

        func renderItems() {
            lastDesign = parent.design
            lastSelected = parent.selectedId
            guard let root = view?.scene.rootNode else { return }
            root.childNode(withName: "items", recursively: false)?.removeFromParentNode()
            guard parent.showModel else { return }
            let group = SCNNode()
            group.name = "items"
            let mapping = parent.mapping
            let plan = parent.plan
            for item in parent.design.items {
                let selected = item.id == parent.selectedId
                // The element's real shape where it is in the room
                let node = ItemNodes.node(for: item, plan: plan, place: { p in
                    let w = mapping.world(p)
                    return SCNVector3(w.x, w.y, w.z)
                }, highlighted: selected)
                node.name = "item:" + item.id.uuidString
                // Small things get a marker ring so they stay easy to see and tap
                if item.catalog.mount != .floor, max(item.resolvedSize.x, item.resolvedSize.z) < 0.2 {
                    let ring = SCNNode(geometry: SCNSphere(radius: selected ? 0.05 : 0.035))
                    let m = SCNMaterial()
                    m.diffuse.contents = item.ink.withAlphaComponent(0.25)
                    m.lightingModel = .constant
                    m.writesToDepthBuffer = false
                    ring.geometry?.materials = [m]
                    ring.simdPosition = mapping.world(item.position)
                    node.addChildNode(ring)
                }
                let top = item.catalog.mount == .floor ? item.resolvedSize.z + 0.08
                    : item.catalog.mount == .ceiling ? item.position.z - item.resolvedSize.z - 0.12 : item.position.z + item.resolvedSize.z / 2 + 0.06
                let label = Self.label(item.catalog.code + (item.status == .existing ? "" : " ✦"), above: 0)
                label.simdPosition = mapping.world(Vec3(item.position.x, item.position.y, top))
                node.addChildNode(label)
                group.addChildNode(node)
            }
            root.addChildNode(group)
        }

        private static func label(_ text: String, above: Float) -> SCNNode {
            let geometry = SCNText(string: text, extrusionDepth: 0)
            geometry.font = UIFont.systemFont(ofSize: 10, weight: .bold)
            geometry.flatness = 0.2
            let m = SCNMaterial()
            m.diffuse.contents = UIColor.white
            m.lightingModel = .constant
            geometry.materials = [m]
            let node = SCNNode(geometry: geometry)
            let (lo, hi) = geometry.boundingBox
            node.pivot = SCNMatrix4MakeTranslation((hi.x - lo.x) / 2 + lo.x, lo.y, 0)
            node.scale = SCNVector3(0.004, 0.004, 0.004)
            node.position = SCNVector3(0, above, 0)
            node.constraints = [SCNBillboardConstraint()]
            return node
        }

        /// Small orange balls where the corners were tapped
        func renderMarks() {
            lastMarks = parent.marks
            guard let root = view?.scene.rootNode else { return }
            root.childNode(withName: "marks", recursively: false)?.removeFromParentNode()
            let group = SCNNode()
            group.name = "marks"
            for p in parent.marks {
                let ball = SCNSphere(radius: 0.025)
                let m = SCNMaterial()
                m.diffuse.contents = UIColor.systemOrange
                m.lightingModel = .constant
                ball.materials = [m]
                let node = SCNNode(geometry: ball)
                node.simdPosition = p
                group.addChildNode(node)
            }
            root.addChildNode(group)
        }

        // MARK: Taps

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let location = gesture.location(in: view)
            if parent.aligning {
                // The real surface under the finger: a wall, the floor or a corner between them
                var point: SIMD3<Float>?
                if let query = view.raycastQuery(from: location, allowing: .estimatedPlane, alignment: .any),
                   let hit = view.session.raycast(query).first {
                    let c = hit.worldTransform.columns.3
                    point = SIMD3<Float>(c.x, c.y, c.z)
                }
                parent.onAlignTap?(point, location.x)
                return
            }
            let results = view.hitTest(location, options: [
                .searchMode: SCNHitTestSearchMode.all.rawValue,
                .backFaceCulling: false,
                .ignoreHiddenNodes: true,
            ])
            var hits: [PlacementHit] = []
            for r in results {
                guard let name = Self.name(of: r.node) else { continue }
                let w = r.worldCoordinates
                let p = parent.mapping.plan(SIMD3<Float>(w.x, w.y, w.z))
                if name.hasPrefix("item:"), let id = UUID(uuidString: String(name.dropFirst(5))) {
                    hits.append(.item(id))
                } else if name.hasPrefix("wall:") {
                    hits.append(.wall(String(name.dropFirst(5)), p))
                } else if name.hasPrefix("ceil:") {
                    hits.append(.ceiling(p))
                } else if name.hasPrefix("floor:") {
                    hits.append(.floor(p))
                }
            }
            parent.onTap(hits)
        }

        private static func name(of node: SCNNode) -> String? {
            var current: SCNNode? = node
            while let n = current {
                if let name = n.name, name.contains(":") { return name }
                current = n.parent
            }
            return nil
        }
    }
}
