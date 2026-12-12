import Foundation

/// A grey picture, one byte per pixel (0 black … 255 white), row by row from the top
struct GrayImage {
    var width: Int
    var height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(width: Int, height: Int, fill: UInt8 = 255) {
        self.init(width: width, height: height, pixels: [UInt8](repeating: fill, count: width * height))
    }

    /// Black square brush of `thickness` pixels along a straight line (for tests and samples)
    mutating func drawLine(_ a: Vec2, _ b: Vec2, thickness: Int = 1, value: UInt8 = 0) {
        let length = (b - a).length
        let steps = max(1, Int(length.rounded(.up)) * 2)
        let half = thickness / 2
        for k in 0...steps {
            let t = Double(k) / Double(steps)
            let x = Int((a.x + (b.x - a.x) * t).rounded())
            let y = Int((a.y + (b.y - a.y) * t).rounded())
            for dy in -half...(thickness - 1 - half) {
                for dx in -half...(thickness - 1 - half) {
                    let px = x + dx
                    let py = y + dy
                    if px >= 0, py >= 0, px < width, py < height { pixels[py * width + px] = value }
                }
            }
        }
    }
}

struct LineExtractionOptions: Equatable {
    /// Pixels darker than this are lines; nil finds it from the picture (Otsu)
    var threshold: Int?
    /// Lines shorter than this many pixels are dropped (text, specks)
    var minLength: Double = 14
    /// Lines within 2° of horizontal or vertical are made exactly horizontal or vertical
    var straighten = true
}

struct LineExtractionResult {
    /// Straight lines in picture pixels (y down)
    var segments: [(Vec2, Vec2)]
    var threshold: Int
    var width: Int
    var height: Int
}

/// Finds the lines of a plan in a picture: dark pixels → one-pixel skeleton → traced paths → straight pieces,
/// joined where they continue each other and extended to meet at corners.
enum LineExtractor {
    typealias Segment = (Vec2, Vec2)

    static func extract(_ image: GrayImage, options: LineExtractionOptions = LineExtractionOptions()) -> LineExtractionResult {
        let threshold = options.threshold ?? otsu(image)
        let (ink, w, h) = inkMask(image, threshold: threshold)
        var mask = ink
        thin(&mask, w, h)
        removeStairs(&mask, w, h)
        let paths = trace(mask, w, h, spur: max(4, options.minLength / 2))

        var segments: [Segment] = []
        for path in paths {
            let simple = simplify(path, tolerance: 1.2)
            guard simple.count >= 2 else { continue }
            for k in 1..<simple.count where (simple[k] - simple[k - 1]).length >= 1.5 {
                segments.append((simple[k - 1], simple[k]))
            }
        }
        if options.straighten { segments = segments.map { straighten($0, degrees: 2) } }
        segments = merge(segments, degrees: 3, distance: 2.0, gap: max(4, options.minLength / 2))
        segments = extendToCorners(segments, reach: 6)
        segments = segments.filter { ($0.1 - $0.0).length >= options.minLength }
        return LineExtractionResult(segments: segments, threshold: threshold, width: image.width, height: image.height)
    }

    /// Threshold between paper and ink that best separates the two (Otsu)
    static func otsu(_ image: GrayImage) -> Int {
        var histogram = [Int](repeating: 0, count: 256)
        for p in image.pixels { histogram[Int(p)] += 1 }
        let total = image.pixels.count
        guard total > 0 else { return 128 }
        var sum = 0.0
        for i in 0..<256 { sum += Double(i) * Double(histogram[i]) }
        var sumBack = 0.0
        var weightBack = 0
        var best = -1.0
        var first = 128
        var last = 128
        for t in 0..<256 {
            weightBack += histogram[t]
            if weightBack == 0 { continue }
            let weightFore = total - weightBack
            if weightFore == 0 { break }
            sumBack += Double(t) * Double(histogram[t])
            let meanBack = sumBack / Double(weightBack)
            let meanFore = (sum - sumBack) / Double(weightFore)
            let difference = meanBack - meanFore
            let between = Double(weightBack) * Double(weightFore) * difference * difference
            // Equal scores across a gap in the histogram: take the middle of the gap
            if between > best * (1 + 1e-9) {
                best = between
                first = t
                last = t
            } else if between >= best * (1 - 1e-9) {
                last = t
            }
        }
        return (first + last) / 2
    }

