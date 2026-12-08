import Foundation
import UIKit

/// Export package for AI: whitebox OBJ/USDA, dimensioned plan, scene.json, photos, Blender rebuild script and AI guide, zipped
enum ExportPackager {
    enum PackError: LocalizedError {
        case zipFailed
        var errorDescription: String? { String(localized: "Couldn’t compress the export package") }
    }

    static func makePackage(project: Project, projectDir: URL) throws -> URL {
        let fm = FileManager.default
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        let folderName = "\(safeName(project.name))_\(df.string(from: Date()))"
        let base = fm.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? fm.removeItem(at: base)
        let dir = base.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)

        var plan = project.plan
        plan.meta.projectName = project.name
        plan.fixtures = []
        let wb = WhiteboxBuilder.build(plan)

        let (obj, mtl) = OBJExporter.export(plan, whitebox: wb)
        try obj.write(to: dir.appendingPathComponent("whitebox.obj"), atomically: true, encoding: .utf8)
        try mtl.write(to: dir.appendingPathComponent("whitebox.mtl"), atomically: true, encoding: .utf8)
        try GLBExporter.export(plan, whitebox: wb).write(to: dir.appendingPathComponent("whitebox.glb"))
        try USDAExporter.export(plan, whitebox: wb).write(to: dir.appendingPathComponent("whitebox.usda"), atomically: true, encoding: .utf8)
        try JSONCoding.encoder.encode(plan).write(to: dir.appendingPathComponent("scene.json"))
        try FloorPlanRenderer.image(plan, width: 3000).pngData()?.write(to: dir.appendingPathComponent("floorplan.png"))
        try FloorPlanRenderer.pdfData(plan).write(to: dir.appendingPathComponent("floorplan.pdf"))

        if !project.design.isEmpty {
            try TradeExport.write(plan: plan, design: project.design, settings: SettingsStore.current,
                                  to: dir.appendingPathComponent("trades", isDirectory: true))
        }

        for rel in plan.annotations.flatMap(\.photos) + plan.sitePhotos.map(\.path) {
            let src = projectDir.appendingPathComponent(rel)
            let dst = dir.appendingPathComponent(rel)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                try? fm.copyItem(at: src, to: dst)
            }
        }

        // AI image material: for each viewpoint, a set of “site photo / empty-room whitebox image / depth map”
        let aiDir = dir.appendingPathComponent("ai_images", isDirectory: true)
        try fm.createDirectory(at: aiDir, withIntermediateDirectories: true)
        for shot in AIImageRenderer.shots(for: plan) {
            if let photo = shot.photo {
                let src = projectDir.appendingPathComponent(photo)
                if fm.fileExists(atPath: src.path) {
                    try? fm.copyItem(at: src, to: aiDir.appendingPathComponent("\(shot.id)_photo.jpg"))
                }
            }
            try AIImageRenderer.render(plan, shot: shot, depth: false)?.pngData()?
                .write(to: aiDir.appendingPathComponent("\(shot.id)_whitebox.png"))
            try AIImageRenderer.render(plan, shot: shot, depth: true)?.pngData()?
                .write(to: aiDir.appendingPathComponent("\(shot.id)_depth.png"))
        }

        let original = projectDir.appendingPathComponent("roomplan_original.usdz")
        if fm.fileExists(atPath: original.path) {
            try? fm.copyItem(at: original, to: dir.appendingPathComponent("roomplan_original.usdz"))
        }

        if let py = Bundle.main.url(forResource: "build_whitebox", withExtension: "py") {
            try? fm.copyItem(at: py, to: dir.appendingPathComponent("build_whitebox.py"))
        }
        try readme(plan).write(to: dir.appendingPathComponent("AI_README.md"), atomically: true, encoding: .utf8)

        return try zip(dir, name: folderName)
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

    private static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>| ")
        let cleaned = s.components(separatedBy: bad).filter { !$0.isEmpty }.joined(separator: "_")
        return cleaned.isEmpty ? "3Eplan" : cleaned
    }

    /// Guide for the AI: Arabic template when the UI is Arabic, English otherwise.
    static func readme(_ plan: FloorPlanData, arabic: Bool = L10n.isArabic) -> String {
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
        return template
            .replacingOccurrences(of: "{{PROJECT_NAME}}", with: plan.meta.projectName)
            .replacingOccurrences(of: "{{DATE}}", with: df.string(from: plan.meta.createdAt))
            .replacingOccurrences(of: "{{TOTAL_AREA}}", with: Fmt.area(plan.totalArea))
            .replacingOccurrences(of: "{{ROOM_COUNT}}", with: "\(plan.rooms.count)")
            .replacingOccurrences(of: "{{ROOM_TABLE}}", with: rows)
            .replacingOccurrences(of: "{{ANNOTATIONS}}", with: notes)
            .replacingOccurrences(of: "{{MEASURED}}", with: measured.isEmpty ? w.noMeasured : measured)
    }
}
