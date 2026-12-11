import Foundation
import UIKit

/// The app's folder in Files (On My iPhone › 3Eplan). Everything the app saves is in it:
///   Projects/<project>/        project.json, photos, the original scan, the room map
///   Exports/<project>/         every file exported from that project (and its .3EQTO file)
///   Unfinished Scans/<id>/     rooms of scans that are not finished yet
///   Drawings/                  plans opened from DXF, PDF or images
///   IES Library/               lighting files (.ies and .ldt) of lamps
enum AppFolders {
    static let projectsName = "Projects"
    static let exportsName = "Exports"
    static let scansName = "Unfinished Scans"
    static let drawingsName = "Drawings"
    static let lightsName = "IES Library"

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var projects: URL { documents.appendingPathComponent(DemoMode.isActive ? "DemoProjects" : projectsName, isDirectory: true) }
    static var exports: URL { documents.appendingPathComponent(exportsName, isDirectory: true) }
    static var scans: URL { documents.appendingPathComponent(scansName, isDirectory: true) }
    static var drawings: URL { documents.appendingPathComponent(drawingsName, isDirectory: true) }
    static var lights: URL { documents.appendingPathComponent(lightsName, isDirectory: true) }

    /// Makes the folders, and moves unfinished scans saved by 0.8 and 0.9 out of the hidden app data
    static func prepare() {
        let fm = FileManager.default
        for url in [projects, exports, scans, drawings, lights] {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let oldScans = support.appendingPathComponent("ScanDrafts", isDirectory: true)
        if fm.fileExists(atPath: oldScans.path) {
            for item in (try? fm.contentsOfDirectory(at: oldScans, includingPropertiesForKeys: nil)) ?? [] {
                let target = scans.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: item, to: target) }
            }
            if ((try? fm.contentsOfDirectory(atPath: oldScans.path)) ?? []).isEmpty { try? fm.removeItem(at: oldScans) }
        }
    }

    /// Where the exports of a project are kept
    static func exports(for projectName: String) -> URL {
        exports.appendingPathComponent(ExportStamp.fileBase(projectName), isDirectory: true)
    }

    /// Keeps a copy of exported files in Exports/<project>/ (a newer export replaces the file of the same name) and
    /// returns the kept files, to be shared from there. When copying fails the original files are returned.
    static func keep(_ urls: [URL], projectName: String) -> [URL] {
        let fm = FileManager.default
        let folder = exports(for: projectName)
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return urls }
        return urls.map { url in
            let target = folder.appendingPathComponent(url.lastPathComponent)
            try? fm.removeItem(at: target)
            return (try? fm.copyItem(at: url, to: target)) != nil ? target : url
        }
    }

    /// The same folder in the Files app, for the "Show in Files" buttons
    static func filesAppURL(_ folder: URL) -> URL? {
        var path = folder.standardizedFileURL.path
        if !path.hasSuffix("/") { path += "/" }
        let allowed = CharacterSet.urlPathAllowed
        guard let escaped = path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "shareddocuments://" + escaped)
    }

    static func openInFiles(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let url = filesAppURL(folder) else { return }
        UIApplication.shared.open(url)
    }

    /// Where a file shown in Files sits, as the user sees it: "3Eplan › Exports › Villa"
    static func displayPath(_ folder: URL) -> String {
        let base = documents.standardizedFileURL.pathComponents
        let parts = folder.standardizedFileURL.pathComponents
        let inner = parts.count > base.count ? Array(parts[base.count...]) : []
        return ([ExportStamp.appName] + inner).joined(separator: " › ")
    }
}
