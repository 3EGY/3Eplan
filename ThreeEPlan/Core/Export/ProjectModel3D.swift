import Foundation

/// The project as a full 3D model: walls with their real openings, floors, see-through ceilings, doors and windows,
/// scanned fixtures, and every trade element and route (electrical, plumbing, carpentry, furnishing) with all its
/// details: code, type, system, status, room, wall, height, size, route lengths and notes.
extension Model3D {
    static func project(_ plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp? = nil) -> Model3D {
        var model = Model3D(name: plan.meta.projectName)
        let wb = WhiteboxBuilder.build(plan)
        addStructure(&model, plan: plan, design: design, whitebox: wb)
        addOpenings(&model, plan: plan)
        addStairs(&model, plan: plan)
        addFixtures(&model, plan: plan)
        addItems(&model, plan: plan, design: design)
        addRoutes(&model, plan: plan, design: design)
        model.info = [
            ("project", plan.meta.projectName),
            ("units", "metres"),
            ("rooms", "\(plan.rooms.count)"),
            ("walls", "\(plan.walls.count)"),
            ("elements", "\(design.items.count)"),
            ("routes", "\(design.routes.count)"),
        ]
        if let stamp { model.info.append(("exported", stamp.info["exportedAtLocal"] ?? "")) }
        return model
    }

    static func mm(_ metres: Double) -> String { String(Int((metres * 1000).rounded())) }

    private static func finishName(_ id: String?) -> String? {
        guard let id, let f = Catalog.finish(id) else { return nil }
        return f.en + " / " + f.ar
    }

    private static func roomName(_ id: String?, in plan: FloorPlanData) -> String? {
        guard let id else { return nil }
        return plan.room(id)?.name
    }

    // MARK: Structure