    /// Ink pixels as 1 in a mask with an empty one-pixel border. Light lines on a dark picture are found too.
    static func inkMask(_ image: GrayImage, threshold: Int) -> ([UInt8], Int, Int) {
        let w = image.width + 2
        let h = image.height + 2
        var mask = [UInt8](repeating: 0, count: w * h)
        var ink = 0
        for y in 0..<image.height {
            let row = y * image.width
            let target = (y + 1) * w + 1
            for x in 0..<image.width where Int(image.pixels[row + x]) <= threshold {
                mask[target + x] = 1
                ink += 1
            }
        }
        if ink * 2 > image.width * image.height {
            for y in 0..<image.height {
                let target = (y + 1) * w + 1
                for x in 0..<image.width { mask[target + x] = mask[target + x] == 1 ? 0 : 1 }
            }
        }
        return (mask, w, h)
    }

    /// Zhang–Suen thinning: lines become one pixel wide along their middle
    static func thin(_ m: inout [UInt8], _ w: Int, _ h: Int) {
        var candidates: [Int] = []
        for i in 0..<m.count where m[i] != 0 { candidates.append(i) }
        var remove: [Int] = []
        var iteration = 0
        var changed = true
        while changed, iteration < 60 {
            changed = false
            iteration += 1
            for step in 0..<2 {
                remove.removeAll(keepingCapacity: true)
                for i in candidates where m[i] != 0 {
                    let p2 = Int(m[i - w]), p3 = Int(m[i - w + 1]), p4 = Int(m[i + 1]), p5 = Int(m[i + w + 1])
                    let p6 = Int(m[i + w]), p7 = Int(m[i + w - 1]), p8 = Int(m[i - 1]), p9 = Int(m[i - w - 1])
                    let neighbours = p2 + p3 + p4 + p5 + p6 + p7 + p8 + p9
                    if neighbours < 2 || neighbours > 6 { continue }
                    var transitions = 0
                    if p2 == 0 && p3 == 1 { transitions += 1 }
                    if p3 == 0 && p4 == 1 { transitions += 1 }
                    if p4 == 0 && p5 == 1 { transitions += 1 }
                    if p5 == 0 && p6 == 1 { transitions += 1 }
                    if p6 == 0 && p7 == 1 { transitions += 1 }
                    if p7 == 0 && p8 == 1 { transitions += 1 }
                    if p8 == 0 && p9 == 1 { transitions += 1 }
                    if p9 == 0 && p2 == 1 { transitions += 1 }
                    if transitions != 1 { continue }
                    if step == 0 {
                        if p2 * p4 * p6 != 0 || p4 * p6 * p8 != 0 { continue }
                    } else {
                        if p2 * p4 * p8 != 0 || p2 * p6 * p8 != 0 { continue }
                    }
                    remove.append(i)
                }
                for i in remove { m[i] = 0 }
                if !remove.isEmpty { changed = true }
            }
            candidates = candidates.filter { m[$0] != 0 }
        }
    }

    /// Corner pixels of diagonal steps are dropped so every skeleton pixel inside a line has two neighbours
    static func removeStairs(_ m: inout [UInt8], _ w: Int, _ h: Int) {
        for i in 0..<m.count where m[i] != 0 {
            let x = i % w
            let y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { continue }
            let n = m[i - w] != 0, s = m[i + w] != 0, e = m[i + 1] != 0, west = m[i - 1] != 0
            let ne = m[i - w + 1] != 0, nw = m[i - w - 1] != 0, se = m[i + w + 1] != 0, sw = m[i + w - 1] != 0
            var drop = false
            if n && e && !s && !west && !sw { drop = true }
            if n && west && !s && !e && !se { drop = true }
            if s && e && !n && !west && !nw { drop = true }
            if s && west && !n && !e && !ne { drop = true }
            if drop { m[i] = 0 }
        }
    }

