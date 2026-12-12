import Foundation

/// The solid parts of a place, asked one thing: is something in the way between two points? Triangles in a tree of
/// boxes, kept in plain memory for speed. Used by one task at a time.
final class RayScene {
    /// Six numbers for each box: its lowest and highest corner
    private let bounds: UnsafeMutablePointer<Float>
    /// Two for each: a leaf's first triangle and how many; else its second child and 0 (the first one follows it)
    private let link: UnsafeMutablePointer<Int32>
    /// Nine for each triangle: a corner and the two sides from it
    private let sides: UnsafeMutablePointer<Float>
    private let stack: UnsafeMutablePointer<Int32>
    let triangleCount: Int
    private let nodeCount: Int

    /// Nine numbers for each triangle: its corners
    init(triangles: [Float]) {
        var tree = Tree(triangles)
        let n = tree.count
        if n > 0 { tree.grow(0, n) }

        triangleCount = n
        nodeCount = tree.links.count / 2
        bounds = .allocate(capacity: max(1, tree.boxes.count))
        link = .allocate(capacity: max(1, tree.links.count))
        sides = .allocate(capacity: max(1, n * 9))
        stack = .allocate(capacity: 128)
        for (i, v) in tree.boxes.enumerated() { bounds[i] = v }
        for (i, v) in tree.links.enumerated() { link[i] = v }
        for (i, t) in tree.order.enumerated() {
            for k in 0..<3 {
                let a = triangles[t * 9 + k]
                sides[i * 9 + k] = a
                sides[i * 9 + 3 + k] = triangles[t * 9 + 3 + k] - a
                sides[i * 9 + 6 + k] = triangles[t * 9 + 6 + k] - a
            }
        }
    }

    deinit {
        bounds.deallocate()
        link.deallocate()
        sides.deallocate()
        stack.deallocate()
    }

    private struct Tree {
        let triangles: [Float]
        let count: Int
        var middle: [Float] = []
        var order: [Int]
        var boxes: [Float] = []
        var links: [Int32] = []

        init(_ triangles: [Float]) {
            self.triangles = triangles
            count = triangles.count / 9
            order = Array(0..<count)
            middle.reserveCapacity(count * 3)
            for t in 0..<count {
                for k in 0..<3 {
                    let a = triangles[t * 9 + k], b = triangles[t * 9 + 3 + k], c = triangles[t * 9 + 6 + k]
                    let low = min(a, min(b, c)), high = max(a, max(b, c))
                    middle.append((low + high) / 2)
                }
            }
        }

        mutating func grow(_ lo: Int, _ hi: Int) {
            let node = links.count / 2
            let huge = Float.greatestFiniteMagnitude
            var low: [Float] = [huge, huge, huge]
            var high: [Float] = [-huge, -huge, -huge]
            var first = low, last = high
            for i in lo..<hi {
                let t = order[i]
                for corner in 0..<3 {
                    for k in 0..<3 {
                        let v = triangles[t * 9 + corner * 3 + k]
                        if v < low[k] { low[k] = v }
                        if v > high[k] { high[k] = v }
                    }
                }
                for k in 0..<3 {
                    let v = middle[t * 3 + k]
                    if v < first[k] { first[k] = v }
                    if v > last[k] { last[k] = v }
                }
            }
            for k in 0..<3 { boxes.append(low[k] - 0.0005) }
            for k in 0..<3 { boxes.append(high[k] + 0.0005) }
            links.append(Int32(lo))
            links.append(Int32(hi - lo))
            guard hi - lo > 4 else { return }
            var axis = 0
            for k in 1..<3 where last[k] - first[k] > last[axis] - first[axis] { axis = k }
            guard last[axis] - first[axis] > 1e-6 else { return }
            let part = order[lo..<hi].sorted { middle[$0 * 3 + axis] < middle[$1 * 3 + axis] }
            order.replaceSubrange(lo..<hi, with: part)
            let mid = (lo + hi) / 2
            grow(lo, mid)
            links[node * 2] = Int32(links.count / 2)
            links[node * 2 + 1] = 0
            grow(mid, hi)
        }
    }

    /// Whether anything stands in the way from a point, along a unit vector, closer than `far`
    func blocked(_ ox: Float, _ oy: Float, _ oz: Float, _ dx: Float, _ dy: Float, _ dz: Float, _ far: Float) -> Bool {
        guard nodeCount > 0 else { return false }
        let ix: Float = 1 / (abs(dx) < 1e-7 ? 1e-7 : dx)
        let iy: Float = 1 / (abs(dy) < 1e-7 ? 1e-7 : dy)
        let iz: Float = 1 / (abs(dz) < 1e-7 ? 1e-7 : dz)
        var top = 1
        stack[0] = 0
        while top > 0 {
            top -= 1
            let node = Int(stack[top])
            let b = bounds + node * 6
            let x0 = (b[0] - ox) * ix, x1 = (b[3] - ox) * ix
            let y0 = (b[1] - oy) * iy, y1 = (b[4] - oy) * iy
            let z0 = (b[2] - oz) * iz, z1 = (b[5] - oz) * iz
            var enter = x0 < x1 ? x0 : x1
            var leave = x0 < x1 ? x1 : x0
            let yIn = y0 < y1 ? y0 : y1, yOut = y0 < y1 ? y1 : y0
            if yIn > enter { enter = yIn }
            if yOut < leave { leave = yOut }
            let zIn = z0 < z1 ? z0 : z1, zOut = z0 < z1 ? z1 : z0
            if zIn > enter { enter = zIn }
            if zOut < leave { leave = zOut }
            if enter > leave || leave < 0 || enter > far { continue }
            let count = Int(link[node * 2 + 1])
            if count == 0 {
                if top < 126 {
                    stack[top] = link[node * 2]
                    stack[top + 1] = Int32(node + 1)
                    top += 2
                }
                continue
            }
            var s = sides + Int(link[node * 2]) * 9
            for _ in 0..<count {
                if Self.hit(s, ox, oy, oz, dx, dy, dz, far) { return true }
                s += 9
            }
        }
        return false
    }

    @inline(__always)
    private static func hit(_ s: UnsafeMutablePointer<Float>, _ ox: Float, _ oy: Float, _ oz: Float,
                            _ dx: Float, _ dy: Float, _ dz: Float, _ far: Float) -> Bool {
        let e1x = s[3], e1y = s[4], e1z = s[5], e2x = s[6], e2y = s[7], e2z = s[8]
        let px: Float = dy * e2z - dz * e2y
        let py: Float = dz * e2x - dx * e2z
        let pz: Float = dx * e2y - dy * e2x
        let det: Float = e1x * px + e1y * py + e1z * pz
        if det < 1e-9 && det > -1e-9 { return false }
        let inv: Float = 1 / det
        let tx = ox - s[0], ty = oy - s[1], tz = oz - s[2]
        let u: Float = (tx * px + ty * py + tz * pz) * inv
        if u < 0 || u > 1 { return false }
        let qx: Float = ty * e1z - tz * e1y
        let qy: Float = tz * e1x - tx * e1z
        let qz: Float = tx * e1y - ty * e1x
        let v: Float = (dx * qx + dy * qy + dz * qz) * inv
        if v < 0 || u + v > 1 { return false }
        let t: Float = (e2x * qx + e2y * qy + e2z * qz) * inv
        return t > 0.0005 && t < far
    }
}
