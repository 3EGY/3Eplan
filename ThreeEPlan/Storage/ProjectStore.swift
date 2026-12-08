import Foundation
import UIKit

/// Projects live in Documents/Projects/<id>/: project.json, photos/, roomplan_original.usdz.
/// Documents is visible in the Files app.
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []

    private let fm = FileManager.default
    let root: URL

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent(DemoMode.isActive ? "DemoProjects" : "Projects", isDirectory: true)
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

    func directory(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func photoURL(projectId: UUID, relativePath: String) -> URL {
        directory(for: projectId).appendingPathComponent(relativePath)
    }

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    func load() {
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")) else { return nil }
            return try? JSONCoding.decoder.decode(Project.self, from: data)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ project: Project) { try? saveChecked(project) }

    func saveChecked(_ project: Project) throws {
        let dir = directory(for: project.id)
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
        projects.removeAll { $0.id == project.id }
    }

    @discardableResult
    func createProject(from output: ScanOutput) -> Project {
        let id = UUID()
        let dir = directory(for: id)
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

        let now = Date()
        let project = Project(id: id, name: output.plan.meta.projectName, createdAt: now, updatedAt: now, plan: output.plan,
                              design: output.design, spatial: output.spatial)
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
