import CoreText
import Foundation
import UIKit

/// Layered PDF (optional content groups): every CAD layer of the drawing is a PDF layer that can be shown or hidden
/// from the reader's layers panel. Text is drawn as glyph outlines so Arabic prints correctly without embedding fonts.
/// Page 1 holds all layers, then one page per trade (architecture + that trade), then an index of the layers.
/// The stamp (3Eplan, project, created and exported date and time) is printed on every page. Ported from 3EQTO.
enum LayeredPDF {
    static let pageSize = CGSize(width: 1190.55, height: 841.89)   // A3 landscape

    private struct Sheet {
        var title: String
        var layers: [DrawingLayer]
    }

    static func data(_ d: PlanDrawing) -> Data {
        let architecture = d.layers.filter { $0.trade == nil }
        var sheets = [Sheet(title: tr("All layers", "جميع الطبقات"), layers: d.layers)]
        for trade in d.tradesWithContent {
            sheets.append(Sheet(title: trade.title, layers: architecture + d.layers.filter { $0.trade == trade }))
        }
        let pageCount = sheets.count + 1

        // Object numbers: 1 catalog, 2 pages, OCGs, then a page and its content stream per page, then the info
        let ocgStart = 3
        let ocgIds = d.layers.indices.map { ocgStart + $0 }
        let firstPage = ocgStart + d.layers.count
        let pageIds = (0..<pageCount).map { firstPage + $0 * 2 }
        let infoId = firstPage + pageCount * 2
        var objects = [Data?](repeating: nil, count: infoId + 1)

        let refs = ocgIds.map { "\($0) 0 R" }.joined(separator: " ")
        var order = ""
        var sections: [String] = []
        for layer in d.layers where !sections.contains(layer.section) { sections.append(layer.section) }
        for section in sections {
            let members = d.layers.indices.filter { d.layers[$0].section == section }.map { "\(ocgIds[$0]) 0 R" }
            order += "[\(pdfText(section)) \(members.joined(separator: " "))] "
        }
        objects[1] = Data("""
        << /Type /Catalog /Pages 2 0 R /PageMode /UseOC
           /OCProperties << /OCGs [\(refs)]
              /D << /Name \(pdfText("3Eplan – " + d.stamp.projectName)) /BaseState /ON /ON [\(refs)] /OFF []
                    /Order [\(order)] /RBGroups [] /Locked []
                    /AS [ << /Event /View /Category [/View] /OCGs [\(refs)] >>
                          << /Event /Print /Category [/Print] /OCGs [\(refs)] >> ] >> >> >>
        """.utf8)
        objects[2] = Data("<< /Type /Pages /Kids [\(pageIds.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(pageCount) >>".utf8)
        for (i, layer) in d.layers.enumerated() {
            objects[ocgIds[i]] = Data("""
            << /Type /OCG /Name \(pdfText("\(layer.id) – \(layer.title)")) /Intent [/View /Design]
               /Usage << /View << /ViewState /ON >> /Print << /PrintState /ON >> /Export << /ExportState /ON >> >> >>
            """.utf8)
        }
        let properties = d.layers.indices.map { "/L\($0 + 1) \(ocgIds[$0]) 0 R" }.joined(separator: " ")

        for (n, sheet) in sheets.enumerated() {
            var content = PDFCommands()
            let area = drawingArea
            let fit = Fit(bounds: d.bounds, area: area)
            frame(&content, stamp: d.stamp, title: sheet.title, page: n + 1, of: pageCount, scale: fit.scaleText)
            scaleBar(&content, fit: fit, area: area)
            for layer in sheet.layers {
                guard let index = d.layers.firstIndex(of: layer) else { continue }
                let shapes = d.shapes(in: layer.id)
                content.raw("/OC /L\(index + 1) BDC\n")
                draw(shapes, layer: layer, fit: fit, into: &content)
                content.raw("EMC\n")
            }
            objects[pageIds[n] + 1] = stream(content.data)
            objects[pageIds[n]] = page(contents: pageIds[n] + 1, properties: properties)
        }

        var index = PDFCommands()
        frame(&index, stamp: d.stamp, title: tr("Layers index", "فهرس الطبقات"), page: pageCount, of: pageCount, scale: nil)
        layerIndex(&index, drawing: d)
        objects[pageIds[pageCount - 1] + 1] = stream(index.data)
        objects[pageIds[pageCount - 1]] = page(contents: pageIds[pageCount - 1] + 1, properties: properties)

        let stamp = d.stamp
        objects[infoId] = Data("""
        << /Title \(pdfText(stamp.projectName)) /Author (3Eplan) /Subject \(pdfText(stamp.exportLine))
           /Keywords \(pdfText("3Eplan; \(stamp.projectName); " + tr("layers", "طبقات")))
           /Creator \(pdfText(stamp.appLine)) /Producer (3Eplan layered PDF)
           /CreationDate (\(pdfDate(stamp.exportedAt))) /ModDate (\(pdfDate(stamp.exportedAt))) >>
        """.utf8)
        return assemble(objects, root: 1, info: infoId)
    }

