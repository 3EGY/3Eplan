import Foundation

/// One line of an element's details: what it is and its value
struct DetailRow: Codable, Equatable, Identifiable {
    var title: String
    var value: String
    var id: String { title }
    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
}

/// Everything known about the selected parts of a drawing
extension DrawingEdit {
    static func kindTitle(_ kind: CADDrawing.Kind) -> String {
        switch kind {
        case .line: return tr("Line", "خط")
        case .polyline: return tr("Polyline", "خط متعدد")
        case .arc: return tr("Arc", "قوس")
        case .circle: return tr("Circle", "دائرة")
        case .text: return tr("Text", "نص")
        }
    }

    /// Length of the entity's line work, in drawing units
    static func length(of e: Entity) -> Double {
        switch e.kind {
        case .line, .polyline:
            var total = 0.0
            for s in e.segments() { total += (s.1 - s.0).length }
            return total
        case .circle: return 2 * Double.pi * e.radius
        case .arc: return sweep(of: e) * Double.pi / 180 * e.radius
        case .text: return 0
        }
    }

    /// Area it encloses (closed polylines and circles), in square drawing units
    static func area(of e: Entity) -> Double? {
        if e.kind == .circle { return Double.pi * e.radius * e.radius }
        guard e.kind == .polyline, let ring = Drawing3D.outline(e) else { return nil }
        return CADDrawing.area(ring)
    }

    /// Degrees an arc turns through
    static func sweep(of e: Entity) -> Double {
        guard let a = e.arc, a.count >= 5 else { return 0 }
        let s = wrapped(a[4] - a[3])
        return s == 0 ? 360 : s
    }

    /// "3.250 m", or drawing units while the scale is not set
    static func lengthText(_ units: Double, in d: CADDrawing) -> String {
        if let m = d.metres(units) { return String(format: "%.3f ", m) + tr("m", "م") }
        return CADDrawing.number(units) + " " + tr("units", "وحدة")
    }

    static func areaText(_ units: Double, in d: CADDrawing) -> String {
        if let k = d.metresPerUnit { return String(format: "%.2f ", units * k * k) + tr("m²", "م²") }
        return CADDrawing.number(units) + " " + tr("square units", "وحدة مربعة")
    }

    private static func pointText(_ p: Vec2) -> String { String(format: "%.2f ، %.2f", p.x, p.y) }
    private static func degreesText(_ v: Double) -> String { String(format: "%.1f°", v) }

    /// Full details of one entity, or the totals of several
    static func details(_ chosen: Set<Int>, in d: CADDrawing) -> [DetailRow] {
        let list = chosen.sorted().filter { d.entities.indices.contains($0) }
        guard let first = list.first else { return [] }
        if list.count == 1 { return details(of: d.entities[first], index: first, in: d) }
        return totals(list.map { d.entities[$0] }, in: d)
    }

