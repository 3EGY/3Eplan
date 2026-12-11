import ImageIO
import UIKit

/// What the export center can make. Every file is named after the project as saved and carries the stamp
/// (3Eplan, project, created and exported date and time).
enum ExportKind: String, CaseIterable, Identifiable {
    case pdf, dxf, png, xlsx, csv, package
    /// The building with every trade element and route, as GLB, OBJ and USDZ
    case model3D
    /// The whole project in one .3EQTO file, to open on another phone
    case project
    /// The project in one HTML file to look at: the plan by its layers, the lit model and its switches
    case viewer
    var id: String { rawValue }
}

enum ExportDocuments {
    enum ExportError: LocalizedError {
        case nothingToExport, viewerMissing
        var errorDescription: String? {
            switch self {
            case .nothingToExport: return tr("There is nothing to export yet", "لا يوجد ما يُصدَّر بعد")
            case .viewerMissing: return tr("This build of the app has no viewer script", "هذه النسخة من التطبيق لا تحتوي على سكربت العارض")
            }
        }
    }

    /// What the viewer file needs besides the project: the lighting library, the switches as they were left, how many
    /// points to light, and where to tell how far the work has got
    struct ViewerLight {
        var photometry: [String: Photometry] = [:]
        var state = LightingState()
        var points = 80_000
        var progress: ((Double) -> Void)?
    }

    /// The viewer's page script, built from the web site into the app's resources
    static var viewerScript: String? {
        Bundle.main.url(forResource: "viewer", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The plan as exported (carrying the saved project name) and the stamp for this export
    static func prepared(_ project: Project, at date: Date = Date()) -> (plan: FloorPlanData, stamp: ExportStamp) {
        var plan = project.plan
        plan.meta.projectName = project.name
        return (plan, ExportStamp(projectName: project.name, projectCreatedAt: project.createdAt, exportedAt: date))
    }

    /// Makes the file(s) of one kind in a fresh folder and returns them for sharing. The export center then keeps a copy
    /// in the app's folder in Files (Exports/<project>/); the project file is written straight there.
    static func make(_ kind: ExportKind, project: Project, projectDir: URL?, settings: TradeSettings, light: ViewerLight = ViewerLight()) throws -> [URL] {
        if kind == .package {
            return [try ExportPackager.makePackage(project: project, projectDir: projectDir, settings: settings)]
        }
        let (plan, stamp) = prepared(project)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Export-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func write(_ data: Data, _ name: String) throws -> [URL] {
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return [url]
        }
        switch kind {
        case .pdf:
            return try write(LayeredPDF.data(PlanDrawing.build(plan: plan, design: project.design, stamp: stamp)), stamp.fileName("pdf"))
        case .dxf:
            return try write(try DXFExport.data(PlanDrawing.build(plan: plan, design: project.design, stamp: stamp)), stamp.fileName("dxf"))
        case .png:
            guard let data = pngData(planImage(plan: plan, design: project.design, stamp: stamp), stamp: stamp) else {
                throw ExportError.nothingToExport
            }
            return try write(data, stamp.fileName("png"))
        case .xlsx:
            return [try TradeExport.workbook(plan: plan, design: project.design, settings: settings, stamp: stamp, in: dir)]
        case .csv:
            let urls = try TradeExport.writeLists(plan: plan, design: project.design, stamp: stamp, to: dir)
            if urls.isEmpty { throw ExportError.nothingToExport }
            return urls
        case .package:
            return []
        case .model3D:
            let model = Model3D.project(plan, design: project.design, stamp: stamp)
            return try Model3DScene.files(model, formats: Model3DScene.Format.allCases, base: stamp.fileBase + "_3D",
                                          stamp: stamp, keepIn: nil)
        case .project:
            guard let projectDir else { throw ExportError.nothingToExport }
            return [try ProjectStore.writePackage(project, from: projectDir)]
        case .viewer:
            return try write(try viewerPage(project: project, plan: plan, stamp: stamp, light: light), ProjectViewer.fileName(stamp))
        }
    }

    /// The project viewer: the light is worked out here, deflated with the rest of the package and written into the page
    /// with its script
    static func viewerPage(project: Project, plan: FloorPlanData, stamp: ExportStamp, light: ViewerLight) throws -> Data {
        guard let script = viewerScript else { throw ExportError.viewerMissing }
        let job = ProjectViewer.Job(plan: plan, design: project.design, photometry: light.photometry, points: light.points)
        var told = Date.distantPast
        while !job.isDone {
            let p = job.step(seconds: 0.25)
            if Date().timeIntervalSince(told) > 0.2 {
                light.progress?(p)
                told = Date()
            }
        }
        light.progress?(1)
        let package = ProjectViewer.package(job, plan: plan, design: project.design, stamp: stamp, state: light.state)
        let packed = try (package as NSData).compressed(using: .zlib) as Data
        let page = ProjectViewer.page(title: project.name + " – 3Eplan", script: script, packed: packed.base64EncodedString())
        return Data(page.utf8)
    }

    /// Dimensioned plan with the elements of every trade, and the stamp band underneath
    static func planImage(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp, width: CGFloat = 3000) -> UIImage {
        let size = FloorPlanRenderer.canvasSize(plan, width: width)
        let band = (width * 0.04).rounded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: size.width, height: size.height + band), format: format).image { c in
            let layout = PlanLayout(plan: plan, rect: CGRect(origin: .zero, size: size))
            FloorPlanRenderer.draw(plan, in: c.cgContext, layout: layout, highlightRoomId: nil)
            if !design.finishes.isEmpty { TradeDrawing.drawFinishes(plan: plan, design: design, layout: layout, ctx: c.cgContext) }
            TradeDrawing.overlay(design, plan: plan, layout: layout, ctx: c.cgContext, focus: nil, layers: Set(SystemLayer.allCases))
            FloorPlanRenderer.drawStamp(stamp, in: CGRect(x: 0, y: size.height, width: size.width, height: band), ctx: c.cgContext)
        }
    }

    /// PNG with the stamp written into the file's own fields (software, title, description, author)
    static func pngData(_ image: UIImage?, stamp: ExportStamp) -> Data? {
        guard let image else { return nil }
        guard let cg = image.cgImage else { return image.pngData() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return image.pngData() }
        let png: [CFString: Any] = [
            kCGImagePropertyPNGSoftware: stamp.appLine,
            kCGImagePropertyPNGTitle: stamp.projectName,
            kCGImagePropertyPNGDescription: stamp.line,
            kCGImagePropertyPNGAuthor: ExportStamp.appName,
        ]
        CGImageDestinationAddImage(destination, cg, [kCGImagePropertyPNGDictionary: png] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return image.pngData() }
        return data as Data
    }
}
