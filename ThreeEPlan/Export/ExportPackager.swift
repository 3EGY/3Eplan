import Foundation
import UIKit

/// The full package, named after the project as saved: layered PDF, DXF, PNG and takeoff workbook named "<project>.ext",
/// the trade lists, and the AI material (whitebox OBJ/USDA/GLB, scene.json, photos, Blender script and guide), zipped.
/// Every file carries the stamp: 3Eplan, the project, and the creation and export date and time.
enum ExportPackager {
    enum PackError: LocalizedError {
        case zipFailed
        var errorDescription: String? { String(localized: "Couldn’t compress the export package") }
    }

    static func makePackage(project: Project, projectDir: URL?, settings: TradeSettings = SettingsStore.current) throws -> URL {
        let fm = FileManager.default
        let prepared = ExportDocuments.prepared(project)
        let stamp = prepared.stamp
        let fullPlan = prepared.plan
        var plan = prepared.plan
        plan.fixtures = []
        let base = fm.temporaryDirectory.appendingPathComponent("Export-" + UUID().uuidString, isDirectory: true)
        let dir = base.appendingPathComponent(stamp.fileBase, isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

        // Documents named after the project: every layer in the PDF and the DXF
        let drawing = PlanDrawing.build(plan: plan, design: project.design, stamp: stamp)
        try LayeredPDF.data(drawing).write(to: url(stamp.fileName("pdf")))
        try DXFExport.data(drawing).write(to: url(stamp.fileName("dxf")))
        try ExportDocuments.pngData(ExportDocuments.planImage(plan: plan, design: project.design, stamp: stamp), stamp: stamp)?
            .write(to: url(stamp.fileName("png")))
        _ = try TradeExport.workbook(plan: plan, design: project.design, settings: settings, stamp: stamp, in: dir)
        if !project.design.isEmpty {
            try TradeExport.writeData(plan: plan, design: project.design, stamp: stamp, to: dir)
        }

        // 3D and AI material: fixed names, because the Blender script and the guide refer to them
        let wb = WhiteboxBuilder.build(plan)
        let (obj, mtl) = OBJExporter.export(plan, whitebox: wb, stamp: stamp)
        try obj.write(to: url("whitebox.obj"), atomically: true, encoding: .utf8)
        try mtl.write(to: url("whitebox.mtl"), atomically: true, encoding: .utf8)
        try GLBExporter.export(plan, whitebox: wb, stamp: stamp).write(to: url("whitebox.glb"))
        try USDAExporter.export(plan, whitebox: wb, stamp: stamp).write(to: url("whitebox.usda"), atomically: true, encoding: .utf8)
        try stamp.json(plan).write(to: url("scene.json"))

        // The full model: the building with its scanned fixtures and every trade element and route, with their details
        let full = Model3D.project(fullPlan, design: project.design, stamp: stamp)
        try full.glb(stamp: stamp).write(to: url(stamp.fileBase + "_3D.glb"))
        let fullOBJ = full.obj(materialFile: stamp.fileBase + "_3D.mtl", stamp: stamp)
        try fullOBJ.obj.write(to: url(stamp.fileBase + "_3D.obj"), atomically: true, encoding: .utf8)
        try fullOBJ.mtl.write(to: url(stamp.fileBase + "_3D.mtl"), atomically: true, encoding: .utf8)

        if let projectDir {
            for rel in plan.annotations.flatMap(\.photos) + plan.sitePhotos.map(\.path) {
                let src = projectDir.appendingPathComponent(rel)
                let dst = dir.appendingPathComponent(rel)
                if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }

        // AI image material: for each viewpoint, a set of “site photo / empty-room whitebox image / depth map”.
        // The renders carry the stamp in their PNG fields only, so the images stay clean for image tools.
        let aiDir = dir.appendingPathComponent("ai_images", isDirectory: true)
        try fm.createDirectory(at: aiDir, withIntermediateDirectories: true)
        for shot in AIImageRenderer.shots(for: plan) {
            if let photo = shot.photo, let projectDir {
                let src = projectDir.appendingPathComponent(photo)
                if fm.fileExists(atPath: src.path) {
                    try? fm.copyItem(at: src, to: aiDir.appendingPathComponent("\(shot.id)_photo.jpg"))
                }
            }
            try ExportDocuments.pngData(AIImageRenderer.render(plan, shot: shot, depth: false), stamp: stamp)?
                .write(to: aiDir.appendingPathComponent("\(shot.id)_whitebox.png"))
            try ExportDocuments.pngData(AIImageRenderer.render(plan, shot: shot, depth: true), stamp: stamp)?
                .write(to: aiDir.appendingPathComponent("\(shot.id)_depth.png"))
        }

        if let projectDir {
            let original = projectDir.appendingPathComponent("roomplan_original.usdz")
            if fm.fileExists(atPath: original.path) {
                try? fm.copyItem(at: original, to: url("roomplan_original.usdz"))
            }
        }

        if let py = Bundle.main.url(forResource: "build_whitebox", withExtension: "py"),
           let script = try? String(contentsOf: py, encoding: .utf8) {
            let header = stamp.commentLines.map { "# " + $0 }.joined(separator: "\n")
            try (header + "\n" + script).write(to: url("build_whitebox.py"), atomically: true, encoding: .utf8)
        }
        try readme(plan, stamp: stamp).write(to: url("AI_README.md"), atomically: true, encoding: .utf8)

        return try zip(dir, name: stamp.fileBase)
    }

    private static func zip(_ dir: URL, name: String) throws -> URL {
        let dest = dir.deletingLastPathComponent().appendingPathComponent("\(name).zip")
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: [.forUploading], error: &coordError) { tmp in
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: tmp, to: dest)
            } catch {
                copyError = error
            }
        }
        if let e = coordError { throw e }
        if let e = copyError { throw e }
        guard FileManager.default.fileExists(atPath: dest.path) else { throw PackError.zipFailed }
        return dest
    }

    /// Guide for the AI: Arabic template when the UI is Arabic, English otherwise.
    static func readme(_ plan: FloorPlanData, arabic: Bool = L10n.isArabic, stamp: ExportStamp? = nil) -> String {
        struct Words {
            var tableHeader, noText, photosLabel, noteLabel, measureLabel, noNotes, scanned, measured, noMeasured: String
        }
        let w = arabic
            ? Words(tableHeader: "| معرّف الغرفة | الاسم | المساحة م² | ارتفاع السقف مم | الجدران |", noText: "(بدون نص)", photosLabel: " الصور: ",
                    noteLabel: "ملاحظة", measureLabel: "القياس", noNotes: "- (لا توجد ملاحظات)", scanned: "بالمسح", measured: "فعلي",
                    noMeasured: "- (لا توجد قياسات فعلية)")
            : Words(tableHeader: "| Room id | Name | Area m² | Height mm | Walls |", noText: "(no text)", photosLabel: " Photos: ",
                    noteLabel: "Note", measureLabel: "Measurement", noNotes: "- (no annotations)", scanned: "scanned",
                    measured: "measured", noMeasured: "- (no tape-measured values)")

        var rows = w.tableHeader + "\n|---|---|---|---|---|\n"
        for r in plan.rooms {
            let walls = plan.walls.filter { $0.roomIds.contains(r.id) }.map(\.id).joined(separator: ", ")
            rows += "| \(r.id) | \(r.name) | \(Fmt.area(r.area)) | \(Fmt.mm(r.height)) | \(walls) |\n"
        }

        var notes = ""
        for a in plan.annotations.sorted(by: { $0.number < $1.number }) {
            let pos = "(\(Fmt.mm(a.position.x)), \(Fmt.mm(a.position.y)), \(Fmt.mm(a.position.z)))"
            switch a.kind {
            case .note:
                let photos = a.photos.isEmpty ? "" : w.photosLabel + a.photos.joined(separator: ", ")
                notes += "- \(w.noteLabel) \(a.number) @ \(pos) mm: \(a.text.isEmpty ? w.noText : a.text)\(photos)\n"
            case .measurement:
                notes += "- \(w.measureLabel) \(a.number): \(Fmt.mm(a.distance ?? 0)) mm \(a.text)\n"
            }
        }
        if notes.isEmpty { notes = w.noNotes + "\n" }

        let measured = plan.walls.filter { $0.measuredLength != nil }
            .map { "- \($0.id): \(w.scanned) \(Fmt.mm($0.length)) mm, \(w.measured) \(Fmt.mm($0.measuredLength!)) mm" }
            .joined(separator: "\n")

        let template: String
        if let url = Bundle.main.url(forResource: arabic ? "AI_README_ar" : "AI_README_en", withExtension: "md"),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            template = s
        } else {
            template = "# {{PROJECT_NAME}}\n\n{{ROOM_TABLE}}\n\n{{ANNOTATIONS}}\n"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let stamp = stamp ?? ExportStamp(plan: plan)
        var lines = template.components(separatedBy: "\n")
        lines.insert(contentsOf: ["", "> " + stamp.exportLine + " · " + stamp.createdLine], at: min(1, lines.count))
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: "{{FILE_BASE}}", with: stamp.fileBase)
            .replacingOccurrences(of: "{{PROJECT_NAME}}", with: plan.meta.projectName)
            .replacingOccurrences(of: "{{DATE}}", with: df.string(from: plan.meta.createdAt))
            .replacingOccurrences(of: "{{TOTAL_AREA}}", with: Fmt.area(plan.totalArea))
            .replacingOccurrences(of: "{{ROOM_COUNT}}", with: "\(plan.rooms.count)")
            .replacingOccurrences(of: "{{ROOM_TABLE}}", with: rows)
            .replacingOccurrences(of: "{{ANNOTATIONS}}", with: notes)
            .replacingOccurrences(of: "{{MEASURED}}", with: measured.isEmpty ? w.noMeasured : measured)
    }
}
