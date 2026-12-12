import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers

extension UTType {
    /// AutoCAD DXF (declared in Info.plist so DXF files open in the app)
    static let dxfDrawing = UTType(importedAs: "com.autodesk.dxf", conformingTo: .data)
}

/// What a file opened as a drawing is
enum DrawingFileKind {
    case dxf, pdf, image

    static func of(_ url: URL, data: Data) -> DrawingFileKind? {
        let ext = url.pathExtension.lowercased()
        if ext == "dxf" { return .dxf }
        if ext == "pdf" || data.starts(with: Data("%PDF".utf8)) { return .pdf }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .image) { return .image }
        if UIImage(data: data) != nil { return .image }
        return nil
    }

    static func accepts(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "dxf" || ext == "pdf" { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
    }
}

// MARK: - PDF

/// One path drawn on a PDF page, and the PDF layer (optional content group) it was drawn in
struct PDFPath {
    var points: [CGPoint]
    var closed: Bool
    var layer: String?
}

/// The lines drawn on a PDF page (plans saved from CAD keep their lines), or the page as a picture for scanned plans.
/// Coordinates are PDF points with Y up, the page turned as it is shown. PDF layers become drawing layers, as in DXF.
enum PDFDrawingReader {
    struct PageLines {
        var polylines: [PDFPath]
        var imageCount: Int
        var size: CGSize
        /// The document's layers in its own order, those it hides at first, and the colour each one is drawn in
        var layerOrder: [String] = []
        var hiddenLayers: Set<String> = []
        var layerColors: [String: DrawingColor] = [:]
    }

    /// Name of the layer paths go to when the PDF has no layers, or draws outside them
    static let plainLayer = "PDF"

