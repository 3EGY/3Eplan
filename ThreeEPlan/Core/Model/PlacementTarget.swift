import Foundation

/// Where the camera records elements: anywhere, one room, or one wall of a room. A wall is the most precise: taps
/// count only on it, even through a doorway, and elements go into the chosen room (on a wall two rooms share too).
struct PlacementTarget: Equatable, Codable {
    var roomId: String?
    var wallId: String?

    static let anywhere = PlacementTarget()

    var isAnywhere: Bool { roomId == nil && wallId == nil }

    /// A tap on this wall counts
    func accepts(wall: FloorPlanData.Wall) -> Bool {
        if let wallId { return wall.id == wallId }
        if let roomId { return wall.roomIds.contains(roomId) }
        return true
    }

    /// A floor or ceiling tap at this point counts (inside the room, or a hair outside its outline)
    func accepts(point p: Vec2, plan: FloorPlanData) -> Bool {
        guard let room = room(in: plan) else { return true }
        return Geo.pointInPolygon(p, room.floorPolygon) || Geo.distanceToEdges(p, polygon: room.floorPolygon) < 0.05
    }

    /// The room elements are recorded in: the chosen room, else the chosen wall's first room
    func room(in plan: FloorPlanData) -> FloorPlanData.Room? {
        if let roomId, let r = plan.room(roomId) { return r }
        if let wallId, let w = plan.wall(wallId), let first = w.roomIds.first { return plan.room(first) }
        return nil
    }

    /// The room for an element recorded on `wall` (or on the floor or ceiling when nil)
    func roomId(for wall: FloorPlanData.Wall?, plan: FloorPlanData) -> String? {
        guard let room = room(in: plan) else { return nil }
        if let wall, !wall.roomIds.contains(room.id) { return nil }
        return room.id
    }

    /// The target after tapping a wall on the plan: that wall, keeping the chosen room when the wall belongs to it
    func picking(wall: FloorPlanData.Wall) -> PlacementTarget {
        let keep: Bool = roomId.map { wall.roomIds.contains($0) } ?? false
        return PlacementTarget(roomId: keep ? roomId : wall.roomIds.first, wallId: wall.id)
    }

    /// The target after tapping the floor on the plan: the room there (anywhere when outside every room)
    static func picking(point p: Vec2, plan: FloorPlanData) -> PlacementTarget {
        PlacementTarget(roomId: plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.id, wallId: nil)
    }

    /// The walls of the chosen room, in plan order
    func walls(in plan: FloorPlanData) -> [FloorPlanData.Wall] {
        guard let room = room(in: plan) else { return [] }
        return plan.walls.filter { $0.roomIds.contains(room.id) }
    }

    func title(in plan: FloorPlanData) -> String {
        let room: String? = room(in: plan)?.name
        if let room, let wallId { return tr("\(room) · wall \(wallId)", "\(room) · الحائط \(wallId)") }
        if let room { return room }
        if let wallId { return tr("Wall \(wallId)", "الحائط \(wallId)") }
        return tr("Whole project", "كل المشروع")
    }
}