    /// Follows the skeleton from ends and crossings; short dead-end spurs are left out
    static func trace(_ m: [UInt8], _ w: Int, _ h: Int, spur: Double) -> [[Vec2]] {
        let offsets = [-w - 1, -w, -w + 1, -1, 1, w - 1, w, w + 1]
        var pixels: [Int] = []
        for i in 0..<m.count where m[i] != 0 { pixels.append(i) }
        var degree = [UInt8](repeating: 0, count: m.count)
        for i in pixels {
            var n: UInt8 = 0
            for o in offsets where m[i + o] != 0 { n += 1 }
            degree[i] = n
        }
        func isNode(_ i: Int) -> Bool { degree[i] != 2 }
        func point(_ i: Int) -> Vec2 { Vec2(Double(i % w - 1) + 0.5, Double(i / w - 1) + 0.5) }

        var used = [Bool](repeating: false, count: m.count)
        var paths: [[Vec2]] = []

        func keep(_ path: [Int]) {
            guard path.count >= 2 else { return }
            let points = path.map(point)
            let deadEnd = degree[path[0]] <= 1 || degree[path[path.count - 1]] <= 1
            if deadEnd, CADDrawing.length(points) < spur { return }
            paths.append(points)
        }

        func walk(from start: Int, to first: Int) -> [Int] {
            var path = [start, first]
            used[first] = true
            var previous = start
            var current = first
            while !isNode(current) {
                var next = -1
                for o in offsets {
                    let k = current + o
                    if k == previous || m[k] == 0 { continue }
                    if isNode(k) {
                        if k != start || path.count > 2 { next = k }
                    } else if !used[k] {
                        next = k
                    }
                    if next >= 0 { break }
                }
                if next < 0 { break }
                path.append(next)
                if isNode(next) { break }
                used[next] = true
                previous = current
                current = next
            }
            return path
        }

        for start in pixels where isNode(start) {
            for o in offsets {
                let n = start + o
                guard m[n] != 0 else { continue }
                if isNode(n) {
                    if start < n { keep([start, n]) }
                    continue
                }
                if used[n] { continue }
                keep(walk(from: start, to: n))
            }
        }
        // Closed loops with no end or crossing
        for start in pixels where !isNode(start) && !used[start] {
            used[start] = true
            var path = [start]
            var previous = -1
            var current = start
            while true {
                var next = -1
                for o in offsets {
                    let k = current + o
                    if k == previous || m[k] == 0 { continue }
                    if !used[k] {
                        next = k
                        break
                    }
                }
                if next < 0 { break }
                used[next] = true
                path.append(next)
                previous = current
                current = next
            }
            if path.count > 2 { path.append(start) }
            keep(path)
        }
        return paths
    }

