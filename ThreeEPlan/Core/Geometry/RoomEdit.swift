import Foundation

/// Changing a room as a whole
enum RoomEdit {
    /// Sets the room's height and that of its walls; a wall shared with a higher room keeps that room's height
    static func setHeight(_ id: String, _ height: Double, plan: inout FloorPlanData, design: inout TradeDesign) {
        guard let r = plan.rooms.firstIndex(where: { $0.id == id }) else { return }
        let h = WallEdit.clampHeight(height)
        plan.rooms[r].height = h
        for i in plan.walls.indices where plan.walls[i].roomIds.contains(id) {
            var top = h
            for other in plan.walls[i].roomIds where other != id {
                if let room = plan.room(other) { top = max(top, room.height) }
            }
            WallEdit.setHeight(top, wall: i, in: &plan)
            plan.walls[i].heightLinked = false
        }
        PlacementEngine.reattach(&design, plan: plan)
    }

    /// Removes a room with its own walls and everything in it. Walls shared with another room stay.
    static func delete(_ id: String, plan: inout FloorPlanData, design: inout TradeDesign) {
        guard let room = plan.room(id) else { return }
        func inside(_ p: Vec2) -> Bool { Geo.pointInPolygon(p, room.floorPolygon) }
        let gone = Set(plan.walls.filter { $0.roomIds == [id] }.map(\.id))

        for item in design.items {
            let onWall: Bool = item.wallId.map { gone.contains($0) } ?? false
            if onWall || item.roomId == id { design.removeItem(item.id) }
        }
        design.finishes.removeAll { $0.roomId == id }

        plan.walls.removeAll { gone.contains($0.id) }
        for i in plan.walls.indices { plan.walls[i].roomIds.removeAll { $0 == id } }
        plan.openings.removeAll { gone.contains($0.wallId) }
        plan.columns.removeAll { c in
            let onlyItsWalls = !c.wallIds.isEmpty && c.wallIds.allSatisfy { gone.contains($0) }
            return onlyItsWalls || (c.wallIds.isEmpty && inside(c.center))
        }
        plan.stairs.removeAll { inside($0.center) }
        plan.fixtures.removeAll { $0.roomId == id || inside($0.center.xy) }
        for i in plan.sitePhotos.indices {
            if plan.sitePhotos[i].roomId == id { plan.sitePhotos[i].roomId = nil }
            if let w = plan.sitePhotos[i].wallId, gone.contains(w) { plan.sitePhotos[i].wallId = nil }
        }
        plan.rooms.removeAll { $0.id == id }
        plan.recomputeDerived()
        PlacementEngine.reattach(&design, plan: plan)
    }
}
