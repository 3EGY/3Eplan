import Foundation

// Pure geometry in metres. No view coordinates or UIKit dependencies.
enum ElectricalGeometry {
    static func grid(_ p: Vec2, step: Double) -> Vec2 {
        guard step.isFinite, step > 0 else { return p }
        return Vec2((p.x / step).rounded() * step, (p.y / step).rounded() * step)
    }

    static func project(_ p: Vec2, onto wall: FloorPlanData.Wall, step: Double = 0) -> Vec2 {
        let length = (wall.end - wall.start).length
        var distance = (p - wall.start).dot(wall.direction)
        if step > 0, step.isFinite { distance = (distance / step).rounded() * step }
        return wall.start + wall.direction * min(max(distance, 0), length)
    }

    static func nearestWall(_ p: Vec2, in walls: [FloorPlanData.Wall], tolerance: Double) -> FloorPlanData.Wall? {
        walls.filter { ($0.end - $0.start).length > 0.001 }
            .map { ($0, (project(p, onto: $0) - p).length) }
            .filter { $0.1 <= tolerance }
            .min { $0.1 < $1.1 }?.0
    }

    static func clamp(_ p: Vec2, bounds: (min: Vec2, max: Vec2)) -> Vec2 {
        Vec2(min(max(p.x, bounds.min.x), bounds.max.x), min(max(p.y, bounds.min.y), bounds.max.y))
    }

    // Orthogonal to the plan axes, not necessarily to a rotated wall.
    // Choose the first leg along the greater displacement; ties prefer X.
    static func path(_ vertices: [Vec2], orthogonal: Bool) -> [Vec2] {
        guard let first = vertices.first else { return [] }
        var result = [first]
        for target in vertices.dropFirst() {
            let a = result[result.count - 1]
            let dx = target.x - a.x, dy = target.y - a.y
            if orthogonal && abs(dx) > 1e-8 && abs(dy) > 1e-8 {
                result.append(abs(dx) >= abs(dy) ? Vec2(target.x, a.y) : Vec2(a.x, target.y))
            }
            if (target - result[result.count - 1]).length > 1e-8 { result.append(target) }
        }
        return result
    }

    static func waypoints(start: Vec2, vertices: [Vec2], end: Vec2, orthogonal: Bool) -> [Vec2] {
        let full = path([start] + vertices + [end], orthogonal: orthogonal)
        guard full.count > 2 else { return [] }
        return Array(full.dropFirst().dropLast())
    }
}
