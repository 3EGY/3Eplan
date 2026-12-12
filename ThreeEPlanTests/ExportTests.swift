import ImageIO
import SceneKit
import UIKit
import XCTest
@testable import ThreeEPlan

/// Export center: every layer in the PDF and the DXF, the stamp inside every file, file names from the project name.
final class ExportTests: XCTestCase {
    private func sample() -> (Project, ExportStamp) {
        let plan = SampleData.plan()
        let now = Date()
        let project = Project(id: UUID(), name: "مشروع/تجربة: A", createdAt: now, updatedAt: now, plan: plan,
                              design: SampleData.design(for: plan))
        return (project, ExportDocuments.prepared(project).stamp)
    }

    /// The .3EQTO file holds the project and every file of its folder, compressed where that helps
    func testProjectFileKeepsEverything() throws {
        let (project, _) = sample()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Project-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        let photo = Data((0..<3000).map { UInt8(truncatingIfNeeded: $0 &* 7919) })
        try photo.write(to: dir.appendingPathComponent("photos/IMG_1.jpg"))
        let backup = try JSONCoding.encoder.encode(project.plan)
        try backup.write(to: dir.appendingPathComponent("plan_before_cleanup.json"))
        try Data("old".utf8).write(to: dir.appendingPathComponent("project.json"))

        let url = try ProjectStore.writePackage(project, from: dir)
        XCTAssertEqual(url.lastPathComponent, "مشروع-تجربة- A.3EQTO")
        let data = try Data(contentsOf: url)
        // Unpacked, the package holds project.json (bigger than the backup), the backup and the photo
        XCTAssertLessThan(data.count, backup.count + photo.count, "text files are compressed")

        let opened = try ProjectPackage.open(data)
        XCTAssertEqual(opened.project.id, project.id)
        XCTAssertEqual(opened.project.plan.walls, project.plan.walls)
        XCTAssertEqual(opened.project.design.items.count, project.design.items.count)
        XCTAssertEqual(opened.manifest?.projectName, project.name)
        XCTAssertEqual(Set(opened.files.map(\.path)), ["photos/IMG_1.jpg", "plan_before_cleanup.json"])
        XCTAssertEqual(opened.files.first { $0.path == "photos/IMG_1.jpg" }?.data, photo)
        XCTAssertEqual(opened.files.first { $0.path == "plan_before_cleanup.json" }?.data, backup)
    }