    // MARK: - Page layout

    private static let margin: CGFloat = 28
    private static let headerHeight: CGFloat = 62
    private static let footerHeight: CGFloat = 24

    /// Where the plan goes: inside the frame, below the header band and above the footer
    private static var drawingArea: CGRect {
        CGRect(x: margin + 16, y: margin + footerHeight + 14,
               width: pageSize.width - 2 * margin - 32, height: pageSize.height - 2 * margin - headerHeight - footerHeight - 28)
    }

    /// Plan metres → page points (both Y up)
    private struct Fit {
        let s: CGFloat, ox: CGFloat, oy: CGFloat, lo: Vec2
        init(bounds: (min: Vec2, max: Vec2), area: CGRect) {
            let w = Swift.max(bounds.max.x - bounds.min.x, 0.5), h = Swift.max(bounds.max.y - bounds.min.y, 0.5)
            s = Swift.min(area.width / CGFloat(w), area.height / CGFloat(h))
            ox = area.minX + (area.width - CGFloat(w) * s) / 2
            oy = area.minY + (area.height - CGFloat(h) * s) / 2
            lo = bounds.min
        }
        func pt(_ p: Vec2) -> CGPoint { CGPoint(x: ox + CGFloat(p.x - lo.x) * s, y: oy + CGFloat(p.y - lo.y) * s) }
        /// Approximate paper scale: 1 m = s points = s × 0.3528 mm
        var scaleText: String {
            let n = 1000 / (Double(s) * 0.352_778)
            let nice = [10, 20, 25, 50, 75, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000].min { abs(Double($0) - n) < abs(Double($1) - n) } ?? Int(n)
            return "≈ 1:\(nice) (A3)"
        }
    }

    private static let brand = DrawingColor(0.11, 0.36, 0.72)
    private static let ink = DrawingColor(0.10, 0.10, 0.12)
    private static let muted = DrawingColor(0.40, 0.42, 0.46)

