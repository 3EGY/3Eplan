import Foundation

/// What a 3EQTO file says about itself
struct ProjectPackageManifest: Codable, Equatable {
    var format: String
    var formatVersion: Int
    var app: String
    var appVersion: String
    var projectId: UUID
    var projectName: String
    var projectCreatedAt: Date
    var projectUpdatedAt: Date
    var exportedAt: Date
    var rooms: Int
    var walls: Int
    var elements: Int
    /// Every file in the package besides this one
    var files: [String]
}

/// The whole project in one file, "<project>.3EQTO": a ZIP holding manifest.json, project.json and every file of the
/// project folder (photos, the original scan, the room map, backups, drawings). Opening it on another phone gives the
/// same project with all its details.
enum ProjectPackage {
    static let fileExtension = "3EQTO"
    static let typeIdentifier = "com.essam.3E.plan.project"
    static let format = "3EQTO"
    static let formatVersion = 1
    static let manifestFile = "manifest.json"
    static let projectFile = "project.json"

    enum PackageError: LocalizedError, Equatable {
        case noProject
        case unreadableProject(String)

        var errorDescription: String? {
            switch self {
            case .noProject:
                return tr("This file holds no 3Eplan project", "هذا الملف لا يحتوي على مشروع 3Eplan")
            case .unreadableProject(let reason):
                return tr("The project in this file can’t be read (it may come from a newer version of the app): ",
                          "تعذّرت قراءة المشروع في هذا الملف (ربما من إصدار أحدث من التطبيق): ") + reason
            }
        }
    }

    struct Opened {
        var manifest: ProjectPackageManifest?
        var project: Project
        /// The project folder's other files, by path inside the folder (photos/IMG_1.jpg)
        var files: [ZipArchive.Entry]

        var byteCount: Int { files.reduce(0) { $0 + $1.data.count } }
    }

    static func fileName(_ projectName: String) -> String {
        ExportStamp.fileBase(projectName) + "." + fileExtension
    }

    /// `files`: the other files of the project folder, by path inside it
    static func make(_ project: Project, files: [ZipArchive.Entry], appVersion: String, exportedAt: Date = Date(),
                     compress: Bool = true) throws -> Data {
        let own = files.filter { $0.path != manifestFile && $0.path != projectFile }
        let manifest = ProjectPackageManifest(
            format: format, formatVersion: formatVersion, app: ExportStamp.appName, appVersion: appVersion,
            projectId: project.id, projectName: project.name, projectCreatedAt: project.createdAt,
            projectUpdatedAt: project.updatedAt, exportedAt: exportedAt, rooms: project.plan.rooms.count,
            walls: project.plan.walls.count, elements: project.design.items.count,
            files: [projectFile] + own.map(\.path))
        let encoder = JSONCoding.encoder
        var entries = [ZipArchive.Entry(manifestFile, try encoder.encode(manifest)),
                       ZipArchive.Entry(projectFile, try encoder.encode(project))]
        entries += own
        return try ZipArchive.make(entries, date: exportedAt, compress: compress)
    }

    /// Reads a 3EQTO file. A ZIP made by compressing a project folder by hand also opens: project.json may sit in a folder.
    static func open(_ data: Data) throws -> Opened {
        let entries = try ZipArchive.read(data)
        let candidates = entries.filter { $0.path == projectFile || $0.path.hasSuffix("/" + projectFile) }
        guard let projectEntry = candidates.min(by: { $0.path.count < $1.path.count }) else { throw PackageError.noProject }
        let prefix = String(projectEntry.path.dropLast(projectFile.count))

        let decoder = JSONCoding.decoder
        let project: Project
        do {
            project = try decoder.decode(Project.self, from: projectEntry.data)
        } catch {
            throw PackageError.unreadableProject(String(describing: error).prefix(200).description)
        }
        let manifest = entries.first { $0.path == prefix + manifestFile }
            .flatMap { try? decoder.decode(ProjectPackageManifest.self, from: $0.data) }

        var files: [ZipArchive.Entry] = []
        for entry in entries where entry.path.hasPrefix(prefix) {
            let inner = String(entry.path.dropFirst(prefix.count))
            if inner == projectFile || inner == manifestFile || inner.isEmpty { continue }
            files.append(ZipArchive.Entry(inner, entry.data))
        }
        return Opened(manifest: manifest, project: project, files: files)
    }
}

enum FileNaming {
    /// "Name", then "Name (2)", "Name (3)"… compared without case, as the phone's file names are
    static func unique(_ base: String, taken: Set<String>) -> String {
        let lower = Set(taken.map { $0.lowercased() })
        if !lower.contains(base.lowercased()) { return base }
        var n = 2
        while lower.contains("\(base) (\(n))".lowercased()) { n += 1 }
        return "\(base) (\(n))"
    }
}
