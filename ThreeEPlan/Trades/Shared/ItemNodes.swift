import SceneKit
import UIKit

/// SceneKit nodes of elements, built from the same shapes as the 3D model and its exports (ItemShapes): plates with
/// rockers and sockets, lights that glow, basins, beds, sofas. Used by the room viewer and the camera.
enum ItemNodes {
    /// The element's shape. `place` turns plan points (metres, z up) into the scene's coordinates.
    static func node(for item: PlanItem, plan: FloorPlanData?, place: (Vec3) -> SCNVector3, highlighted: Bool = false) -> SCNNode {
        let node = SCNNode()
        let accent: DrawingColor = item.status == .existing
            ? DrawingColor(0.20, 0.55, 0.30) : (Model3D.color(item.layer) ?? Model3D.color(item.trade))
        for (tone, mesh) in ItemShapes.meshes(for: item, in: plan) {
            guard let geometry = geometry(mesh, place: place) else { continue }
            geometry.materials = [material(tone, color: ItemShapes.color(tone, typeId: item.typeId, accent: accent),
                                           highlighted: highlighted ? accent : nil)]
            let child = SCNNode(geometry: geometry)
            if tone.opacity < 0.999 { child.renderingOrder = 10 }
            node.addChildNode(child)
        }
        return node
    }

    static func material(_ tone: ShapeTone, color: DrawingColor, highlighted: DrawingColor? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color.ui
        m.lightingModel = .blinn
        m.isDoubleSided = true
        switch tone {
        case .glow:
            m.emission.contents = color.ui
        case .metal:
            m.specular.contents = UIColor(white: 0.9, alpha: 1)
            m.shininess = 0.8
        case .glass, .water, .screen:
            m.specular.contents = UIColor.white
            m.shininess = 0.9
        default:
            m.specular.contents = UIColor(white: 0.15, alpha: 1)
        }
        if tone.opacity < 0.999 {
            m.transparency = CGFloat(tone.opacity)
            m.blendMode = .alpha
            m.writesToDepthBuffer = false
        }
        if let highlighted, tone != .glow {
            m.emission.contents = highlighted.ui.withAlphaComponent(1).blended(0.45)
        }
        return m
    }

    /// Triangles with a normal per face, so flat surfaces light evenly
    static func geometry(_ part: Model3D.Part, place: (Vec3) -> SCNVector3) -> SCNGeometry? {
        let p = part.positions.map(place)
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        vertices.reserveCapacity(part.indices.count)
        normals.reserveCapacity(part.indices.count)
        var k = 0
        while k + 2 < part.indices.count {
            let a = p[part.indices[k]], b = p[part.indices[k + 1]], c = p[part.indices[k + 2]]
            let u = SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z)
            let v = SIMD3<Float>(c.x - a.x, c.y - a.y, c.z - a.z)
            var n = simd_cross(u, v)
            let l = simd_length(n)
            n = l > 0 ? n / l : SIMD3<Float>(0, 1, 0)
            for q in [a, b, c] {
                vertices.append(q)
                normals.append(SCNVector3(n.x, n.y, n.z))
            }
            k += 3
        }
        guard !vertices.isEmpty else { return nil }
        let element = SCNGeometryElement(indices: Array(0..<UInt32(vertices.count)), primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)], elements: [element])
    }
}

private extension UIColor {
    /// Mixed toward black: amount 1 = the colour, 0 = black
    func blended(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * amount, green: g * amount, blue: b * amount, alpha: 1)
    }
}