    /// Frame, header band and footer: always printed, outside any layer
    private static func frame(_ c: inout PDFCommands, stamp: ExportStamp, title: String, page: Int, of count: Int, scale: String?,
                              units: String? = nil) {
        let W = pageSize.width, H = pageSize.height
        let outer = CGRect(x: margin, y: margin, width: W - 2 * margin, height: H - 2 * margin)
        c.strokeRect(outer, color: ink, width: 1.2)
        let bandY = H - margin - headerHeight
        c.line(CGPoint(x: margin, y: bandY), CGPoint(x: W - margin, y: bandY), color: ink, width: 0.8)
        c.line(CGPoint(x: margin, y: margin + footerHeight), CGPoint(x: W - margin, y: margin + footerHeight), color: muted, width: 0.5)

        let arabic = AppLanguage.isArabic
        let lead: CGFloat = arabic ? W - margin - 14 : margin + 14
        let trail: CGFloat = arabic ? margin + 14 : W - margin - 14
        let leadAlign: DrawingTextAlign = arabic ? .right : .left
        let trailAlign: DrawingTextAlign = arabic ? .left : .right

        // Leading block: the app
        c.text(ExportStamp.appName, at: CGPoint(x: lead, y: bandY + 38), size: 24, weight: .heavy, color: brand, align: leadAlign)
        c.text(stamp.exportLine, at: CGPoint(x: lead, y: bandY + 14), size: 9, color: muted, align: leadAlign)
        // Centre: project and sheet
        c.text(stamp.projectName, at: CGPoint(x: W / 2, y: bandY + 40), size: 17, weight: .bold, color: ink, align: .center)
        c.text(title, at: CGPoint(x: W / 2, y: bandY + 17), size: 11, weight: .medium, color: muted, align: .center)
        // Trailing block: dates, scale, page
        c.text(stamp.createdLine, at: CGPoint(x: trail, y: bandY + 44), size: 9, color: muted, align: trailAlign)
        c.text((units ?? tr("Units: mm", "الوحدات: مم")) + (scale.map { "  ·  " + tr("Scale ", "المقياس ") + $0 } ?? ""),
               at: CGPoint(x: trail, y: bandY + 29), size: 9, color: muted, align: trailAlign)
        c.text(tr("Page \(page) of \(count)", "صفحة \(page) من \(count)"), at: CGPoint(x: trail, y: bandY + 14), size: 9,
               weight: .semibold, color: ink, align: trailAlign)

        // Footer stamp
        c.text(stamp.line, at: CGPoint(x: lead, y: margin + 12), size: 8, color: muted, align: leadAlign)
        c.text(tr("Layers can be shown or hidden from the PDF reader’s layers panel", "يمكن إظهار الطبقات وإخفاؤها من لوحة الطبقات في قارئ PDF"),
               at: CGPoint(x: trail, y: margin + 12), size: 8, color: muted, align: trailAlign)
    }

    private static func scaleBar(_ c: inout PDFCommands, fit: Fit, area: CGRect) {
        let length = fit.s   // 1 m
        guard length > 8, length < area.width / 2 else { return }
        let x = area.maxX - length, y = area.minY - 6
        c.line(CGPoint(x: x, y: y), CGPoint(x: x + length, y: y), color: ink, width: 1.6)
        for px in [x, x + length] { c.line(CGPoint(x: px, y: y - 3), CGPoint(x: px, y: y + 3), color: ink, width: 0.8) }
        c.text(tr("1 m", "1 م"), at: CGPoint(x: x + length / 2, y: y + 8), size: 8, color: ink, align: .center)
    }

    private static func draw(_ shapes: [DrawingShape], layer: DrawingLayer, fit: Fit, into c: inout PDFCommands) {
        let width = max(0.3, CGFloat(layer.lineWeight) / 100 * 2.835 * 0.8)
        let fill = layer.color.tint(layer.fill)
        func size(_ h: Double) -> CGFloat { min(max(CGFloat(h) * fit.s, 3.4), 26) }
        for shape in shapes {
            switch shape {
            case let .line(a, b):
                c.line(fit.pt(a), fit.pt(b), color: layer.color, width: width)
            case let .polyline(points, closed, filled):
                c.path(points.map(fit.pt), closed: closed, stroke: layer.color, fill: filled && closed && layer.fill > 0 ? fill : nil, width: width)
            case let .circle(center, radius, filled):
                c.circle(fit.pt(center), radius: CGFloat(radius) * fit.s, stroke: layer.color,
                         fill: filled ? (layer.fill > 0 ? fill : DrawingColor(1, 1, 1)) : nil, width: width)
            case let .arc(center, radius, start, end):
                let steps = max(8, Int(abs(end - start) / 6))
                let pts = (0...steps).map { i -> CGPoint in
                    let a = (start + (end - start) * Double(i) / Double(steps)) * .pi / 180
                    return fit.pt(center + Vec2(cos(a), sin(a)) * radius)
                }
                c.path(pts, closed: false, stroke: layer.color, fill: nil, width: width)
            case let .text(value, at, height, angle, align):
                c.text(value, at: fit.pt(at), size: size(height), color: layer.color, align: align,
                       rotation: CGFloat(angle * .pi / 180))
            }
        }
    }