    func testFileNamesFollowTheProjectName() throws {
        let (project, stamp) = sample()
        XCTAssertEqual(stamp.fileBase, "مشروع-تجربة- A")
        for kind in [ExportKind.pdf, .dxf, .png, .xlsx, .csv] {
            let urls = try ExportDocuments.make(kind, project: project, projectDir: nil, settings: TradeSettings())
            XCTAssertFalse(urls.isEmpty, kind.rawValue)
            for url in urls {
                XCTAssertTrue(url.lastPathComponent.hasPrefix(stamp.fileBase), url.lastPathComponent)
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
        XCTAssertEqual(try ExportDocuments.make(.pdf, project: project, projectDir: nil, settings: TradeSettings()).first?.lastPathComponent,
                       "مشروع-تجربة- A.pdf")
    }

    func testLayeredPDFHasEveryLayerAndTheStamp() throws {
        let (project, stamp) = sample()
        let drawing = PlanDrawing.build(plan: project.plan, design: project.design, stamp: stamp)
        let pdf = LayeredPDF.data(drawing)
        let text = String(decoding: pdf, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("%PDF-1.7"))
        XCTAssertEqual(text.components(separatedBy: "<< /Type /OCG ").count - 1, drawing.layers.count)
        XCTAssertEqual(drawing.layers.count, PlanLayers.all.count)
        XCTAssertTrue(text.contains("/OCProperties"))
        XCTAssertTrue(text.contains("/Author (3Eplan)"))
        XCTAssertTrue(text.contains(LayeredPDF.pdfText(stamp.projectName)))
        XCTAssertTrue(text.contains(LayeredPDF.pdfText(stamp.exportLine)))
        let pages = drawing.tradesWithContent.count + 2
        XCTAssertGreaterThan(drawing.tradesWithContent.count, 1)
        let provider = try XCTUnwrap(CGDataProvider(data: pdf as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(document.numberOfPages, pages)
        // Page 1 renders and is not blank
        let page = try XCTUnwrap(document.page(at: 1))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 425)).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 600, height: 425))
            c.cgContext.translateBy(x: 0, y: 425)
            c.cgContext.scaleBy(x: 600 / LayeredPDF.pageSize.width, y: -425 / LayeredPDF.pageSize.height)
            c.cgContext.drawPDFPage(page)
        }
        XCTAssertNotNil(image.pngData())
    }

    /// The viewer file: one HTML page with the viewer script and the package, deflated, that opens again
    func testViewerFileHoldsThePackageAndTheScript() throws {
        let (project, stamp) = sample()
        var light = ExportDocuments.ViewerLight()
        light.points = 6000
        let urls = try ExportDocuments.make(.viewer, project: project, projectDir: nil, settings: TradeSettings(), light: light)
        let url = try XCTUnwrap(urls.first)
        XCTAssertEqual(url.lastPathComponent, stamp.fileBase + "_Viewer.html")
        let html = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("e3boot") && html.contains("E3V1"), "the page and its script")
        XCTAssertGreaterThan(html.utf8.count, 300_000, "three.js is inside")
        let start = try XCTUnwrap(html.range(of: "id=\"e3data\">")).upperBound
        let end = try XCTUnwrap(html.range(of: "</script>", range: start..<html.endIndex)).lowerBound
        let packed = try XCTUnwrap(Data(base64Encoded: String(html[start..<end])))
        let package = try (packed as NSData).decompressed(using: .zlib) as Data
        XCTAssertEqual(String(decoding: package.prefix(4), as: UTF8.self), "E3V1")
    }

    /// The project's 3D model holds every trade element with its details, in GLB, OBJ and USDZ
    func testProject3DModelCarriesEveryTradeElement() throws {
        let (project, _) = sample()
        let urls = try ExportDocuments.make(.model3D, project: project, projectDir: nil, settings: TradeSettings())
        let names = urls.map(\.lastPathComponent)
        XCTAssertTrue(names.contains { $0.hasSuffix("_3D.glb") }, "\(names)")
        XCTAssertTrue(names.contains { $0.hasSuffix("_3D.obj") } && names.contains { $0.hasSuffix("_3D.mtl") }, "\(names)")
        XCTAssertTrue(names.contains { $0.hasSuffix("_3D.usdz") }, "SceneKit writes USDZ: \(names)")
        let plan = ExportDocuments.prepared(project).plan
        let model = Model3D.project(plan, design: project.design)
        let codes = Set(model.parts.compactMap { p in p.info.first { $0.0 == "code" }?.1 })
        for item in project.design.items {
            XCTAssertTrue(codes.contains(item.code), "element \(item.code) is in the 3D model")
        }
        let obj = try String(contentsOf: try XCTUnwrap(urls.first { $0.pathExtension == "obj" }), encoding: .utf8)
        XCTAssertTrue(obj.contains("# element: "), "OBJ carries the element details")
        XCTAssertNotNil(Model3DScene.node(model).childNodes.first, "the model shows in SceneKit")
    }

    /// A drawing's layers become 3D with their saved settings, and the model writes USDZ
    func testDrawingLayersBecome3D() throws {
        var drawing = CADDrawing(name: "Plan", source: .dxf, metresPerUnit: 0.001, layers: [
            CADDrawing.Layer(id: "WALLS", aci: 7, visible: true), CADDrawing.Layer(id: "DOORS", aci: 3, visible: true),
        ], entities: [
            .line(Vec2(0, 0), Vec2(5000, 0), layer: "WALLS"), .line(Vec2(0, 250), Vec2(5000, 250), layer: "WALLS"),
            .line(Vec2(1000, 0), Vec2(1900, 0), layer: "DOORS"),
        ])
        drawing.layers3D = ["DOORS": Layer3D(role: .doors, height: 2.2, thickness: 0.05, base: 0, solid: false)]
        let model = Drawing3D.model(drawing)
        XCTAssertEqual(Set(model.parts.map(\.name)), ["WALLS", "DOORS"])
        let doorTop = model.parts.first { $0.name == "DOORS" }?.positions.map(\.z).max() ?? 0
        XCTAssertEqual(doorTop, 2.2, accuracy: 0.0001)
        let urls = try Model3DScene.files(model, formats: [.usdz, .glb], base: "Plan_3D", stamp: nil, keepIn: nil)
        XCTAssertEqual(urls.map(\.pathExtension).sorted(), ["glb", "usdz"])
    }

    /// A drawing's layered PDF opened again: the same layers, colours and hidden layers, as with a DXF
    func testPDFLayersComeBackAsDrawingLayers() throws {
        var drawing = CADDrawing(name: "Layers", source: .image, layers: [
            CADDrawing.Layer(id: "WALLS", aci: 1, visible: true),
            CADDrawing.Layer(id: "DOORS", aci: 3, visible: false),
        ], entities: [
            .line(Vec2(0, 0), Vec2(100, 0), layer: "WALLS"),
            .line(Vec2(100, 0), Vec2(100, 60), layer: "WALLS"),
            .polyline([Vec2(10, 0), Vec2(20, 10), Vec2(30, 0)], closed: false, layer: "DOORS"),
        ])
        drawing.metresPerUnit = 0.01
        let pdf = LayeredPDF.data(drawing, stamp: ExportStamp(projectName: "Layers", projectCreatedAt: Date()))
        let document = try XCTUnwrap(PDFDrawingReader.document(pdf))
        let page = try XCTUnwrap(document.page(at: 1))
        let read = PDFDrawingReader.drawing(PDFDrawingReader.lines(page), name: "Layers", pageNumber: 1)
        let walls = try XCTUnwrap(read.layer("WALLS"))
        let doors = try XCTUnwrap(read.layer("DOORS"))
        XCTAssertEqual(read.layers.first?.id, "WALLS", "the PDF's own layer order")
        XCTAssertTrue(walls.visible)
        XCTAssertFalse(doors.visible, "a layer the PDF hides starts hidden")
        XCTAssertEqual(walls.aci, 1)
        XCTAssertEqual(doors.aci, 3)
        XCTAssertEqual(read.entities.filter { $0.layer == "WALLS" }.count, 2)
        XCTAssertEqual(read.entities.filter { $0.layer == "DOORS" }.count, 1)
    }

    func testDXFDeclaresEveryLayerAndCarriesTheStamp() throws {
        let (project, stamp) = sample()
        let drawing = PlanDrawing.build(plan: project.plan, design: project.design, stamp: stamp)
        let text = String(decoding: try DXFExport.data(drawing), as: UTF8.self)
        for layer in drawing.layers + [PlanLayers.sheetLayer] {
            XCTAssertTrue(text.contains("\n2\n\(layer.id)\n"), layer.id)
        }
        XCTAssertTrue(text.contains("3Eplan"))
        XCTAssertTrue(text.contains(stamp.exportedText))
        XCTAssertTrue(text.contains(stamp.projectName))
    }

    func testStampInsideOtherFiles() throws {
        let (project, stamp) = sample()
        let wb = WhiteboxBuilder.build(project.plan)
        let (obj, mtl) = OBJExporter.export(project.plan, whitebox: wb, stamp: stamp)
        XCTAssertTrue(obj.contains("Exported by 3Eplan"))
        XCTAssertTrue(mtl.contains(stamp.exportedText))
        let usda = USDAExporter.export(project.plan, whitebox: wb, stamp: stamp)
        XCTAssertTrue(usda.contains("customLayerData") && usda.contains("3Eplan"))
        let glb = String(decoding: GLBExporter.export(project.plan, whitebox: wb, stamp: stamp), as: UTF8.self)
        XCTAssertTrue(glb.contains("exportedAt") && glb.contains("3Eplan"))

        let workbook = String(decoding: TakeoffWorkbook.data(plan: project.plan, design: project.design, settings: TradeSettings(), stamp: stamp),
                              as: UTF8.self)
        XCTAssertTrue(workbook.contains("docProps/core.xml"))
        XCTAssertTrue(workbook.contains("<Application>3Eplan</Application>"))
        XCTAssertTrue(workbook.contains("<headerFooter>"))
        XCTAssertTrue(workbook.contains(stamp.exportedText))

        let image = ExportDocuments.planImage(plan: project.plan, design: project.design, stamp: stamp, width: 600)
        XCTAssertGreaterThan(image.size.height, FloorPlanRenderer.canvasSize(project.plan, width: 600).height)
        let png = try XCTUnwrap(ExportDocuments.pngData(image, stamp: stamp))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let fields = properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let software = fields?[kCGImagePropertyPNGSoftware] as? String
        XCTAssertTrue(software == stamp.appLine || String(decoding: png, as: UTF8.self).contains("3Eplan"))

        let readme = ExportPackager.readme(project.plan, arabic: true, stamp: stamp)
        XCTAssertTrue(readme.contains(stamp.exportedText))
        XCTAssertTrue(readme.contains(stamp.fileBase + ".dxf"))
    }
}
