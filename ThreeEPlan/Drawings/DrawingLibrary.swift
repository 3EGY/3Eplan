import Foundation
import UIKit

/// A drawing in the list: enough to show it without reading all its lines
struct DrawingItem: Identifiable, Hashable, Codable {
    var id: UUID
    var name: String
    var source: CADDrawing.Source
    var lineCount: Int
    var layerCount: Int
    var scaleText: String
    var detail: String?
    var updatedAt: Date
    /// Folder name inside Drawings/
    var folderName: String = ""

    var folder: URL { DrawingLibrary.root.appendingPathComponent(folderName, isDirectory: true) }

    init(_ drawing: CADDrawing, folderName: String) {
        id = drawing.id
        name = drawing.name
        source = drawing.source
        lineCount = drawing.lineCount
        layerCount = drawing.layers.count
        scaleText = drawing.scaleText
        detail = drawing.detail
        updatedAt = drawing.updatedAt
        self.folderName = folderName
    }
}

/// Drawings live in the app's folder in Files: Drawings/<name>/ holds drawing.json (the lines), the file it was
/// opened from, and for photos and scanned pages the picture under the lines.
enum DrawingLibrary {
    static let drawingFile = "drawing.json"
    static let summaryFile = "summary.json"
    static let underlayFile = "underlay.jpg"

    static var root: URL { AppFolders.drawings }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func list() -> [DrawingItem] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var items: [DrawingItem] = []
        for folder in folders {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(summaryFile)),
               var item = try? decoder.decode(DrawingItem.self, from: data) {
                item.folderName = folder.lastPathComponent
                items.append(item)
            } else if let drawing = load(folder) {
                let item = DrawingItem(drawing, folderName: folder.lastPathComponent)
                try? encoder.encode(item).write(to: folder.appendingPathComponent(summaryFile), options: .atomic)
                items.append(item)
            }
        }
        return items.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func load(_ folder: URL) -> CADDrawing? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(drawingFile)) else { return nil }
        return try? decoder.decode(CADDrawing.self, from: data)
    }

    /// Saves a new drawing in a folder named after it, with the files that go with it (name → content)
    static func create(_ drawing: CADDrawing, files: [String: Data]) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let taken = Set((try? fm.contentsOfDirectory(atPath: root.path)) ?? [])
        let folder = root.appendingPathComponent(FileNaming.unique(ExportStamp.fileBase(drawing.name), taken: taken), isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        try save(drawing, in: folder)
        return folder
    }

    static func save(_ drawing: CADDrawing, in folder: URL) throws {
        try encoder.encode(drawing).write(to: folder.appendingPathComponent(drawingFile), options: .atomic)
        let item = DrawingItem(drawing, folderName: folder.lastPathComponent)
        try encoder.encode(item).write(to: folder.appendingPathComponent(summaryFile), options: .atomic)
    }

    static func delete(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Renames the drawing and its folder; returns the folder as it is now
    static func rename(_ drawing: inout CADDrawing, to name: String, folder: URL) -> URL {
        drawing.name = name
        drawing.updatedAt = Date()
        let fm = FileManager.default
        let others = Set(((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0 != folder.lastPathComponent })
        let wanted = FileNaming.unique(ExportStamp.fileBase(name), taken: others)
        var current = folder
        if wanted != folder.lastPathComponent {
            let target = root.appendingPathComponent(wanted, isDirectory: true)
            if (try? fm.moveItem(at: folder, to: target)) != nil { current = target }
        }
        try? save(drawing, in: current)
        return current
    }

    static func underlay(_ drawing: CADDrawing, folder: URL) -> UIImage? {
        guard let file = drawing.underlayFile else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(file).path)
    }
}

// MARK: - Export

/// A drawing exported as DXF (AutoCAD), PDF or PNG. Each file carries the stamp and a copy is kept in
/// Exports/<drawing>/ in the app's folder.
enum DrawingExport {
    enum Kind: String, CaseIterable, Identifiable {
        case dxf, pdf, png
        var id: String { rawValue }
    }

    static func make(_ kind: Kind, drawing: CADDrawing, underlay: UIImage?) throws -> URL {
        let stamp = DrawingDXF.stamp(for: drawing)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Drawing-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url: URL
        switch kind {
        case .dxf:
            url = dir.appendingPathComponent(stamp.fileName("dxf"))
            try DrawingDXF.data(drawing, stamp: stamp).write(to: url, options: .atomic)
        case .pdf:
            url = dir.appendingPathComponent(stamp.fileName("pdf"))
            // Layered, like the DXF: each drawing layer can be shown or hidden in the PDF reader
            try LayeredPDF.data(drawing, stamp: stamp).write(to: url, options: .atomic)
        case .png:
            url = dir.appendingPathComponent(stamp.fileName("png"))
            guard let data = ExportDocuments.pngData(image(drawing, stamp: stamp, underlay: underlay), stamp: stamp) else {
                throw ExportDocuments.ExportError.nothingToExport
            }
            try data.write(to: url, options: .atomic)
        }
        return AppFolders.keep([url], projectName: drawing.name).first ?? url
    }