    /// Last page: every layer with its colour, CAD name, title and number of drawn objects
    private static func layerIndex(_ c: inout PDFCommands, drawing d: PlanDrawing) {
        let area = drawingArea
        let rows = d.layers
        let perColumn = rows.count > 40 ? (rows.count + 1) / 2 : rows.count
        let columns = rows.count > 40 ? 2 : 1
        let columnWidth = area.width / CGFloat(columns)
        let rowHeight = min(15, (area.height - 30) / CGFloat(max(perColumn, 1)))
        let arabic = AppLanguage.isArabic
        for col in 0..<columns {
            let x0 = arabic ? area.maxX - CGFloat(col + 1) * columnWidth : area.minX + CGFloat(col) * columnWidth
            var y = area.maxY - 10
            let headers = [(tr("CAD layer", "طبقة CAD"), 30.0), (tr("Content", "المحتوى"), 150.0), (tr("Objects", "العناصر"), columnWidth - 60)]
            for (title, dx) in headers {
                c.text(title, at: CGPoint(x: x0 + CGFloat(dx), y: y), size: 9, weight: .bold, color: ink, align: .left)
            }
            y -= rowHeight + 4
            for layer in rows.dropFirst(col * perColumn).prefix(perColumn) {
                let count = d.shapes(in: layer.id).count
                c.path([CGPoint(x: x0 + 8, y: y - 4), CGPoint(x: x0 + 22, y: y - 4), CGPoint(x: x0 + 22, y: y + 4), CGPoint(x: x0 + 8, y: y + 4)],
                       closed: true, stroke: layer.color, fill: layer.color, width: 0.5)
                c.text(layer.id, at: CGPoint(x: x0 + 30, y: y), size: 8.5, weight: .semibold, color: ink, align: .left)
                c.text(layer.trade == nil ? "\(layer.section) – \(layer.title)" : layer.title,
                       at: CGPoint(x: x0 + 150, y: y), size: 8.5, color: count > 0 ? ink : muted, align: .left)
                c.text(count > 0 ? "\(count)" : "—", at: CGPoint(x: x0 + columnWidth - 60, y: y), size: 8.5, color: count > 0 ? ink : muted, align: .left)
                y -= rowHeight
            }
        }
        c.text(tr("\(d.layers.count) layers · the same layers are in the DXF file", "\(d.layers.count) طبقة · الطبقات نفسها موجودة في ملف DXF"),
               at: CGPoint(x: area.midX, y: area.minY + 4), size: 9, weight: .medium, color: muted, align: .center)
    }

    // MARK: - PDF objects

    private static func page(contents: Int, properties: String) -> Data {
        Data("""
        << /Type /Page /Parent 2 0 R /MediaBox [0 0 \(num(pageSize.width)) \(num(pageSize.height))]
           /Resources << /ProcSet [/PDF] /Properties << \(properties) >> >> /Contents \(contents) 0 R >>
        """.utf8)
    }

    private static func stream(_ content: Data) -> Data {
        if let packed = zlib(content) {
            var d = Data("<< /Length \(packed.count) /Filter /FlateDecode >>\nstream\n".utf8)
            d.append(packed)
            d.append(Data("\nendstream".utf8))
            return d
        }
        var d = Data("<< /Length \(content.count) >>\nstream\n".utf8)
        d.append(content)
        d.append(Data("\nendstream".utf8))
        return d
    }

