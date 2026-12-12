import SceneKit
import UIKit
import simd

struct ViewOptions: Equatable {
    var showCeiling = false
    var showDimensions = true
    var selectedRoomId: String?
    var selectedWallId: String?
    var pendingPoint: Vec3?
    var includeAnnotations = true
    var showPhotos = false
    var selectedColumnId: String?
    /// The ceiling is translucent in the 3D viewer and opaque when rendering AI images
    var ceilingOpacity: CGFloat = 0.55
    /// Trade elements drawn in the model (empty = none)
    var items: [PlanItem] = []
    /// Conduit and pipe runs between those elements
    var routes: [TradeRoute] = []
    /// Doors and windows drawn in their openings (in AI images the openings stay empty)
    var showOpenings = true
    /// Objects the scanner saw
    var showObjects = false
    /// Layers left out, by their id (A-WALL, A-WINDOW…)
    var hiddenLayers: Set<String> = []
    /// The element drawn as selected
    var picked: SurveyPick?
}

extension Vec3 {
    var scn: SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }
    var simd: simd_float3 { simd_float3(Float(x), Float(y), Float(z)) }
}

/// Fills a “Z up” container node with the whitebox, dimension labels and annotations.
/// The caller rotates the container -90° about X to make it SceneKit's Y up.
enum SceneBuilder {
    static let geometryCategory = 1
    static let labelCategory = 2

    private static let wallColor = UIColor(white: 0.97, alpha: 1)
    private static let selectedColor = UIColor.systemOrange
    private static let dimColor = UIColor.systemBlue
    private static let measureColor = UIColor.systemOrange

    /// Label scale: the bigger the home, the farther the camera, so labels grow to stay readable
    private static var labelScale: Float = 1

    static func populate(_ root: SCNNode, plan: FloorPlanData, options: ViewOptions) {
        let b = plan.bounds
        labelScale = Float(max(1, max(b.max.x - b.min.x, b.max.y - b.min.y) / 5))
        let wb = WhiteboxBuilder.build(plan)
        let wallMat = material(wallColor)
        let selMat = material(selectedColor.withAlphaComponent(0.9))
        func shown(_ layer: String) -> Bool { !options.hiddenLayers.contains(layer) }

        for box in wb.walls where shown(PlanLayers.wall) {
            let node = boxNode(box, material: box.ownerId == options.selectedWallId ? selMat : wallMat)
            node.name = "wall:\(box.ownerId)"
            root.addChildNode(node)
        }

        for slab in wb.floors where shown(PlanLayers.floor) {
            let tint = slab.roomId == options.selectedRoomId || options.picked == .room(slab.roomId)
                ? UIColor.systemBlue.withAlphaComponent(0.18).blended(over: UIColor(white: 0.9, alpha: 1))
                : UIColor(white: 0.88, alpha: 1)
            let node = slabNode(slab, material: material(tint), depth: 0.02)
            node.name = "floor:\(slab.roomId)"
            root.addChildNode(node)
        }

        if options.showCeiling {
            for slab in wb.ceilings {
                let node = slabNode(slab, material: material(UIColor(white: 0.95, alpha: 1), transparency: options.ceilingOpacity), depth: 0.02)
                node.name = "ceiling:\(slab.roomId)"
                // See-through: taps go to what is under it
                node.categoryBitMask = labelCategory
                root.addChildNode(node)
            }
        }

        let selColumn = material(selectedColor.withAlphaComponent(0.9))
        for box in wb.columns where shown(PlanLayers.column) {
            let node = boxNode(box, material: box.ownerId == options.selectedColumnId ? selColumn : wallMat)
            node.name = "column:\(box.ownerId)"
            root.addChildNode(node)
        }
        addParts(root, plan: plan, options: options)

        if options.showDimensions && shown(PlanLayers.column) {
            for c in plan.columns where options.selectedRoomId == nil || plan.rooms.first(where: { $0.id == options.selectedRoomId }).map({ Geo.pointInPolygon(c.center, $0.floorPolygon) || Geo.distanceToEdges(c.center, polygon: $0.floorPolygon) < 0.5 }) == true {
                root.addChildNode(label(L10n.column(c), at: Vec3(c.center.x, c.center.y, c.height + 0.15),
                                        color: c.id == options.selectedColumnId ? selectedColor : .systemIndigo, fontSize: 11))
            }
        }

        if options.showDimensions {
            addDimensionLabels(root, plan: plan, options: options)
        }

        if !options.items.isEmpty {
            let items = options.items.filter { shown(PlanLayers.itemLayerId($0)) }
            addItems(root, plan: plan, items: items, roomFilter: options.selectedRoomId, picked: options.picked)
            if !options.routes.isEmpty {
                var design = TradeDesign()
                design.items = options.items
                design.routes = options.routes.filter { shown(PlanLayers.routeLayerId($0.layer)) }
                addRoutes(root, design: design, roomFilter: options.selectedRoomId, picked: options.picked)
            }
        }

        if options.includeAnnotations && options.showPhotos {
            addSitePhotos(root, plan: plan, roomFilter: options.selectedRoomId)
        }

        if options.includeAnnotations {
            if shown(PlanLayers.note) { addAnnotations(root, plan: plan) }
            if let p = options.pendingPoint {
                let s = SCNNode(geometry: SCNSphere(radius: 0.04))
                s.geometry?.firstMaterial = flatMaterial(measureColor)
                s.position = p.scn
                root.addChildNode(s)
            }
        }
    }

