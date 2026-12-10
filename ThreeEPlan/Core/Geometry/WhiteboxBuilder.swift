import Foundation

/// An oriented box: x = length along yaw, y = thickness/depth, z = height
struct WhiteboxBox: Equatable {
    var name: String
    var ownerId: String
    var center: Vec3
    var size: Vec3
    var yaw: Double

    /// 8 corners: 0-3 bottom face (counter-clockwise seen from above), 4-7 top face
    func corners() -> [Vec3] {
        let c = cos(yaw), s = sin(yaw)
        var out: [Vec3] = []
        for dz in [-0.5, 0.5] {
            for (dx, dy) in [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)] {
                let lx = dx * size.x, ly = dy * size.y
                out.append(Vec3(center.x + lx * c - ly * s, center.y + lx * s + ly * c, center.z + dz * size.z))
            }
        }
        return out
    }
}

/// Floor / ceiling
struct WhiteboxSlab: Equatable {
    var name: String
    var roomId: String
    var polygon: [Vec2]
    var z: Double
}

struct Whitebox {
    var walls: [WhiteboxBox]
    var floors: [WhiteboxSlab]
    var ceilings: [WhiteboxSlab]
    /// Manually added columns (detected pilasters / freestanding columns are already represented by walls)
    var columns: [WhiteboxBox]
    /// Steps of the staircases
    var stairs: [WhiteboxBox] = []
}

/// FloorPlanData → whitebox geometry with real door and window openings. Shared by the 3D viewer and the OBJ export;
/// wall_pieces in Resources/build_whitebox.py must use the same algorithm.
enum WhiteboxBuilder {
    struct Piece: Equatable {
        var u0: Double, u1: Double, z0: Double, z1: Double
    }

    /// Split a wall into solid blocks around its openings. u = distance along the wall from its start, z = height above the floor.
    static func pieces(length: Double, height: Double, openings: [FloorPlanData.Opening]) -> [Piece] {
        let eps = 0.005
        struct Span { var u0: Double; var u1: Double; var z0: Double; var z1: Double; var below: Bool; var above: Bool }
        var spans: [Span] = []
        for o in openings {
            let a = max(0, o.centerOffset - o.width / 2)
            let b = min(length, o.centerOffset + o.width / 2)
            let z0 = max(0, o.sillHeight)
            let z1 = min(height, o.sillHeight + o.height)
            if b - a > 0.01 && z1 - z0 > 0.01 { 
                spans.append(Span(u0: a, u1: b, z0: z0, z1: z1, below: o.fillBelow == .wall, above: o.fillAbove == .wall))
            }
        }
        spans.sort { $0.u0 < $1.u0 }

        var result: [Piece] = []
        var cursor = 0.0
        for span in spans {
            let a = max(span.u0, cursor)
            if a > cursor + eps { result.append(Piece(u0: cursor, u1: a, z0: 0, z1: height)) }
            if span.u1 > a + eps {
                if span.below && span.z0 > eps { result.append(Piece(u0: a, u1: span.u1, z0: 0, z1: span.z0)) }
                if span.above && span.z1 < height - eps { result.append(Piece(u0: a, u1: span.u1, z0: span.z1, z1: height)) }
            }
            cursor = max(cursor, span.u1)
        }
        if cursor < length - eps { result.append(Piece(u0: cursor, u1: length, z0: 0, z1: height)) }
        return result
    }

    /// Extruding a wall outward by its thickness leaves a missing square at outside corners. If another wall continues from this end toward this wall's room side (an outside corner),
    /// extend this wall at that end by the other wall's thickness to fill the corner. Inside corners are not extended, so walls don't poke into the room.
    static func endExtensions(_ wall: FloorPlanData.Wall, plan: FloorPlanData) -> (start: Double, end: Double) {
        func ext(at p: Vec2) -> Double {
            var best = 0.0
            for other in plan.walls where other.id != wall.id {
                let away: Vec2
                if (other.start - p).length < 0.2 {
                    away = other.direction
                } else if (other.end - p).length < 0.2 {
                    away = other.direction * -1
                } else {
                    continue
                }
                if away.dot(wall.outward) < -0.5 { best = max(best, other.thickness) }
            }
            return best
        }
        return (ext(at: wall.start), ext(at: wall.end))
    }

    static func build(_ plan: FloorPlanData) -> Whitebox {
        var walls: [WhiteboxBox] = []
        for wall in plan.walls {
            let dir = wall.direction
            let yaw = atan2(dir.y, dir.x)
            let shift = wall.outward * (wall.thickness / 2)
            var parts = pieces(length: wall.length, height: wall.height, openings: plan.openings(on: wall.id))
            let (extStart, extEnd) = endExtensions(wall, plan: plan)
            for i in parts.indices {
                if parts[i].u0 <= 0.001 { parts[i].u0 = -extStart }
                if parts[i].u1 >= wall.length - 0.001 { parts[i].u1 = wall.length + extEnd }
            }
            for (i, p) in parts.enumerated() {
                let along = wall.start + dir * ((p.u0 + p.u1) / 2) + shift
                walls.append(WhiteboxBox(
                    name: "Wall_\(wall.id)_\(i + 1)",
                    ownerId: wall.id,
                    center: Vec3(along.x, along.y, (p.z0 + p.z1) / 2),
                    size: Vec3(p.u1 - p.u0, wall.thickness, p.z1 - p.z0),
                    yaw: yaw
                ))
            }
        }

        let floors = plan.rooms.filter { $0.floorPolygon.count >= 3 }.map {
            WhiteboxSlab(name: "Floor_\($0.id)", roomId: $0.id, polygon: $0.floorPolygon, z: 0)
        }
        let ceilings = plan.rooms.filter { $0.floorPolygon.count >= 3 }.map {
            WhiteboxSlab(name: "Ceiling_\($0.id)", roomId: $0.id, polygon: $0.floorPolygon, z: $0.height)
        }
        let columns = plan.columns.filter { $0.wallIds.isEmpty }.map {
            WhiteboxBox(name: "Column_\($0.id)", ownerId: $0.id, center: Vec3($0.center.x, $0.center.y, $0.height / 2),
                        size: Vec3($0.width, $0.depth, $0.height), yaw: $0.yaw)
        }
        var stairs: [WhiteboxBox] = []
        for stair in plan.stairs {
            for (i, block) in stair.blocks.enumerated() where block.polygon.count == 4 && block.z1 > block.z0 {
                let a = block.polygon[0], b = block.polygon[1], d = block.polygon[3]
                let middle: Vec2 = (a + block.polygon[2]) * 0.5
                let along = b - a
                stairs.append(WhiteboxBox(
                    name: "Stair_\(stair.id)_\(i + 1)", ownerId: stair.id,
                    center: Vec3(middle.x, middle.y, (block.z0 + block.z1) / 2),
                    size: Vec3(along.length, (d - a).length, block.z1 - block.z0), yaw: atan2(along.y, along.x)
                ))
            }
        }
        return Whitebox(walls: walls, floors: floors, ceilings: ceilings, columns: columns, stairs: stairs)
    }
}