    /// zlib stream (header + deflate + Adler-32), as FlateDecode expects
    private static func zlib(_ data: Data) -> Data? {
        guard let deflated = try? (data as NSData).compressed(using: .zlib) as Data else { return nil }
        var a: UInt32 = 1, b: UInt32 = 0
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < bytes.count {
                let end = min(i + 5552, bytes.count)
                for k in i..<end { a += UInt32(bytes[k]); b += a }
                a %= 65521; b %= 65521
                i = end
            }
        }
        let adler = (b << 16) | a
        var out = Data([0x78, 0x9C])
        out.append(deflated)
        out.append(contentsOf: [UInt8(adler >> 24), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)])
        return out
    }

    private static func assemble(_ objects: [Data?], root: Int, info: Int) -> Data {
        var out = Data("%PDF-1.7\n%".utf8)
        out.append(contentsOf: [0xE2, 0xE3, 0xCF, 0xD3, 0x0A])
        var offsets = [Int](repeating: 0, count: objects.count)
        for id in 1..<objects.count {
            guard let object = objects[id] else { continue }
            offsets[id] = out.count
            out.append(Data("\(id) 0 obj\n".utf8))
            out.append(object)
            out.append(Data("\nendobj\n".utf8))
        }
        let xref = out.count
        out.append(Data("xref\n0 \(objects.count)\n0000000000 65535 f \n".utf8))
        for id in 1..<objects.count { out.append(Data(String(format: "%010d 00000 n \n", offsets[id]).utf8)) }
        out.append(Data("trailer\n<< /Size \(objects.count) /Root \(root) 0 R /Info \(info) 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return out
    }

    /// PDF text string in UTF-16BE, so Arabic layer names and titles show in the reader
    static func pdfText(_ s: String) -> String {
        "<FEFF" + s.utf16.map { String(format: "%04X", UInt32($0)) }.joined() + ">"
    }

    private static func pdfDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMddHHmmss"
        return "D:" + f.string(from: date) + "Z"
    }

    static func num(_ v: CGFloat) -> String { v.isFinite ? String(format: "%.2f", Double(v)) : "0" }
}

/// Content stream builder: lines, filled paths, circles and text as glyph outlines.
struct PDFCommands {
    private(set) var data = Data()

    mutating func raw(_ s: String) { data.append(Data(s.utf8)) }

    private func rgb(_ c: DrawingColor) -> String {
        "\(LayeredPDF.num(CGFloat(c.r))) \(LayeredPDF.num(CGFloat(c.g))) \(LayeredPDF.num(CGFloat(c.b)))"
    }
    private func n(_ v: CGFloat) -> String { LayeredPDF.num(v) }
    private func ok(_ p: CGPoint) -> Bool { p.x.isFinite && p.y.isFinite }

    mutating func line(_ a: CGPoint, _ b: CGPoint, color: DrawingColor, width: CGFloat) {
        guard ok(a), ok(b) else { return }
        raw("q \(rgb(color)) RG \(n(width)) w 1 J 1 j \(n(a.x)) \(n(a.y)) m \(n(b.x)) \(n(b.y)) l S Q\n")
    }

    mutating func strokeRect(_ r: CGRect, color: DrawingColor, width: CGFloat) {
        raw("q \(rgb(color)) RG \(n(width)) w \(n(r.minX)) \(n(r.minY)) \(n(r.width)) \(n(r.height)) re S Q\n")
    }

    mutating func path(_ points: [CGPoint], closed: Bool, stroke: DrawingColor, fill: DrawingColor?, width: CGFloat) {
        guard points.count >= 2, points.allSatisfy(ok), let first = points.first else { return }
        var s = "q \(rgb(stroke)) RG " + (fill.map { "\(rgb($0)) rg " } ?? "") + "\(n(width)) w 1 J 1 j \(n(first.x)) \(n(first.y)) m"
        for p in points.dropFirst() { s += " \(n(p.x)) \(n(p.y)) l" }
        s += closed ? (fill == nil ? " h S Q\n" : " h B Q\n") : " S Q\n"
        raw(s)
    }