    // MARK: - Doors, windows, stairs and scanned objects

    /// The same parts as the exported 3D model: door leaves, see-through windows in their frames, the glass above and
    /// below them, stairs with the arrow that points up, and what the scanner saw
    private static func addParts(_ root: SCNNode, plan: FloorPlanData, options: ViewOptions) {
        var model = Model3D(name: "")
        if options.showOpenings { Model3D.addOpenings(&model, plan: plan) }
        Model3D.addStairs(&model, plan: plan)
        if options.showObjects { Model3D.addFixtures(&model, plan: plan) }
        for part in model.parts {
            var details: [String: String] = [:]
            for (key, value) in part.info where details[key] == nil { details[key] = value }
            guard let id = details["id"], model.materials.indices.contains(part.material) else { continue }
            if let layer = details["layer"], options.hiddenLayers.contains(layer) { continue }
            guard let geometry = ItemNodes.geometry(part, place: { $0.scn }) else { continue }
            let pick: SurveyPick
            let name: String
            switch details["type"] ?? "" {
            case "stairs":
                pick = .stair(id)
                name = "stair:" + id
            case "scanned object":
                pick = .object(id)
                name = "object:" + id
            default:
                pick = .opening(id)
                name = "opening:" + id
            }
            let look = model.materials[part.material]
            let mat = material(options.picked == pick ? selectedColor : look.color.ui, transparency: CGFloat(look.opacity))
            let node = SCNNode(geometry: geometry)
            if look.opacity < 0.999 {
                mat.blendMode = .alpha
                mat.writesToDepthBuffer = false
                node.renderingOrder = 10
            }
            geometry.materials = [mat]
            node.name = name
            root.addChildNode(node)
        }
    }

    // MARK: - Trade elements

    /// Every element with its real shape (the same as the 3D model and its exports)
    private static func addItems(_ root: SCNNode, plan: FloorPlanData, items: [PlanItem], roomFilter: String?, picked: SurveyPick?) {
        for item in items where roomFilter == nil || item.roomId == roomFilter {
            let node = ItemNodes.node(for: item, plan: plan, place: { $0.scn }, highlighted: picked == .item(item.id))
            node.name = "item:\(item.id.uuidString)"
            root.addChildNode(node)
        }
    }