    static func document(_ data: Data) -> CGPDFDocument? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGPDFDocument(provider)
    }

    static func displaySize(_ page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.mediaBox)
        let turned = page.rotationAngle % 180 != 0
        return turned ? CGSize(width: box.height, height: box.width) : box.size
    }

    private static func pageTransform(_ page: CGPDFPage) -> CGAffineTransform {
        page.getDrawingTransform(.mediaBox, rect: CGRect(origin: .zero, size: displaySize(page)), rotate: 0, preserveAspectRatio: true)
    }

    static func lines(_ page: CGPDFPage) -> PageLines {
        let collector = PDFPathCollector(ctm: pageTransform(page))
        let stream = CGPDFContentStreamCreateWithPage(page)
        collector.scan(stream)
        CGPDFContentStreamRelease(stream)
        var result = PageLines(polylines: collector.output, imageCount: collector.imageCount, size: displaySize(page))
        if let document = page.document {
            let layers = optionalContent(document)
            result.layerOrder = layers.order
            result.hiddenLayers = layers.hidden
        }
        result.layerColors = collector.layerColors
        return result
    }

    static func drawing(_ lines: PageLines, name: String, pageNumber: Int) -> CADDrawing {
        var entities: [CADDrawing.Entity] = []
        entities.reserveCapacity(lines.polylines.count)
        var used: [String] = []
        var usedSet = Set<String>()
        for path in lines.polylines {
            var points: [Vec2] = []
            for p in path.points {
                let v = Vec2(Double(p.x), Double(p.y))
                if let last = points.last, (last - v).length < 1e-6 { continue }
                points.append(v)
            }
            guard points.count >= 2 else { continue }
            let layer = path.layer ?? plainLayer
            if !usedSet.contains(layer) {
                usedSet.insert(layer)
                used.append(layer)
            }
            if points.count == 2, !path.closed {
                entities.append(.line(points[0], points[1], layer: layer))
            } else {
                entities.append(.polyline(points, closed: path.closed, layer: layer))
            }
        }
        // The PDF's own layer order first, then any layer it draws in without listing it
        var ids: [String] = lines.layerOrder.filter { usedSet.contains($0) }
        for id in used where !ids.contains(id) { ids.append(id) }
        if ids.isEmpty { ids = [plainLayer] }
        let layers: [CADDrawing.Layer] = ids.map { id in
            let aci: Int = lines.layerColors[id].map { CADDrawing.aci(nearest: $0) } ?? 7
            return CADDrawing.Layer(id: id, aci: aci, visible: !lines.hiddenLayers.contains(id))
        }
        var drawing = CADDrawing(name: name, source: .pdf, layers: layers, entities: entities)
        drawing.detail = tr("Page \(pageNumber)", "صفحة \(pageNumber)")
        return drawing
    }

    /// The layers listed in the document (optional content groups) and those it shows hidden
    static func optionalContent(_ document: CGPDFDocument) -> (order: [String], hidden: Set<String>) {
        guard let catalog = document.catalog else { return ([], []) }
        var properties: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "OCProperties", &properties), let properties else { return ([], []) }
        var order: [String] = []
        var groups: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(properties, "OCGs", &groups), let groups {
            for name in layerNames(groups) where !order.contains(name) { order.append(name) }
        }
        var hidden = Set<String>()
        var defaults: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(properties, "D", &defaults), let defaults {
            var off: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(defaults, "OFF", &off), let off { hidden.formUnion(layerNames(off)) }
            var base: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(defaults, "BaseState", &base), let base, String(cString: base) == "OFF" {
                var on: CGPDFArrayRef?
                let shown: Set<String> = CGPDFDictionaryGetArray(defaults, "ON", &on) ? Set(on.map(layerNames) ?? []) : []
                hidden.formUnion(Set(order).subtracting(shown))
            }
        }
        return (order, hidden)
    }

    private static func layerNames(_ array: CGPDFArrayRef) -> [String] {
        var out: [String] = []
        for i in 0..<CGPDFArrayGetCount(array) {
            var group: CGPDFDictionaryRef?
            if CGPDFArrayGetDictionary(array, i, &group), let group, let name = layerName(group) { out.append(name) }
        }
        return out
    }

    /// The name of a layer (OCG), or of the first layer a membership dictionary (OCMD) refers to
    static func layerName(_ dict: CGPDFDictionaryRef, depth: Int = 0) -> String? {
        var string: CGPDFStringRef?
        if CGPDFDictionaryGetString(dict, "Name", &string), let string, let text = CGPDFStringCopyTextString(string) {
            let name = (text as String).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        guard depth < 3 else { return nil }
        var member: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(dict, "OCGs", &member), let member { return layerName(member, depth: depth + 1) }
        var members: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dict, "OCGs", &members), let members {
            for i in 0..<CGPDFArrayGetCount(members) {
                var group: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(members, i, &group), let group, let name = layerName(group, depth: depth + 1) { return name }
            }
        }
        return nil
    }

    /// The page as a white-backed picture whose longest side is `maxSide` pixels, and the PDF points per pixel
    static func render(_ page: CGPDFPage, maxSide: CGFloat) -> (image: UIImage, pointsPerPixel: Double)? {
        let size = displaySize(page)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(maxSide / max(size.width, size.height), 6)
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let transform = pageTransform(page)
        let image = UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            let cg = context.cgContext
            cg.translateBy(x: 0, y: pixels.height)
            cg.scaleBy(x: scale, y: -scale)
            cg.concatenate(transform)
            cg.drawPDFPage(page)
        }
        return (image, Double(1 / scale))
    }
}

private func pathCollector(_ info: UnsafeMutableRawPointer?) -> PDFPathCollector? {
    guard let info else { return nil }
    return Unmanaged<PDFPathCollector>.fromOpaque(info).takeUnretainedValue()
}

/// As many numbers as are on the stack, up to `limit`, in the order they were written
private func popAllNumbers(_ scanner: CGPDFScannerRef, limit: Int) -> [CGFloat] {
    var values: [CGFloat] = []
    while values.count < limit {
        var value: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &value) else { break }
        values.insert(value, at: 0)
    }
    return values
}

/// A PDF colour given as grey, RGB or CMYK numbers
private func pdfColor(_ n: [CGFloat]) -> DrawingColor? {
    switch n.count {
    case 1: return DrawingColor(Double(n[0]), Double(n[0]), Double(n[0]))
    case 3: return DrawingColor(Double(n[0]), Double(n[1]), Double(n[2]))
    case 4:
        let k = Double(1 - n[3])
        return DrawingColor(Double(1 - n[0]) * k, Double(1 - n[1]) * k, Double(1 - n[2]) * k)
    default: return nil
    }
}