    private static func addStructure(_ model: inout Model3D, plan: FloorPlanData, design: TradeDesign, whitebox wb: Whitebox) {
        let wallMat = model.material("Wall", DrawingColor(0.93, 0.93, 0.91))
        var walls: [Part] = []
        var index: [String: Int] = [:]
        for box in wb.walls {
            if index[box.ownerId] == nil {
                var info: [(String, String)] = [("type", "wall"), ("id", box.ownerId), ("layer", PlanLayers.wall)]
                if let w = plan.wall(box.ownerId) {
                    info += [("length_mm", mm(w.length)), ("height_mm", mm(w.height)), ("thickness_mm", mm(w.thickness))]
                    let rooms = w.roomIds.compactMap { roomName($0, in: plan) }
                    if !rooms.isEmpty { info.append(("rooms", rooms.joined(separator: ", "))) }
                    let finishes = w.roomIds.compactMap { finishName(design.finish(for: $0)?.walls) }
                    if !finishes.isEmpty { info.append(("wall_finish", finishes.joined(separator: ", "))) }
                }
                walls.append(Part(name: "Wall \(box.ownerId)", group: "Walls", material: wallMat, info: info))
                index[box.ownerId] = walls.count - 1
            }
            if let i = index[box.ownerId] { walls[i].addBox(corners: box.corners()) }
        }
        walls.forEach { model.add($0) }

        let columnMat = model.material("Column", DrawingColor(0.82, 0.82, 0.84))
        for c in wb.columns {
            var part = Part(name: "Column \(c.ownerId)", group: "Columns", material: columnMat,
                            info: [("type", "column"), ("id", c.ownerId), ("layer", PlanLayers.column), ("width_mm", mm(c.size.x)), ("depth_mm", mm(c.size.y)),
                                   ("height_mm", mm(c.size.z))])
            part.addBox(corners: c.corners())
            model.add(part)
        }

        let floorMat = model.material("Floor", DrawingColor(0.80, 0.78, 0.74))
        let ceilingMat = model.material("Ceiling", DrawingColor(0.97, 0.97, 0.97), opacity: 0.25)
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            let finish = design.finish(for: room.id)
            var floorInfo: [(String, String)] = [("type", "floor"), ("id", room.id), ("layer", PlanLayers.floor), ("room", room.name), ("area_m2", String(format: "%.2f", room.area)),
                                                 ("height_mm", mm(room.height))]
            if let f = finishName(finish?.floor) { floorInfo.append(("floor_finish", f)) }
            var floor = Part(name: "Floor \(room.name)", group: "Floors", material: floorMat, info: floorInfo)
            floor.addPrism(room.floorPolygon, z0: -0.05, z1: 0)
            model.add(floor)

            var ceilingInfo: [(String, String)] = [("type", "ceiling"), ("id", room.id), ("layer", PlanLayers.ceiling), ("room", room.name), ("height_mm", mm(room.height))]
            if let f = finishName(finish?.ceiling) { ceilingInfo.append(("ceiling_finish", f)) }
            var ceiling = Part(name: "Ceiling \(room.name)", group: "Ceilings", material: ceilingMat, info: ceilingInfo)
            ceiling.addPrism(room.floorPolygon, z0: room.height, z1: room.height + 0.03)
            model.add(ceiling)
        }
    }

    // MARK: Doors and windows

    private static func addOpenings(_ model: inout Model3D, plan: FloorPlanData) {
        let doorMat = model.material("Door", DrawingColor(0.62, 0.43, 0.26))
        let frameMat = model.material("Window frame", DrawingColor(0.36, 0.39, 0.43))
        for o in plan.openings {
            guard let w = plan.wall(o.wallId) else { continue }
            let glassMat = model.material(o.opacity == nil ? "Glass" : "Glass \(Int((o.glassOpacity * 100).rounded()))",
                                          DrawingColor(0.55, 0.75, 0.92), opacity: o.glassOpacity)
            let dir = w.direction
            let shift = w.outward * (w.thickness / 2)
            let a = w.start + dir * (o.centerOffset - o.width / 2) + shift
            let b = w.start + dir * (o.centerOffset + o.width / 2) + shift
            let isDoor = o.kind == .door
            let layer = isDoor ? PlanLayers.door : o.kind == .window ? PlanLayers.window : PlanLayers.opening
            var info: [(String, String)] = [("type", o.kind.rawValue), ("id", o.id), ("layer", layer), ("wall", o.wallId),
                                            ("width_mm", mm(o.width)), ("height_mm", mm(o.height)), ("sill_mm", mm(o.sillHeight))]
            if let style = o.style { info.append(("style", style.rawValue)) }
            if let hinge = o.hinge { info.append(("hinge", hinge.rawValue)) }
            if isDoor { info.append(("opens", (o.opensOutward ?? false) ? "outward" : "inward")) }
            let rooms = w.roomIds.compactMap { roomName($0, in: plan) }
            if !rooms.isEmpty { info.append(("rooms", rooms.joined(separator: ", "))) }
            if o.fillAbove != .wall { info.append(("above", o.fillAbove.rawValue)) }
            if o.fillBelow != .wall { info.append(("below", o.fillBelow.rawValue)) }
            let sill = o.sillHeight, head = min(o.sillHeight + o.height, w.height)
            if o.kind != .opening {
                var part = Part(name: (isDoor ? "Door " : "Window ") + o.id, group: isDoor ? "Doors" : "Windows",
                                material: isDoor ? doorMat : glassMat, info: info)
                part.addBeam(a, b, thickness: isDoor ? 0.04 : 0.02, z0: sill, z1: head)
                model.add(part)
            }
            // Glass in place of the masonry above or below
            var fixed = Part(name: "Glass " + o.id, group: "Windows", material: glassMat, info: info)
            if o.fillAbove == .glass, w.height - head > 0.02 { fixed.addBeam(a, b, thickness: 0.02, z0: head, z1: w.height) }
            if o.fillBelow == .glass, sill > 0.02 { fixed.addBeam(a, b, thickness: 0.02, z0: 0, z1: sill) }
            model.add(fixed)
            guard o.kind == .window else { continue }
            // A frame around the glass, so a see-through window still reads as one
            var frame = Part(name: "Window frame " + o.id, group: "Windows", material: frameMat, info: info)
            let bar = min(0.05, o.width / 6, o.height / 6)
            let inset = dir * bar
            frame.addBeam(a, b, thickness: 0.06, z0: sill, z1: sill + bar)
            frame.addBeam(a, b, thickness: 0.06, z0: head - bar, z1: head)
            frame.addBeam(a, a + inset, thickness: 0.06, z0: sill + bar, z1: head - bar)
            frame.addBeam(b - inset, b, thickness: 0.06, z0: sill + bar, z1: head - bar)
            model.add(frame)
        }
    }

    // MARK: Stairs

    private static func addStairs(_ model: inout Model3D, plan: FloorPlanData) {
        guard !plan.stairs.isEmpty else { return }
        let mat = model.material("Stairs", Layer3D.Role.stairs.color)
        let arrow = model.material("Stairs arrow", DrawingColor(0.85, 0.30, 0.10))
        for s in plan.stairs { model.addStair(s, material: mat, arrow: arrow, info: [("layer", PlanLayers.stair)]) }
    }

    // MARK: Scanned fixtures

    private static func addFixtures(_ model: inout Model3D, plan: FloorPlanData) {
        let mat = model.material("Fixture", DrawingColor(0.86, 0.85, 0.80))
        for f in plan.fixtures {
            var info: [(String, String)] = [("type", "scanned object"), ("id", f.id), ("layer", PlanLayers.object), ("category", f.category), ("name", f.name),
                                            ("size_mm", "\(mm(f.size.x)) x \(mm(f.size.y)) x \(mm(f.size.z))")]
            if let r = roomName(f.roomId, in: plan) { info.append(("room", r)) }
            var part = Part(name: "\(f.name) \(f.id)", group: "Scanned objects", material: mat, info: info)
            part.addBox(center: f.center, size: f.size, yaw: f.yaw)
            model.add(part)
        }
    }

    // MARK: Trade elements

    /// A network's colour: the one set in Settings, else the standard one
    static func color(_ layer: SystemLayer) -> DrawingColor? {
        if layer != .none, let custom = TradeLook.current.color(layer.rawValue) { return custom }
        switch layer {
        case .power: return DrawingColor(0.78, 0.15, 0.14)
        case .lighting: return DrawingColor(0.80, 0.50, 0.02)
        case .data: return DrawingColor(0.10, 0.32, 0.78)
        case .fire: return DrawingColor(0.76, 0.28, 0.04)
        case .camera: return DrawingColor(0.49, 0.22, 0.70)
        case .coldWater: return DrawingColor(0.05, 0.55, 0.85)
        case .hotWater: return DrawingColor(0.85, 0.25, 0.25)
        case .drain: return DrawingColor(0.40, 0.40, 0.40)
        case .none: return nil
        }
    }

    static func color(_ trade: Trade) -> DrawingColor {
        if let custom = TradeLook.current.color(trade.rawValue) { return custom }
        switch trade {
        case .electrical: return DrawingColor(0.85, 0.45, 0.05)
        case .plumbing: return DrawingColor(0.10, 0.45, 0.85)
        case .finishes: return DrawingColor(0.55, 0.30, 0.75)
        case .carpentry: return DrawingColor(0.55, 0.36, 0.20)
        case .furniture: return DrawingColor(0.15, 0.55, 0.45)
        }
    }

    /// Collection of an element or route: "Electrical/Power", "Plumbing/Cold water", "Furnishing"…
    static func group(trade: Trade, layer: SystemLayer) -> String {
        let tradeName: String
        switch trade {
        case .electrical: tradeName = "Electrical"
        case .plumbing: tradeName = "Plumbing"
        case .finishes: tradeName = "Finishes"
        case .carpentry: tradeName = "Carpentry"
        case .furniture: tradeName = "Furnishing"
        }
        guard layer != .none else { return tradeName }
        let layerName: String
        switch layer {
        case .power: layerName = "Power"
        case .lighting: layerName = "Lighting"
        case .data: layerName = "Data"
        case .fire: layerName = "Fire alarm"
        case .camera: layerName = "CCTV"
        case .coldWater: layerName = "Cold water"
        case .hotWater: layerName = "Hot water"
        case .drain: layerName = "Drainage"
        case .none: layerName = ""
        }
        return tradeName + "/" + layerName
    }

    private static func addItems(_ model: inout Model3D, plan: FloorPlanData, design: TradeDesign) {
        for item in design.items {
            let cat = item.catalog
            let group = Self.group(trade: item.trade, layer: item.layer)
            let colour: DrawingColor = item.status == .existing ? DrawingColor(0.20, 0.55, 0.30) : (color(item.layer) ?? color(item.trade))
            let matName = item.status == .existing ? "Existing" : group.replacingOccurrences(of: "/", with: "_")
            let mat = model.material(matName, colour)
            let s = item.resolvedSize
            var info: [(String, String)] = [
                ("type", "trade element"), ("id", item.id.uuidString), ("layer", PlanLayers.itemLayerId(item)), ("code", item.code), ("element", cat.en), ("element_ar", cat.ar), ("catalog_id", item.typeId),
                ("trade", item.trade.rawValue), ("system", item.layer.rawValue), ("status", item.status.rawValue),
                ("mount", cat.mount.rawValue), ("centre_height_mm", mm(item.position.z)),
                ("size_mm", "\(mm(s.x)) x \(mm(s.y)) x \(mm(s.z))"),
                ("position_m", String(format: "%.3f, %.3f, %.3f", item.position.x, item.position.y, item.position.z)),
            ]
            if let r = roomName(item.roomId, in: plan) { info.append(("room", r)) }
            if let w = item.wallId { info.append(("wall", w)) }
            if abs(item.rotation) > 0.01 { info.append(("rotation_deg", String(format: "%.1f", item.rotation))) }
            if !item.notes.isEmpty { info.append(("notes", item.notes)) }
            info.append(("source", item.source))

            // Close to the real thing: one part per surface (plate, rockers, glass, light …), all with the element's details
            let accent = item.status == .existing ? colour : (color(item.layer) ?? color(item.trade))
            for (tone, mesh) in ItemShapes.meshes(for: item, in: plan) {
                let c = ItemShapes.color(tone, typeId: item.typeId, accent: accent)
                let toneMat = tone == .accent ? mat : model.material("\(tone.rawValue)_\(c.hex.dropFirst())", c, opacity: tone.opacity)
                var part = Part(name: "\(item.code) \(cat.en)", group: group, material: toneMat, info: info)
                part.positions = mesh.positions
                part.indices = mesh.indices
                model.add(part)
            }
        }
    }

    /// Cable and pipe routes: up or down from each end to the route's level, along its path, as tubes of its diameter
    private static func addRoutes(_ model: inout Model3D, plan: FloorPlanData, design: TradeDesign) {
        // Tubes sharing a stretch lie side by side
        let lanes = RouteDrawing.lanes(design.routes, in: design, gap: RouteDrawing.tubeGap)
        for route in design.routes {
            guard let a = design.item(route.startId), let b = design.item(route.endId), let lane = lanes[route.id] else { continue }
            let trade: Trade = route.layer.trade ?? a.trade
            let group = Self.group(trade: trade, layer: route.layer) + " routes"
            let colour = color(route.layer) ?? color(trade)
            let mat = model.material(group.replacingOccurrences(of: "/", with: "_"), colour)
            let points = RouteDrawing.path3D(route, lane: lane, in: design)
            let width = max(Double(route.diameterMM), 16) / 1000
            var info: [(String, String)] = [
                ("type", "route"), ("id", route.id.uuidString), ("layer", PlanLayers.routeLayerId(route.layer)), ("code", route.code), ("system", route.layer.rawValue), ("from", a.code), ("to", b.code),
                ("elevation_mm", mm(route.elevation)), ("diameter_mm", "\(route.diameterMM)"), ("quantity", "\(route.quantity)"),
                ("length_m", String(format: "%.2f", route.length(in: design))), ("bends", "\(route.bendCount(in: design))"),
            ]
            info.append(("circuit", route.kind.rawValue))
            info.append(("under_floor", route.underFloor ? "yes" : "no"))
            if !route.conductors.isEmpty {
                info.append(("conductors", route.conductors.map(\.title).joined(separator: ", ")))
            }
            if !route.notes.isEmpty { info.append(("notes", route.notes)) }
            var part = Part(name: "\(route.code) \(a.code)-\(b.code)", group: group, material: mat, info: info)
            for (p, q) in zip(points, points.dropFirst()) { part.addTube(p, q, width: width) }
            model.add(part)
        }
    }
}