    /// Douglas–Peucker: the fewest points that stay within `tolerance` of the path
    static func simplify(_ points: [Vec2], tolerance: Double) -> [Vec2] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            var farthest = -1
            var distance = 0.0
            for k in (first + 1)..<last {
                let d = Geo.distance(points[k], segment: points[first], points[last])
                if d > distance {
                    distance = d
                    farthest = k
                }
            }
            if distance > tolerance, farthest > 0 {
                keep[farthest] = true
                stack.append((first, farthest))
                stack.append((farthest, last))
            }
        }
        var out: [Vec2] = []
        for k in points.indices where keep[k] { out.append(points[k]) }
        return out
    }

    /// Lines almost horizontal or vertical become exactly so, about their middle
    static func straighten(_ s: Segment, degrees: Double) -> Segment {
        let d = s.1 - s.0
        let angle = abs(atan2(d.y, d.x) * 180 / Double.pi)
        if angle <= degrees || angle >= 180 - degrees {
            let y = (s.0.y + s.1.y) / 2
            return (Vec2(s.0.x, y), Vec2(s.1.x, y))
        }
        if abs(angle - 90) <= degrees {
            let x = (s.0.x + s.1.x) / 2
            return (Vec2(x, s.0.y), Vec2(x, s.1.y))
        }
        return s
    }

    /// Direction of a line, 0…180°
    static func angle(_ s: Segment) -> Double {
        let d = s.1 - s.0
        var a = atan2(d.y, d.x) * 180 / Double.pi
        if a < 0 { a += 180 }
        if a >= 180 { a -= 180 }
        return a
    }

    /// Pieces on the same line that touch or nearly touch become one line
    static func merge(_ input: [Segment], degrees: Double, distance: Double, gap: Double) -> [Segment] {
        var items = input
        var round = 0
        var merged = true
        while merged, round < 4 {
            merged = false
            round += 1
            let angles = items.map(angle)
            let order = items.indices.sorted { angles[$0] < angles[$1] }
            var used = [Bool](repeating: false, count: items.count)
            var result: [Segment] = []
            for (position, i) in order.enumerated() where !used[i] {
                used[i] = true
                var current = items[i]
                var q = position + 1
                while q < order.count {
                    let j = order[q]
                    q += 1
                    if angles[j] - angles[i] > degrees { break }
                    if used[j] { continue }
                    if let joined = join(current, items[j], degrees: degrees, distance: distance, gap: gap) {
                        current = joined
                        used[j] = true
                        merged = true
                    }
                }
                result.append(current)
            }
            // Lines near 0° and near 180° have the same direction
            items = result
        }
        return items
    }

    /// One line covering both when they lie on the same line with at most `gap` between them
    static func join(_ a: Segment, _ b: Segment, degrees: Double, distance: Double, gap: Double) -> Segment? {
        let da = a.1 - a.0
        let la = da.length
        let db = b.1 - b.0
        let lb = db.length
        guard la > 1e-9, lb > 1e-9 else { return nil }
        let ua = da * (1 / la)
        let ub = db * (1 / lb)
        let cross = abs(ua.x * ub.y - ua.y * ub.x)
        guard cross <= sin(degrees * Double.pi / 180) else { return nil }
        guard distanceToLine(b.0, a.0, ua) <= distance, distanceToLine(b.1, a.0, ua) <= distance else { return nil }
        let t0 = 0.0
        let t1 = la
        let s0 = (b.0 - a.0).dot(ua)
        let s1 = (b.1 - a.0).dot(ua)
        let bLow = min(s0, s1)
        let bHigh = max(s0, s1)
        let space = max(bLow, t0) - min(bHigh, t1)
        guard space <= gap else { return nil }
        let low = min(t0, bLow)
        let high = max(t1, bHigh)
        // Keep the longer line's position across, so short pieces do not pull it sideways
        let base = la >= lb ? a.0 : b.0 - ua * s0
        return (base + ua * low, base + ua * high)
    }

    /// Ends that stop short of another line (by up to `reach`) are extended to meet it, making clean corners
    static func extendToCorners(_ input: [Segment], reach: Double) -> [Segment] {
        var items = input
        let cell = 32.0
        var grid: [Int: [Int]] = [:]
        func key(_ x: Int, _ y: Int) -> Int { (x &* 73_856_093) ^ (y &* 19_349_663) }
        for (index, s) in items.enumerated() {
            let x0 = Int(((min(s.0.x, s.1.x) - reach) / cell).rounded(.down))
            let x1 = Int(((max(s.0.x, s.1.x) + reach) / cell).rounded(.down))
            let y0 = Int(((min(s.0.y, s.1.y) - reach) / cell).rounded(.down))
            let y1 = Int(((max(s.0.y, s.1.y) + reach) / cell).rounded(.down))
            if (x1 - x0 + 1) * (y1 - y0 + 1) > 4096 { continue }
            for gx in x0...x1 {
                for gy in y0...y1 { grid[key(gx, gy), default: []].append(index) }
            }
        }
        for index in items.indices {
            for end in 0..<2 {
                let s = items[index]
                let p = end == 0 ? s.0 : s.1
                let other = end == 0 ? s.1 : s.0
                let direction = (p - other).normalized
                let gx = Int((p.x / cell).rounded(.down))
                let gy = Int((p.y / cell).rounded(.down))
                var best: Vec2?
                var bestDistance = reach
                for j in grid[key(gx, gy)] ?? [] where j != index {
                    let t = items[j]
                    guard let x = intersection(p, direction, t.0, t.1 - t.0) else { continue }
                    let along = (x - p).dot(direction)
                    // Only forwards (or a hair back), and the meeting point must lie on the other line
                    guard along > -1, along < bestDistance else { continue }
                    let tl = (t.1 - t.0).length
                    guard tl > 1e-9 else { continue }
                    let ut = (t.1 - t.0) * (1 / tl)
                    let at = (x - t.0).dot(ut)
                    guard at >= -reach, at <= tl + reach else { continue }
                    best = x
                    bestDistance = along
                }
                if let best {
                    if end == 0 { items[index].0 = best } else { items[index].1 = best }
                }
            }
        }
        return items
    }

    /// Distance from p to the line through `origin` with unit direction `u`
    static func distanceToLine(_ p: Vec2, _ origin: Vec2, _ u: Vec2) -> Double {
        let d = p - origin
        return abs(d.x * u.y - d.y * u.x)
    }

    /// Where the line p + t·d meets the line q + s·e; nil when they are parallel
    static func intersection(_ p: Vec2, _ d: Vec2, _ q: Vec2, _ e: Vec2) -> Vec2? {
        let denominator = d.x * e.y - d.y * e.x
        guard abs(denominator) > 1e-9 * d.length * e.length else { return nil }
        let w = q - p
        let t = (w.x * e.y - w.y * e.x) / denominator
        return p + d * t
    }

    /// The lines as a drawing in picture pixels, with Y up (the picture's height becomes the top)
    static func drawing(_ result: LineExtractionResult, name: String, source: CADDrawing.Source,
                        unitsPerPixel: Double = 1, layer: String = "LINES") -> CADDrawing {
        let height = Double(result.height)
        let entities = result.segments.map { s -> CADDrawing.Entity in
            let a = Vec2(s.0.x * unitsPerPixel, (height - s.0.y) * unitsPerPixel)
            let b = Vec2(s.1.x * unitsPerPixel, (height - s.1.y) * unitsPerPixel)
            return .line(a, b, layer: layer)
        }
        var drawing = CADDrawing(name: name, source: source, layers: [CADDrawing.Layer(id: layer, aci: 7, visible: true)],
                                 entities: entities)
        drawing.underlayRect = [0, 0, Double(result.width) * unitsPerPixel, height * unitsPerPixel]
        return drawing
    }
}