private func popNumbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
    var values = [CGFloat](repeating: 0, count: count)
    var k = count - 1
    while k >= 0 {
        var value: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &value) else { return nil }
        values[k] = value
        k -= 1
    }
    return values
}

/// Follows the path operators of a PDF content stream (and the forms it draws) and keeps every stroked or filled path,
/// with the layer it is drawn in (marked content `/OC … BDC … EMC`, or a form's own `/OC`)
final class PDFPathCollector {
    private struct GraphicsState {
        var ctm: CGAffineTransform
        var stroke: DrawingColor
        var fill: DrawingColor
    }

    private var ctm: CGAffineTransform
    private var stack: [GraphicsState] = []
    var strokeColor = DrawingColor(0, 0, 0)
    var fillColor = DrawingColor(0, 0, 0)
    /// Open marked-content sections: the layer each one draws in, or nil for other kinds of marks
    private var marks: [String?] = []
    /// The colour each layer is first drawn in
    private(set) var layerColors: [String: DrawingColor] = [:]
    private var current: [CGPoint] = []
    private var subpaths: [(points: [CGPoint], closed: Bool)] = []
    private(set) var output: [PDFPath] = []
    private var point = CGPoint.zero
    private var start = CGPoint.zero
    private(set) var imageCount = 0
    private var pointCount = 0
    private var depth = 0
    private let table: CGPDFOperatorTableRef?
    /// Most points kept from one page
    static let pointLimit = 800_000

    init(ctm: CGAffineTransform) {
        self.ctm = ctm
        table = Self.makeTable()
    }

    deinit {
        if let table { CGPDFOperatorTableRelease(table) }
    }

    func scan(_ stream: CGPDFContentStreamRef) {
        guard let table else { return }
        let info = Unmanaged.passUnretained(self).toOpaque()
        let scanner = CGPDFScannerCreate(stream, table, info)
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
    }

    private func device(_ p: CGPoint) -> CGPoint { p.applying(ctm) }

    func save() { stack.append(GraphicsState(ctm: ctm, stroke: strokeColor, fill: fillColor)) }

    func restore() {
        guard let last = stack.popLast() else { return }
        ctm = last.ctm
        strokeColor = last.stroke
        fillColor = last.fill
    }

    /// The layer of the innermost open layer section
    var currentLayer: String? {
        for mark in marks.reversed() {
            if let mark { return mark }
        }
        return nil
    }

    func beginMarked(_ layer: String?) { marks.append(layer) }

    func endMarked() {
        if !marks.isEmpty { marks.removeLast() }
    }

    /// A `/OC` mark's layer: its property list is named in the resources (`/Properties`) or written inline
    func layer(_ object: CGPDFObjectRef, stream: CGPDFContentStreamRef) -> String? {
        var dict: CGPDFDictionaryRef?
        if CGPDFObjectGetValue(object, .dictionary, &dict), let dict { return PDFDrawingReader.layerName(dict) }
        var name: UnsafePointer<CChar>?
        guard CGPDFObjectGetValue(object, .name, &name), let name,
              let resource = CGPDFContentStreamGetResource(stream, "Properties", name) else { return nil }
        var found: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(resource, .dictionary, &found), let found else { return nil }
        return PDFDrawingReader.layerName(found)
    }

    func concat(_ m: CGAffineTransform) { ctm = m.concatenating(ctm) }

    func moveTo(_ p: CGPoint) {
        flush()
        point = p
        start = p
        current = [device(p)]
    }

    func lineTo(_ p: CGPoint) {
        if current.isEmpty { current = [device(point)] }
        current.append(device(p))
        point = p
    }