    mutating func circle(_ c: CGPoint, radius r: CGFloat, stroke: DrawingColor, fill: DrawingColor?, width: CGFloat) {
        guard ok(c), r.isFinite, r > 0 else { return }
        let k = r * 0.552_284_75
        var s = "q \(rgb(stroke)) RG " + (fill.map { "\(rgb($0)) rg " } ?? "") + "\(n(width)) w \(n(c.x + r)) \(n(c.y)) m\n"
        s += "\(n(c.x + r)) \(n(c.y + k)) \(n(c.x + k)) \(n(c.y + r)) \(n(c.x)) \(n(c.y + r)) c\n"
        s += "\(n(c.x - k)) \(n(c.y + r)) \(n(c.x - r)) \(n(c.y + k)) \(n(c.x - r)) \(n(c.y)) c\n"
        s += "\(n(c.x - r)) \(n(c.y - k)) \(n(c.x - k)) \(n(c.y - r)) \(n(c.x)) \(n(c.y - r)) c\n"
        s += "\(n(c.x + k)) \(n(c.y - r)) \(n(c.x + r)) \(n(c.y - k)) \(n(c.x + r)) \(n(c.y)) c\n"
        s += fill == nil ? "S Q\n" : "B Q\n"
        raw(s)
    }

    mutating func text(_ value: String, at p: CGPoint, size: CGFloat, weight: UIFont.Weight = .regular, color: DrawingColor,
                       align: DrawingTextAlign, rotation: CGFloat = 0) {
        guard !value.isEmpty, ok(p), size.isFinite, size > 0,
              let path = Self.glyphPath(value, size: size, weight: weight, at: p, rotation: rotation, align: align) else { return }
        raw("q \(rgb(color)) rg\n" + Self.encode(path) + "f Q\n")
    }

    /// Shaped text (Arabic joins and right-to-left order handled by Core Text) as one outline path
    static func glyphPath(_ value: String, size: CGFloat, weight: UIFont.Weight, at p: CGPoint, rotation: CGFloat,
                          align: DrawingTextAlign) -> CGPath? {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let attributed = NSAttributedString(string: value, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let dx: CGFloat = align == .left ? 0 : align == .center ? -width / 2 : -width
        let dy = -(ascent - descent) / 2
        let combined = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let runFont = value as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for i in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) else { continue }
                combined.addPath(glyph, transform: CGAffineTransform(translationX: dx + positions[i].x, y: dy + positions[i].y))
            }
        }
        guard !combined.isEmpty else { return nil }
        var t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: rotation)
        return combined.copy(using: &t)
    }

    static func encode(_ path: CGPath) -> String {
        var s = ""
        var current = CGPoint.zero, start = CGPoint.zero
        func n(_ v: CGFloat) -> String { LayeredPDF.num(v) }
        path.applyWithBlock { pointer in
            let e = pointer.pointee
            switch e.type {
            case .moveToPoint:
                let p = e.points[0]
                s += "\(n(p.x)) \(n(p.y)) m\n"; current = p; start = p
            case .addLineToPoint:
                let p = e.points[0]
                s += "\(n(p.x)) \(n(p.y)) l\n"; current = p
            case .addQuadCurveToPoint:
                let q = e.points[0], p = e.points[1]
                let c1 = CGPoint(x: current.x + (q.x - current.x) * 2 / 3, y: current.y + (q.y - current.y) * 2 / 3)
                let c2 = CGPoint(x: p.x + (q.x - p.x) * 2 / 3, y: p.y + (q.y - p.y) * 2 / 3)
                s += "\(n(c1.x)) \(n(c1.y)) \(n(c2.x)) \(n(c2.y)) \(n(p.x)) \(n(p.y)) c\n"; current = p
            case .addCurveToPoint:
                let c1 = e.points[0], c2 = e.points[1], p = e.points[2]
                s += "\(n(c1.x)) \(n(c1.y)) \(n(c2.x)) \(n(c2.y)) \(n(p.x)) \(n(p.y)) c\n"; current = p
            case .closeSubpath:
                s += "h\n"; current = start
            @unknown default:
                break
            }
        }
        return s
    }
}

// MARK: - Opened drawings