    /// One page (A3, turned to suit the drawing), the drawing fitted inside, and the stamp underneath
    static func pdf(_ drawing: CADDrawing, stamp: ExportStamp) -> Data {
        let b = drawing.bounds ?? (Vec2(0, 0), Vec2(1, 1))
        let wide = (b.max.x - b.min.x) >= (b.max.y - b.min.y)
        let page = wide ? CGRect(x: 0, y: 0, width: 1190.55, height: 841.89) : CGRect(x: 0, y: 0, width: 841.89, height: 1190.55)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: drawing.name,
            kCGPDFContextCreator as String: stamp.appLine,
            kCGPDFContextAuthor as String: ExportStamp.appName,
            kCGPDFContextSubject as String: stamp.line,
        ]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            context.beginPage()
            let area = page.insetBy(dx: 36, dy: 36)
            let drawingArea = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - 34)
            let scale = draw(drawing, in: context.cgContext, rect: drawingArea, underlay: nil)
            var footer = stamp.line
            if let m = drawing.metresPerUnit, scale > 0 {
                let paper = 1 / (scale / m * 0.0254 / 72)
                footer += "   ·   " + tr("Scale on this page ≈ 1:", "المقياس على هذه الصفحة ≈ 1:") + String(Int(paper.rounded()))
            }
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray]
            (footer as NSString).draw(at: CGPoint(x: area.minX, y: area.maxY - 14), withAttributes: attributes)
        }
    }

    static func image(_ drawing: CADDrawing, stamp: ExportStamp, underlay: UIImage?, width: CGFloat = 3000) -> UIImage {
        let b = drawing.bounds ?? (Vec2(0, 0), Vec2(1, 1))
        let w = max(b.max.x - b.min.x, 1e-9)
        let h = max(b.max.y - b.min.y, 1e-9)
        let margin: CGFloat = 60
        let band: CGFloat = 70
        let height = (width - 2 * margin) * CGFloat(h / w) + 2 * margin + band
        let size = CGSize(width: width, height: min(height, 12_000))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let rect = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: size.height - 2 * margin - band)
            _ = draw(drawing, in: context.cgContext, rect: rect, underlay: underlay)
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.darkGray]
            (stamp.line as NSString).draw(at: CGPoint(x: margin, y: size.height - band), withAttributes: attributes)
        }
    }

    /// Draws the visible layers fitted into `rect` (UIKit coordinates); returns page points per drawing unit
    @discardableResult
    static func draw(_ drawing: CADDrawing, in ctx: CGContext, rect: CGRect, underlay: UIImage?) -> Double {
        guard let b = drawing.bounds else { return 0 }
        let w = max(b.max.x - b.min.x, 1e-9)
        let h = max(b.max.y - b.min.y, 1e-9)
        let s = min(Double(rect.width) / w, Double(rect.height) / h)
        let ox = Double(rect.minX) + (Double(rect.width) - w * s) / 2 - b.min.x * s
        let oy = Double(rect.minY) + (Double(rect.height) - h * s) / 2 + b.max.y * s
        func page(_ p: Vec2) -> CGPoint { CGPoint(x: ox + p.x * s, y: oy - p.y * s) }

        if let underlay, let r = drawing.underlayRect, r.count == 4 {
            let topLeft = page(Vec2(r[0], r[1] + r[3]))
            underlay.draw(in: CGRect(x: topLeft.x, y: topLeft.y, width: CGFloat(r[2] * s), height: CGFloat(r[3] * s)),
                          blendMode: .normal, alpha: 0.35)
        }
        let visible = drawing.visibleLayerIds
        var colors: [String: CGColor] = [:]
        for layer in drawing.layers {
            let c = CADDrawing.color(aci: layer.aci)
            colors[layer.id] = UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1).cgColor
        }
        ctx.setLineWidth(0.6)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for layer in drawing.layers where layer.visible {
            let path = CGMutablePath()
            for e in drawing.entities where e.layer == layer.id && e.kind != .text {
                let points: [Vec2] = (e.kind == .arc || e.kind == .circle) ? e.arcPoints() : e.vertices
                guard points.count >= 2 else { continue }
                path.addLines(between: points.map(page))
                if e.closed == true { path.closeSubpath() }
            }
            ctx.setStrokeColor(colors[layer.id] ?? UIColor.black.cgColor)
            ctx.addPath(path)
            ctx.strokePath()
        }
        for e in drawing.entities where e.kind == .text && visible.contains(e.layer) {
            guard let value = e.text, let at = e.vertices.first else { continue }
            let size = CGFloat(e.textHeight * s)
            guard size >= 1.5 else { continue }
            let color = colors[e.layer].map { UIColor(cgColor: $0) } ?? .black
            let font = UIFont.systemFont(ofSize: size)
            let p = page(at)
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: CGFloat(-e.textRotation * Double.pi / 180))
            (value as NSString).draw(at: CGPoint(x: 0, y: -font.ascender), withAttributes: [.font: font, .foregroundColor: color])
            ctx.restoreGState()
        }
        return s
    }
}
