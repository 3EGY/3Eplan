import Foundation
import UIKit

/// Projects live in the app's folder in Files (On My iPhone › 3Eplan › Projects), one folder per project named after
/// it: project.json, photos/, roomplan_original.usdz, the room map. See AppFolders for the rest of the folder.
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []

    private let fm = FileManager.default
    let root: URL
    /// The folder of each project. Folders are named after the project; older ones were named by its id.
    private var folders: [UUID: URL] = [:]

    init() {
        AppFolders.prepare()
        root = AppFolders.projects
        if DemoMode.isActive {
            try? fm.removeItem(at: root)
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            DemoMode.projects().forEach(save)
        }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        // Scans that never finished a room leave empty folders behind; nothing is scanning at launch
        ScanDraftStorage.cleanUp()
    }

    func directory(for id: UUID) -> URL { folders[id] ?? root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func photoURL(projectId: UUID, relativePath: String) -> URL {
        directory(for: projectId).appendingPathComponent(relativePath)
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    /// Reads every project folder. A folder copied in Files keeps the id of its original, so only the first is listed.
    func load() {
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var found: [Project] = []
        var map: [UUID: URL] = [:]
        for dir in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")),
                  let project = try? JSONCoding.decoder.decode(Project.self, from: data),
                  map[project.id] == nil else { continue }
            map[project.id] = dir
            found.append(project)
        }
        folders = map
        projects = found.sorted { $0.updatedAt > $1.updatedAt }
        nameOldFolders()
    }

    /// Folders made before 0.10 carry the project id; they are renamed after the project so they read well in Files
    private func nameOldFolders() {
        for project in projects {
            guard let dir = folders[project.id], dir.lastPathComponent == project.id.uuidString else { continue }
            let target = root.appendingPathComponent(freeFolderName(project.name, for: project.id), isDirectory: true)
            if (try? fm.moveItem(at: dir, to: target)) != nil { folders[project.id] = target }
        }
    }

    /// A folder name for the project that no other folder uses
    private func freeFolderName(_ name: String, for id: UUID) -> String {
        let own = folders[id]?.lastPathComponent
        let onDisk = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        let taken = Set(onDisk.filter { $0 != own })
        return FileNaming.unique(ExportStamp.fileBase(name), taken: taken)
    }

    /// The project's folder: a new project gets one named after it, and a renamed project's folder is renamed too
    private func folder(for project: Project) -> URL {
        guard let dir = folders[project.id] else {
            let target = root.appendingPathComponent(freeFolderName(project.name, for: project.id), isDirectory: true)
            folders[project.id] = target
            return target
        }
        if let old = self.project(project.id), old.name != project.name {
            let wanted = freeFolderName(project.name, for: project.id)
            if wanted != dir.lastPathComponent {
                let target = root.appendingPathComponent(wanted, isDirectory: true)
                if (try? fm.moveItem(at: dir, to: target)) != nil {
                    folders[project.id] = target
                    return target
                }
            }
        }
        return dir
    }

    func save(_ project: Project) { try? saveChecked(project) }

    func saveChecked(_ project: Project) throws {
        let dir = folder(for: project)
        try fm.createDirectory(at: dir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        let data = try JSONCoding.encoder.encode(project)
        try data.write(to: dir.appendingPathComponent("project.json"), options: .atomic)
        if let i = projects.firstIndex(where: { $0.id == project.id }) {
            projects[i] = project
        } else {
            projects.append(project)
        }
        projects.sort { $0.updatedAt > $1.updatedAt }
    }

    func delete(_ project: Project) {
        try? fm.removeItem(at: directory(for: project.id))
        folders[project.id] = nil
        projects.removeAll { $0.id == project.id }
    }

    // MARK: - Project files (.3EQTO)

    /// Writes "<project>.3EQTO" (the project and every file of its folder `dir`) into Exports/<project>/ and returns it.
    /// Touches no state of the store, so it can run away from the main thread.
    static func writePackage(_ project: Project, from dir: URL) throws -> URL {
        let fm = FileManager.default
        var files: [ZipArchive.Entry] = []
        let paths = ((try? fm.subpathsOfDirectory(atPath: dir.path)) ?? []).sorted()
        for path in paths {
            if path == ProjectPackage.projectFile || path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
            var isFolder: ObjCBool = false
            let url = dir.appendingPathComponent(path)
            guard fm.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue,
                  let data = try? Data(contentsOf: url) else { continue }
            files.append(ZipArchive.Entry(path, data))
        }
        // The lighting files its lamps follow go along with it
        for id in Set(project.design.items.compactMap { $0.light?.ies }) {
            let path = IESLibrary.projectFolder + "/" + id
            guard !files.contains(where: { $0.path == path }), let file = IESLibrary.locate(id), let data = try? Data(contentsOf: file) else { continue }
            files.append(ZipArchive.Entry(path, data))
        }
        let data = try ProjectPackage.make(project, files: files, appVersion: DeviceInfo.appVersion)
        let folder = AppFolders.exports(for: project.name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ProjectPackage.fileName(project.name))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Adds an opened project file. `asCopy` keeps the project already on the phone and adds this one beside it under a
    /// new id and name; otherwise a project with the same id is replaced.
    @discardableResult
    func importPackage(_ opened: ProjectPackage.Opened, asCopy: Bool) throws -> Project {
        var project = opened.project
        if asCopy {
            project.id = UUID()
            project.name = FileNaming.unique(project.name, taken: Set(projects.map(\.name)))
            project.plan.meta.projectName = project.name
        } else if let existing = self.project(project.id) {
            delete(existing)
        }
        project.updatedAt = Date()
        let dir = folder(for: project)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in opened.files {
            let path = try ZipArchive.safePath(file.path)
            let url = dir.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: url, options: .atomic)
        }
        try saveChecked(project)
        return project
    }

    @discardableResult
    func createProject(from output: ScanOutput) -> Project {
        let id = UUID()
        let now = Date()
        let project = Project(id: id, name: output.plan.meta.projectName, createdAt: now, updatedAt: now, plan: output.plan,
                              design: output.design, spatial: output.spatial)
        let dir = folder(for: project)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let srcPhotos = output.workDir.appendingPathComponent("photos")
        if fm.fileExists(atPath: srcPhotos.path) {
            try? fm.moveItem(at: srcPhotos, to: dir.appendingPathComponent("photos"))
        }
        let srcUSDZ = output.workDir.appendingPathComponent("roomplan_original.usdz")
        if fm.fileExists(atPath: srcUSDZ.path) {
            try? fm.moveItem(at: srcUSDZ, to: dir.appendingPathComponent("roomplan_original.usdz"))
        }
        if let map = output.spatial?.worldMapFile {
            let src = output.workDir.appendingPathComponent(map)
            if fm.fileExists(atPath: src.path) { try? fm.moveItem(at: src, to: dir.appendingPathComponent(map)) }
        }
        try? fm.removeItem(at: output.workDir)
        save(project)
        return project
    }

    // MARK: - Adding rooms

    static let addRoomsBackupFile = "project_before_adding_rooms.json"
    static let mapBackupFile = "worldmap_before_adding_rooms.arexperience"

    /// Moves the photos of a scan that added rooms into the project. When the new rooms were found on the saved
    /// room map, the map saved after that scan (old and new rooms) replaces the old one, which is kept for undo.
    func absorbScan(_ output: ScanOutput, into id: UUID) {
        let dir = directory(for: id)
        let photos = dir.appendingPathComponent("photos")
        try? fm.createDirectory(at: photos, withIntermediateDirectories: true)
        let src = output.workDir.appendingPathComponent("photos")
        for file in (try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)) ?? [] {
            let dst = photos.appendingPathComponent(file.lastPathComponent)
            if !fm.fileExists(atPath: dst.path) { try? fm.moveItem(at: file, to: dst) }
        }
        if output.placedByMap, let map = output.spatial?.worldMapFile {
            let fresh = output.workDir.appendingPathComponent(map)
            let current = dir.appendingPathComponent(map)
            let backup = dir.appendingPathComponent(Self.mapBackupFile)
            if fm.fileExists(atPath: fresh.path) {
                try? fm.removeItem(at: backup)
                if fm.fileExists(atPath: current.path) { try? fm.moveItem(at: current, to: backup) }
                try? fm.moveItem(at: fresh, to: current)
            }
        }
        try? fm.removeItem(at: output.workDir)
    }

    func discardScan(_ output: ScanOutput) { try? fm.removeItem(at: output.workDir) }

    /// Puts the project back as it was before the last rooms were added
    func undoAddingRooms(_ id: UUID) -> Project? {
        let dir = directory(for: id)
        let backup = dir.appendingPathComponent(Self.addRoomsBackupFile)
        guard let data = try? Data(contentsOf: backup),
              var project = try? JSONCoding.decoder.decode(Project.self, from: data) else { return nil }
        let mapBackup = dir.appendingPathComponent(Self.mapBackupFile)
        if let map = project.spatial?.worldMapFile, fm.fileExists(atPath: mapBackup.path) {
            let current = dir.appendingPathComponent(map)
            try? fm.removeItem(at: current)
            try? fm.moveItem(at: mapBackup, to: current)
        }
        project.updatedAt = Date()
        save(project)
        try? fm.removeItem(at: backup)
        return project
    }

    /// Save a photo and return its relative path (photos/xxx.jpg)
    func savePhoto(_ image: UIImage, projectId: UUID) throws -> String {
        let rel = "photos/IMG_\(UUID().uuidString.prefix(8)).jpg"
        let url = photoURL(projectId: projectId, relativePath: rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = image.downscaled(maxSide: 2048).jpegData(compressionQuality: 0.85) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
        return rel
    }
}

extension UIImage {
    func downscaled(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let ratio = maxSide / longest
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