    /// Runs as tubes: up from the element, along the ceiling (or the floor), down to the other one, side by side where
    /// they share a stretch
    private static func addRoutes(_ root: SCNNode, design: TradeDesign, roomFilter: String?, picked: SurveyPick?) {
        let lanes = RouteDrawing.lanes(design.routes, in: design, gap: RouteDrawing.tubeGap)
        for route in design.routes {
            guard let lane = lanes[route.id] else { continue }
            if let roomFilter, ![route.startId, route.endId].contains(where: { design.item($0)?.roomId == roomFilter }) { continue }
            let points = RouteDrawing.path3D(route, lane: lane, in: design)
            let colour = (Model3D.color(route.layer) ?? Model3D.color(route.layer.trade ?? .electrical)).ui
            let material = SCNMaterial()
            material.diffuse.contents = picked == .route(route.id) ? selectedColor : colour
            material.lightingModel = .blinn
            if route.underFloor { material.transparency = 0.75 }
            let radius = CGFloat(max(Double(route.diameterMM), 16) / 2000)
            let node = SCNNode()
            node.name = "route:\(route.id.uuidString)"
            for (p, q) in zip(points, points.dropFirst()) {
                let v = q - p
                guard v.length > 0.001 else { continue }
                let tube = SCNCylinder(radius: radius, height: CGFloat(v.length))
                tube.radialSegmentCount = 10
                tube.materials = [material]
                let piece = SCNNode(geometry: tube)
                piece.position = ((p + q) * 0.5).scn
                piece.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(v.simd))
                node.addChildNode(piece)
            }
            root.addChildNode(node)
        }
    }

    // MARK: - Dimension labels

    private static func addDimensionLabels(_ root: SCNNode, plan: FloorPlanData, options: ViewOptions) {
        let roomFilter = options.selectedRoomId

        for room in plan.rooms where room.floorPolygon.count >= 3 {
            let c = Geo.centroid(room.floorPolygon)
            if !options.hiddenLayers.contains(PlanLayers.roomText) {
                let text = String(localized: "\(room.name) \(Fmt.area(room.area)) m² · Height \(Fmt.mm(room.height))")
                root.addChildNode(label(text, at: Vec3(c.x, c.y, 0.15), color: .label, fontSize: 13))
            }

            // Vertical ceiling-height ruler in one corner of the room
            guard roomFilter == nil || roomFilter == room.id else { continue }
            let corner = room.floorPolygon[0]
            let p = corner + (c - corner).normalized * 0.25
            let ruler = SCNNode(geometry: SCNCylinder(radius: 0.008, height: CGFloat(room.height)))
            ruler.geometry?.firstMaterial = flatMaterial(dimColor)
            ruler.position = Vec3(p.x, p.y, room.height / 2).scn
            ruler.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            ruler.categoryBitMask = labelCategory
            root.addChildNode(ruler)
            for z in [0.0, room.height] {
                let tick = SCNNode(geometry: SCNBox(width: 0.12, height: 0.12, length: 0.008, chamferRadius: 0))
                tick.geometry?.firstMaterial = flatMaterial(dimColor)
                tick.position = Vec3(p.x, p.y, z).scn
                tick.categoryBitMask = labelCategory
                root.addChildNode(tick)
            }
            root.addChildNode(label(String(localized: "H \(Fmt.mm(room.height))"), at: Vec3(p.x, p.y, room.height / 2), color: dimColor, fontSize: 12))
        }

        for wall in plan.walls {
            let isSelected = wall.id == options.selectedWallId
            let inRoom = roomFilter == nil || wall.roomIds.contains(roomFilter!)
            guard inRoom || isSelected else { continue }
            var text = Fmt.mm(wall.length)
            if let m = wall.measuredLength { text += String(localized: " (measured \(Fmt.mm(m)))") }
            if let h = plan.differingWallHeight(wall) { text += String(localized: " · H \(Fmt.mm(h))") }
            let mid = wall.midpoint
            root.addChildNode(label(text, at: Vec3(mid.x, mid.y, wall.height + 0.15),
                                    color: isSelected ? selectedColor : dimColor, fontSize: 12))
        }

        // When a room is selected, also show door and window sizes
        guard let roomId = roomFilter else { return }
        for o in plan.openings {
            guard let wall = plan.wall(o.wallId), wall.roomIds.contains(roomId) else { continue }
            let p = wall.start + wall.direction * o.centerOffset - wall.outward * 0.15
            let z = o.sillHeight + o.height / 2
            let text: String
            switch o.kind {
            case .door, .opening: text = "\(L10n.title(o)) \(Fmt.mm(o.width))×\(Fmt.mm(o.height))"
            case .window: text = String(localized: "\(L10n.title(o)) \(Fmt.mm(o.width))×\(Fmt.mm(o.height)) sill \(Fmt.mm(o.sillHeight))")
            }
            root.addChildNode(label(text, at: Vec3(p.x, p.y, z), color: o.kind == .door ? .systemGreen : .systemBlue, fontSize: 10))
        }
    }

    // MARK: - Annotations

    private static func addAnnotations(_ root: SCNNode, plan: FloorPlanData) {
        for ann in plan.annotations {
            switch ann.kind {
            case .note:
                let pin = SCNNode(geometry: SCNSphere(radius: 0.07))
                pin.geometry?.firstMaterial = flatMaterial(.systemBlue)
                pin.position = ann.position.scn
                pin.name = "ann:\(ann.id)"
                root.addChildNode(pin)
                let icon = ann.photos.isEmpty ? "" : " 📷"
                root.addChildNode(label("\(ann.number)\(icon)", at: ann.position + Vec3(0, 0, 0.16), color: .systemBlue, fontSize: 11))

            case .measurement:
                guard let end = ann.endPosition else { continue }
                let a = ann.position.simd, b = end.simd
                let len = simd_distance(a, b)
                guard len > 0.001 else { continue }
                let cyl = SCNNode(geometry: SCNCylinder(radius: 0.01, height: CGFloat(len)))
                cyl.geometry?.firstMaterial = flatMaterial(measureColor)
                cyl.simdPosition = (a + b) / 2
                cyl.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(b - a))
                cyl.name = "ann:\(ann.id)"
                root.addChildNode(cyl)
                for p in [a, b] {
                    let dot = SCNNode(geometry: SCNSphere(radius: 0.03))
                    dot.geometry?.firstMaterial = flatMaterial(measureColor)
                    dot.simdPosition = p
                    dot.name = "ann:\(ann.id)"
                    root.addChildNode(dot)
                }
                let mid = (ann.position + end) * 0.5
                root.addChildNode(label(String(localized: "↔ \(Fmt.mm(ann.distance ?? Double(len)))"), at: mid + Vec3(0, 0, 0.1),
                                        color: measureColor, fontSize: 11))
            }
        }
    }

    // MARK: - Site photos: camera position + direction

    private static func addSitePhotos(_ root: SCNNode, plan: FloorPlanData, roomFilter: String?) {
        let color = UIColor.systemPurple
        for photo in plan.sitePhotos where roomFilter == nil || photo.roomId == roomFilter {
            let cam = SCNNode(geometry: SCNSphere(radius: 0.05))
            cam.geometry?.firstMaterial = flatMaterial(color)
            cam.position = photo.cameraPosition.scn
            cam.name = "photo:\(photo.id)"
            root.addChildNode(cam)

            // Direction: a short stick from the camera position toward where it was pointing
            let len: Float = 0.35
            let dir = simd_normalize(photo.cameraDirection.simd)
            let stick = SCNNode(geometry: SCNCylinder(radius: 0.012, height: CGFloat(len)))
            stick.geometry?.firstMaterial = flatMaterial(color.withAlphaComponent(0.8))
            stick.simdPosition = photo.cameraPosition.simd + dir * (len / 2)
            stick.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: dir)
            stick.name = "photo:\(photo.id)"
            root.addChildNode(stick)
        }
    }

    // MARK: - Node helpers

    static func boxNode(_ box: WhiteboxBox, material: SCNMaterial) -> SCNNode {
        let geo = SCNBox(width: CGFloat(box.size.x), height: CGFloat(box.size.y), length: CGFloat(box.size.z), chamferRadius: 0)
        geo.materials = [material]
        let node = SCNNode(geometry: geo)
        node.position = box.center.scn
        node.eulerAngles = SCNVector3(0, 0, Float(box.yaw))
        return node
    }

    private static func slabNode(_ slab: WhiteboxSlab, material: SCNMaterial, depth: CGFloat) -> SCNNode {
        let path = UIBezierPath()
        for (i, p) in slab.polygon.enumerated() {
            let pt = CGPoint(x: p.x, y: p.y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.close()
        path.flatness = 0.01
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        let offset = slab.z == 0 ? -Float(depth) / 2 : Float(depth) / 2
        node.position = SCNVector3(0, 0, Float(slab.z) + offset)
        return node
    }

    /// Text label that always faces the camera and always renders on top
    static func label(_ text: String, at p: Vec3, color: UIColor, fontSize: CGFloat) -> SCNNode {
        // UIKit shapes Arabic and mixed-direction strings before they are placed in 3D.
        // Keep the original geometry-based labels for all other strings.
        if text.range(of: #"\p{Arabic}"#, options: .regularExpression) != nil {
            let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.baseWritingDirection = .natural
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            let size = (text as NSString).size(withAttributes: attrs)
            let bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 8, height: ceil(size.height) + 6)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
                UIColor.systemBackground.withAlphaComponent(0.85).setFill()
                UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 4).fill()
                (text as NSString).draw(in: bounds.insetBy(dx: 4, dy: 3), withAttributes: attrs)
            }
            let plane = SCNPlane(width: bounds.width, height: bounds.height)
            let material = flatMaterial(.white)
            material.diffuse.contents = image
            material.readsFromDepthBuffer = false
            material.writesToDepthBuffer = false
            plane.materials = [material]
            let node = SCNNode(geometry: plane)
            node.scale = SCNVector3(0.01 * labelScale, 0.01 * labelScale, 0.01 * labelScale)
            node.renderingOrder = 101
            node.categoryBitMask = labelCategory
            let holder = SCNNode()
            holder.position = p.scn
            holder.constraints = [SCNBillboardConstraint()]
            holder.categoryBitMask = labelCategory
            holder.addChildNode(node)
            return holder
        }
        let geo = SCNText(string: text, extrusionDepth: 0)
        geo.font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        geo.flatness = 0.2
        let textMat = flatMaterial(color)
        textMat.readsFromDepthBuffer = false
        geo.materials = [textMat]

        let textNode = SCNNode(geometry: geo)
        let (lo, hi) = textNode.boundingBox
        let cx = (lo.x + hi.x) / 2, cy = (lo.y + hi.y) / 2
        textNode.pivot = SCNMatrix4MakeTranslation(cx, cy, 0)
        textNode.scale = SCNVector3(0.01 * labelScale, 0.01 * labelScale, 0.01 * labelScale)
        textNode.renderingOrder = 101
        textNode.categoryBitMask = labelCategory

        let plate = SCNPlane(width: CGFloat(hi.x - lo.x) + 6, height: CGFloat(hi.y - lo.y) + 4)
        plate.cornerRadius = plate.height / 4
        let plateMat = flatMaterial(UIColor.systemBackground.withAlphaComponent(0.85))
        plateMat.readsFromDepthBuffer = false
        plate.materials = [plateMat]
        let plateNode = SCNNode(geometry: plate)
        plateNode.position = SCNVector3(cx, cy, -0.1)
        plateNode.renderingOrder = 100
        plateNode.categoryBitMask = labelCategory
        textNode.addChildNode(plateNode)

        let holder = SCNNode()
        holder.position = p.scn
        holder.constraints = [SCNBillboardConstraint()]
        holder.categoryBitMask = labelCategory
        holder.addChildNode(textNode)
        return holder
    }

    static func material(_ color: UIColor, transparency: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .lambert
        m.transparency = transparency
        m.isDoubleSided = true
        return m
    }

    private static func flatMaterial(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .constant
        m.isDoubleSided = true
        return m
    }
}

private extension UIColor {
    func blended(over base: UIColor) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 * a1 + r2 * (1 - a1), green: g1 * a1 + g2 * (1 - a1), blue: b1 * a1 + b2 * (1 - a1), alpha: 1)
    }
}