    private static func details(of e: Entity, index: Int, in d: CADDrawing) -> [DetailRow] {
        var rows: [DetailRow] = [DetailRow(tr("Type", "النوع"), kindTitle(e.kind)), DetailRow(tr("Layer", "الطبقة"), e.layer)]
        if e.kind != .text { rows.append(DetailRow(tr("In 3D", "في 3D"), d.settings3D(e.layer).role.title)) }
        let v = e.vertices
        switch e.kind {
        case .line:
            rows.append(DetailRow(tr("Length", "الطول"), lengthText(length(of: e), in: d)))
            if v.count >= 2 {
                let delta = v[1] - v[0]
                rows.append(DetailRow(tr("Angle", "الزاوية"), degreesText(angle(from: v[0], to: v[1]))))
                rows.append(DetailRow(tr("Across (X)", "الفرق الأفقي (X)"), lengthText(abs(delta.x), in: d)))
                rows.append(DetailRow(tr("Up (Y)", "الفرق الرأسي (Y)"), lengthText(abs(delta.y), in: d)))
                rows.append(DetailRow(tr("Start", "البداية"), pointText(v[0])))
                rows.append(DetailRow(tr("End", "النهاية"), pointText(v[1])))
            }
        case .polyline:
            let isClosed = Drawing3D.outline(e) != nil
            rows.append(DetailRow(tr("Shape", "الشكل"), isClosed ? tr("Closed", "مغلق") : tr("Open", "مفتوح")))
            rows.append(DetailRow(isClosed ? tr("Perimeter", "المحيط") : tr("Length", "الطول"), lengthText(length(of: e), in: d)))
            if let a = area(of: e) { rows.append(DetailRow(tr("Area", "المساحة"), areaText(a, in: d))) }
            rows.append(DetailRow(tr("Points", "عدد النقاط"), "\(v.count)"))
            if let p = v.first { rows.append(DetailRow(tr("Start", "البداية"), pointText(p))) }
            if !isClosed, let p = v.last { rows.append(DetailRow(tr("End", "النهاية"), pointText(p))) }
        case .circle:
            rows.append(DetailRow(tr("Radius", "نصف القطر"), lengthText(e.radius, in: d)))
            rows.append(DetailRow(tr("Diameter", "القطر"), lengthText(e.radius * 2, in: d)))
            rows.append(DetailRow(tr("Perimeter", "المحيط"), lengthText(length(of: e), in: d)))
            if let a = area(of: e) { rows.append(DetailRow(tr("Area", "المساحة"), areaText(a, in: d))) }
            if let c = e.center { rows.append(DetailRow(tr("Centre", "المركز"), pointText(c))) }
        case .arc:
            rows.append(DetailRow(tr("Radius", "نصف القطر"), lengthText(e.radius, in: d)))
            rows.append(DetailRow(tr("Length", "الطول"), lengthText(length(of: e), in: d)))
            if let a = e.arc, a.count >= 5 {
                rows.append(DetailRow(tr("Angle", "الزاوية"), degreesText(sweep(of: e))))
                rows.append(DetailRow(tr("From – to", "من – إلى"), degreesText(wrapped(a[3])) + " – " + degreesText(wrapped(a[4]))))
            }
            if let c = e.center { rows.append(DetailRow(tr("Centre", "المركز"), pointText(c))) }
        case .text:
            rows.append(DetailRow(tr("Text", "النص"), e.text ?? ""))
            rows.append(DetailRow(tr("Letter height", "ارتفاع الحرف"), lengthText(e.textHeight, in: d)))
            rows.append(DetailRow(tr("Angle", "الزاوية"), degreesText(e.textRotation)))
            if let p = v.first { rows.append(DetailRow(tr("Place", "المكان"), pointText(p))) }
        }
        if e.kind == .polyline || e.kind == .arc, let b = box(of: e) {
            let size = b.max - b.min
            rows.append(DetailRow(tr("Width × height", "العرض × الارتفاع"), lengthText(size.x, in: d) + " × " + lengthText(size.y, in: d)))
        }
        let aci = d.layer(e.layer)?.aci ?? 7
        rows.append(DetailRow(tr("Colour", "اللون"), "ACI \(aci)"))
        rows.append(DetailRow(tr("Number in the drawing", "رقمه في المخطط"), "\(index + 1)"))
        return rows
    }

    private static func totals(_ list: [Entity], in d: CADDrawing) -> [DetailRow] {
        var rows: [DetailRow] = [DetailRow(tr("Selected", "المحدد"), "\(list.count)")]
        let kinds: [CADDrawing.Kind] = [.line, .polyline, .arc, .circle, .text]
        var parts: [String] = []
        for k in kinds {
            let n = list.filter { $0.kind == k }.count
            if n > 0 { parts.append("\(kindTitle(k)): \(n)") }
        }
        rows.append(DetailRow(tr("Types", "الأنواع"), parts.joined(separator: " ، ")))
        var layers: [String] = []
        var counts: [String: Int] = [:]
        for e in list {
            if counts[e.layer] == nil { layers.append(e.layer) }
            counts[e.layer, default: 0] += 1
        }
        rows.append(DetailRow(tr("Layers", "الطبقات"), layers.map { "\($0) (\(counts[$0] ?? 0))" }.joined(separator: " ، ")))
        var total = 0.0
        var area = 0.0
        for e in list {
            total += length(of: e)
            area += DrawingEdit.area(of: e) ?? 0
        }
        if total > 0 { rows.append(DetailRow(tr("Total length", "إجمالي الطول"), lengthText(total, in: d))) }
        if area > 0 { rows.append(DetailRow(tr("Total area", "إجمالي المساحة"), areaText(area, in: d))) }
        var all: Box?
        for e in list {
            guard let b = box(of: e) else { continue }
            if let a = all {
                all = (min: Vec2(min(a.min.x, b.min.x), min(a.min.y, b.min.y)), max: Vec2(max(a.max.x, b.max.x), max(a.max.y, b.max.y)))
            } else {
                all = b
            }
        }
        if let b = all {
            let size = b.max - b.min
            rows.append(DetailRow(tr("Width × height", "العرض × الارتفاع"), lengthText(size.x, in: d) + " × " + lengthText(size.y, in: d)))
        }
        return rows
    }
}