extension LayeredPDF {
    /// An opened (or edited) drawing as a one-page layered PDF: each drawing layer is a PDF layer with the same name,
    /// hidden layers start hidden, and the stamp is printed in the frame
    static func data(_ drawing: CADDrawing, stamp: ExportStamp) -> Data {
        let layers = drawing.layers
        let ocgStart = 3
        let ocgIds: [Int] = layers.indices.map { ocgStart + $0 }
        let pageId = ocgStart + layers.count
        let infoId = pageId + 2
        var objects = [Data?](repeating: nil, count: infoId + 1)

        let refs = ocgIds.map { "\($0) 0 R" }.joined(separator: " ")
        let shown = layers.indices.filter { layers[$0].visible }.map { "\(ocgIds[$0]) 0 R" }.joined(separator: " ")
        let hidden = layers.indices.filter { !layers[$0].visible }.map { "\(ocgIds[$0]) 0 R" }.joined(separator: " ")
        objects[1] = Data("""
        << /Type /Catalog /Pages 2 0 R /PageMode /UseOC
           /OCProperties << /OCGs [\(refs)]
              /D << /Name \(pdfText(drawing.name)) /BaseState /ON /ON [\(shown)] /OFF [\(hidden)] /Order [\(refs)] /RBGroups [] >> >> >>
        """.utf8)
        objects[2] = Data("<< /Type /Pages /Kids [\(pageId) 0 R] /Count 1 >>".utf8)
        for (i, layer) in layers.enumerated() {
            objects[ocgIds[i]] = Data("<< /Type /OCG /Name \(pdfText(layer.id)) /Intent [/View /Design] >>".utf8)
        }
        let properties = layers.indices.map { "/L\($0 + 1) \(ocgIds[$0]) 0 R" }.joined(separator: " ")

        var content = PDFCommands()
        let area = drawingArea
        // Every layer is laid out, shown or not, so the PDF reader can show the hidden ones
        var everything = drawing
        for i in everything.layers.indices { everything.layers[i].visible = true }
        let bounds = everything.bounds ?? (Vec2(0, 0), Vec2(1, 1))
        let fit = Fit(bounds: bounds, area: area)
        var scale: String?
        if let m = drawing.metresPerUnit, fit.s > 0 {
            let paper: Double = m / Double(fit.s) / (0.0254 / 72)
            scale = "≈ 1:" + String(Int(paper.rounded()))
        }
        frame(&content, stamp: stamp, title: drawing.name, page: 1, of: 1, scale: scale, units: drawing.scaleText)
        for (index, layer) in layers.enumerated() {
            let c = CADDrawing.color(aci: layer.aci)
            content.raw("/OC /L\(index + 1) BDC\n")
            for e in drawing.entities where e.layer == layer.id {
                switch e.kind {
                case .text:
                    guard let value = e.text, let at = e.vertices.first else { continue }
                    let size: CGFloat = max(CGFloat(e.textHeight) * fit.s, 2)
                    content.text(value, at: fit.pt(at), size: size, color: c, align: .left,
                                 rotation: CGFloat(e.textRotation * Double.pi / 180))
                case .circle:
                    guard let centre = e.center else { continue }
                    content.circle(fit.pt(centre), radius: CGFloat(e.radius) * fit.s, stroke: c, fill: nil, width: 0.5)
                case .arc:
                    content.path(e.arcPoints().map(fit.pt), closed: false, stroke: c, fill: nil, width: 0.5)
                case .line, .polyline:
                    content.path(e.vertices.map(fit.pt), closed: e.closed == true, stroke: c, fill: nil, width: 0.5)
                }
            }
            content.raw("EMC\n")
        }
        objects[pageId + 1] = stream(content.data)
        objects[pageId] = page(contents: pageId + 1, properties: properties)
        objects[infoId] = Data("""
        << /Title \(pdfText(drawing.name)) /Author (3Eplan) /Subject \(pdfText(stamp.exportLine))
           /Creator \(pdfText(stamp.appLine)) /Producer (3Eplan layered PDF)
           /CreationDate (\(pdfDate(stamp.exportedAt))) /ModDate (\(pdfDate(stamp.exportedAt))) >>
        """.utf8)
        return assemble(objects, root: 1, info: infoId)
    }
}