    func curve(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) {
        if current.isEmpty { current = [device(point)] }
        let p0 = point
        for k in 1...8 {
            let t = CGFloat(k) / 8
            let mt = 1 - t
            let a = mt * mt * mt
            let b = 3 * mt * mt * t
            let c = 3 * mt * t * t
            let d = t * t * t
            let x1 = a * p0.x + b * c1.x
            let x2 = c * c2.x + d * p.x
            let y1 = a * p0.y + b * c1.y
            let y2 = c * c2.y + d * p.y
            current.append(device(CGPoint(x: x1 + x2, y: y1 + y2)))
        }
        point = p
    }

    func closePath() {
        if !current.isEmpty {
            subpaths.append((current, true))
            current = []
        }
        point = start
    }

    func rectangle(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        flush()
        let corners = [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)]
        subpaths.append((corners.map { device($0) }, true))
        point = CGPoint(x: x, y: y)
        start = point
    }

    func paint(stroked: Bool = true) {
        flush()
        let layer = currentLayer
        if let layer, layerColors[layer] == nil, !subpaths.isEmpty { layerColors[layer] = stroked ? strokeColor : fillColor }
        for path in subpaths where path.points.count >= 2 && pointCount < Self.pointLimit {
            output.append(PDFPath(points: path.points, closed: path.closed, layer: layer))
            pointCount += path.points.count
        }
        subpaths = []
    }

    func discard() {
        current = []
        subpaths = []
    }

    private func flush() {
        if current.count >= 2 { subpaths.append((current, false)) }
        current = []
    }

    /// A form (drawn with its own matrix and resources) or a picture (counted, to recognise scanned pages)
    func xobject(_ object: CGPDFObjectRef, parent: CGPDFContentStreamRef) {
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
        let kind = String(cString: subtype)
        if kind == "Image" {
            imageCount += 1
            return
        }
        guard kind == "Form", depth < 6 else { return }
        var matrix = CGAffineTransform.identity
        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dict, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 {
            var v = [CGFloat](repeating: 0, count: 6)
            for i in 0..<6 {
                var x: CGPDFReal = 0
                if CGPDFArrayGetNumber(array, i, &x) { v[i] = x }
            }
            matrix = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }
        var resources: CGPDFDictionaryRef?
        let ownResources: CGPDFDictionaryRef = CGPDFDictionaryGetDictionary(dict, "Resources", &resources) ? (resources ?? dict) : dict
        let content = CGPDFContentStreamCreateWithStream(stream, ownResources, parent)
        // A form can belong to a layer of its own
        var optional: CGPDFDictionaryRef?
        let formLayer: String? = CGPDFDictionaryGetDictionary(dict, "OC", &optional) ? optional.flatMap { PDFDrawingReader.layerName($0) } : nil
        let openMarks = marks.count
        beginMarked(formLayer)
        save()
        concat(matrix)
        depth += 1
        scan(content)
        depth -= 1
        restore()
        if marks.count > openMarks { marks.removeLast(marks.count - openMarks) }
        CGPDFContentStreamRelease(content)
    }

    private static func makeTable() -> CGPDFOperatorTableRef? {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in pathCollector(info)?.save() }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in pathCollector(info)?.restore() }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let n = popNumbers(scanner, 6) else { return }
            pathCollector(info)?.concat(CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]))
        }
        CGPDFOperatorTableSetCallback(table, "m") { scanner, info in
            guard let n = popNumbers(scanner, 2) else { return }
            pathCollector(info)?.moveTo(CGPoint(x: n[0], y: n[1]))
        }
        CGPDFOperatorTableSetCallback(table, "l") { scanner, info in
            guard let n = popNumbers(scanner, 2) else { return }
            pathCollector(info)?.lineTo(CGPoint(x: n[0], y: n[1]))
        }
        CGPDFOperatorTableSetCallback(table, "c") { scanner, info in
            guard let n = popNumbers(scanner, 6) else { return }
            pathCollector(info)?.curve(CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]), CGPoint(x: n[4], y: n[5]))
        }
        CGPDFOperatorTableSetCallback(table, "v") { scanner, info in
            guard let n = popNumbers(scanner, 4), let collector = pathCollector(info) else { return }
            collector.curve(collector.currentPoint, CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]))
        }
        CGPDFOperatorTableSetCallback(table, "y") { scanner, info in
            guard let n = popNumbers(scanner, 4) else { return }
            let end = CGPoint(x: n[2], y: n[3])
            pathCollector(info)?.curve(CGPoint(x: n[0], y: n[1]), end, end)
        }
        CGPDFOperatorTableSetCallback(table, "h") { _, info in pathCollector(info)?.closePath() }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
            guard let n = popNumbers(scanner, 4) else { return }
            pathCollector(info)?.rectangle(n[0], n[1], n[2], n[3])
        }
        CGPDFOperatorTableSetCallback(table, "S") { _, info in pathCollector(info)?.paint() }
        CGPDFOperatorTableSetCallback(table, "s") { _, info in
            pathCollector(info)?.closePath()
            pathCollector(info)?.paint()
        }
        CGPDFOperatorTableSetCallback(table, "f") { _, info in pathCollector(info)?.paint(stroked: false) }
        CGPDFOperatorTableSetCallback(table, "F") { _, info in pathCollector(info)?.paint(stroked: false) }
        CGPDFOperatorTableSetCallback(table, "f*") { _, info in pathCollector(info)?.paint(stroked: false) }
        CGPDFOperatorTableSetCallback(table, "B") { _, info in pathCollector(info)?.paint() }
        CGPDFOperatorTableSetCallback(table, "B*") { _, info in pathCollector(info)?.paint() }
        CGPDFOperatorTableSetCallback(table, "b") { _, info in
            pathCollector(info)?.closePath()
            pathCollector(info)?.paint()
        }
        CGPDFOperatorTableSetCallback(table, "b*") { _, info in
            pathCollector(info)?.closePath()
            pathCollector(info)?.paint()
        }
        CGPDFOperatorTableSetCallback(table, "n") { _, info in pathCollector(info)?.discard() }
        // Layers: marked content
        CGPDFOperatorTableSetCallback(table, "BMC") { scanner, info in
            var tag: UnsafePointer<CChar>?
            _ = CGPDFScannerPopName(scanner, &tag)
            pathCollector(info)?.beginMarked(nil)
        }
        CGPDFOperatorTableSetCallback(table, "BDC") { scanner, info in
            guard let collector = pathCollector(info) else { return }
            var layer: String?
            var object: CGPDFObjectRef?
            if CGPDFScannerPopObject(scanner, &object), let object {
                var tag: UnsafePointer<CChar>?
                if CGPDFScannerPopName(scanner, &tag), let tag, String(cString: tag) == "OC" {
                    layer = collector.layer(object, stream: CGPDFScannerGetContentStream(scanner))
                }
            }
            collector.beginMarked(layer)
        }
        CGPDFOperatorTableSetCallback(table, "EMC") { _, info in pathCollector(info)?.endMarked() }
        // Colours, to give each layer the colour it is drawn in
        for op in ["G", "RG", "K", "SC", "SCN"] {
            CGPDFOperatorTableSetCallback(table, op) { scanner, info in
                if let c = pdfColor(popAllNumbers(scanner, limit: 4)) { pathCollector(info)?.strokeColor = c }
            }
        }
        for op in ["g", "rg", "k", "sc", "scn"] {
            CGPDFOperatorTableSetCallback(table, op) { scanner, info in
                if let c = pdfColor(popAllNumbers(scanner, limit: 4)) { pathCollector(info)?.fillColor = c }
            }
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let collector = pathCollector(info) else { return }
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let stream = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(stream, "XObject", name) else { return }
            collector.xobject(object, parent: stream)
        }
        return table
    }

    var currentPoint: CGPoint { point }
}

// MARK: - Pictures

enum DrawingRaster {
    /// The picture upright (as the camera saw it), no larger than `maxSide` pixels
    static func upright(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return image }
        let ratio = min(1, maxSide / longest)
        if ratio == 1, image.imageOrientation == .up, image.cgImage != nil { return image }
        let target = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// One grey byte per pixel, top row first
    static func gray(_ image: UIImage) -> GrayImage? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width
        let h = cg.height
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 255, count: w * h)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.interpolationQuality = .high
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? GrayImage(width: w, height: h, pixels: pixels) : nil
    }
}