// MARK: - Layers

extension DrawingEdit {
    /// Only this layer stays visible
    static func showOnly(_ layer: String, in d: inout CADDrawing) {
        for i in d.layers.indices { d.layers[i].visible = d.layers[i].id == layer }
    }

    /// Everything on `from` moves to `to`; the empty layer goes too when `removing`. Returns how many moved.
    @discardableResult
    static func mergeLayer(_ from: String, into to: String, removing: Bool, in d: inout CADDrawing) -> Int {
        guard from != to, d.layer(to) != nil else { return 0 }
        var moved = 0
        for i in d.entities.indices where d.entities[i].layer == from {
            d.entities[i].layer = to
            moved += 1
        }
        if removing { forget(from, replacement: to, in: &d) }
        return moved
    }

    /// Removes a layer and everything on it
    static func deleteLayer(_ layer: String, in d: inout CADDrawing) {
        d.entities.removeAll { $0.layer == layer }
        forget(layer, replacement: nil, in: &d)
    }

    private static func forget(_ layer: String, replacement: String?, in d: inout CADDrawing) {
        d.layers.removeAll { $0.id == layer }
        d.layers3D?[layer] = nil
        relink(layer, to: replacement, in: &d)
    }

    /// Windows that take their masonry from `layer` follow it to its new name
    private static func relink(_ layer: String, to other: String?, in d: inout CADDrawing) {
        guard var all = d.layers3D else { return }
        for (key, value) in all {
            var s = value
            if s.aboveLayer == layer { s.aboveLayer = other }
            if s.belowLayer == layer { s.belowLayer = other }
            all[key] = s
        }
        d.layers3D = all
    }

    /// A new name for a layer; false when the name is empty or taken
    @discardableResult
    static func renameLayer(_ layer: String, to name: String, in d: inout CADDrawing) -> Bool {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != layer, d.layer(new) == nil, let i = d.layers.firstIndex(where: { $0.id == layer }) else { return false }
        // Its 3D settings were guessed from the old name: they stay as they are
        let settings = d.settings3D(layer)
        d.layers[i].id = new
        for k in d.entities.indices where d.entities[k].layer == layer { d.entities[k].layer = new }
        var all = d.layers3D ?? [:]
        all[layer] = nil
        all[new] = settings
        d.layers3D = all
        relink(layer, to: new, in: &d)
        return true
    }

    /// A stair over the chosen lines, added to the drawing's stairs. Returns how many were made.
    @discardableResult
    static func makeStairs(_ chosen: Set<Int>, in d: inout CADDrawing) -> Int {
        let (k, _) = Drawing3D.scale(d)
        var segments: [StairFinder.Segment] = []
        for i in chosen.sorted() where d.entities.indices.contains(i) && d.entities[i].kind != .text {
            for (a, b) in d.entities[i].segments() { segments.append((a * k, b * k)) }
        }
        let made = StairFinder.make(from: segments)
        guard !made.isEmpty else { return 0 }
        var all = d.stairs ?? Drawing3D.findStairs(d)
        for s in made {
            var found = s
            Drawing3D.reachWalls(&found, in: d)
            var copy = found.unscaled(k)
            // Marking the same place again replaces what was found there
            all.removeAll { $0.covers(copy) }
            copy.id = Stair.newId(in: all.map(\.id))
            copy.source = "manual"
            all.append(copy)
        }
        d.stairs = all
        return made.count
    }
}
