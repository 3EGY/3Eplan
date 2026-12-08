import Foundation
import RoomPlan
import simd

/// An unfinished scan loaded from the phone, ready to continue or to open as a project
struct ScanDraft: Identifiable {
    var info: ScanDraftInfo
    var directory: URL
    var rooms: [CapturedRoom]
    var photos: [PendingPhoto]
    /// The room map saved with the last room; the camera finds the saved rooms again with it
    var worldMapURL: URL?

    var id: UUID { info.id }
}

/// Unfinished scans live in Application Support/ScanDrafts/<id>/: draft.json (names, photos), rooms.json (the rooms
/// RoomPlan built), photos/ and worldmap.arexperience. Building the project moves these files into it.
enum ScanDraftStorage {
    static let infoFile = "draft.json"
    static let roomsFile = "rooms.json"

    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("ScanDrafts", isDirectory: true)
    }

    static func directory(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// Room surfaces can hold values JSON has no number for, so those are written as text
    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return d
    }

    /// Saves the rooms first, then the summary, so a listed draft always has its rooms
    static func write(_ info: ScanDraftInfo, rooms: [CapturedRoom], to dir: URL) {
        let fm = FileManager.default
        // The folder is made when the scan starts; it is not made again here, so a discarded scan stays gone
        guard fm.fileExists(atPath: dir.path) else { return }
        let infoURL = dir.appendingPathComponent(infoFile)
        let roomsURL = dir.appendingPathComponent(roomsFile)
        guard !rooms.isEmpty else {
            try? fm.removeItem(at: infoURL)
            try? fm.removeItem(at: roomsURL)
            return
        }
        guard let roomData = try? encoder.encode(rooms), (try? roomData.write(to: roomsURL, options: .atomic)) != nil,
              let infoData = try? encoder.encode(info) else { return }
        try? infoData.write(to: infoURL, options: .atomic)
    }

    /// Unfinished scans with at least one room, newest first
    static func list() -> [ScanDraftInfo] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let infos: [ScanDraftInfo] = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(infoFile)),
                  let info = try? decoder.decode(ScanDraftInfo.self, from: data), !info.roomNames.isEmpty else { return nil }
            return info
        }
        return infos.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func load(_ id: UUID) -> ScanDraft? {
        let dir = directory(id)
        guard let infoData = try? Data(contentsOf: dir.appendingPathComponent(infoFile)),
              let info = try? decoder.decode(ScanDraftInfo.self, from: infoData),
              let roomData = try? Data(contentsOf: dir.appendingPathComponent(roomsFile)),
              let rooms = try? decoder.decode([CapturedRoom].self, from: roomData), !rooms.isEmpty else { return nil }
        let fm = FileManager.default
        let photos: [PendingPhoto] = info.photos.compactMap { p in
            guard fm.fileExists(atPath: dir.appendingPathComponent(p.relativePath).path) else { return nil }
            return PendingPhoto(p)
        }
        var names = Array(info.roomNames.prefix(rooms.count))
        while names.count < rooms.count { names.append(RoomName.generic(names.count + 1)) }
        var fixed = info
        fixed.roomNames = names
        let map = dir.appendingPathComponent(ScanController.worldMapFile)
        return ScanDraft(info: fixed, directory: dir, rooms: rooms, photos: photos,
                         worldMapURL: fm.fileExists(atPath: map.path) ? map : nil)
    }

    static func delete(_ id: UUID) { try? FileManager.default.removeItem(at: directory(id)) }

    /// At launch no scan is running: folders of scans that never finished a room are removed
    static func cleanUp() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs where !fm.fileExists(atPath: dir.appendingPathComponent(infoFile).path) {
            try? fm.removeItem(at: dir)
        }
    }
}

extension PendingPhoto {
    init(_ p: DraftPhoto) {
        let identity: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
        let m: [Float] = p.camera.count == 16 ? p.camera : identity
        let c0 = simd_float4(m[0], m[1], m[2], m[3])
        let c1 = simd_float4(m[4], m[5], m[6], m[7])
        let c2 = simd_float4(m[8], m[9], m[10], m[11])
        let c3 = simd_float4(m[12], m[13], m[14], m[15])
        var target: simd_float3?
        if let t = p.target, t.count == 3 { target = simd_float3(t[0], t[1], t[2]) }
        self.init(relativePath: p.relativePath, cameraTransform: simd_float4x4(columns: (c0, c1, c2, c3)), target: target,
                  verticalFov: p.verticalFov, isAuto: p.isAuto, createdAt: p.createdAt)
    }

    var draft: DraftPhoto {
        let t = cameraTransform
        let camera: [Float] = [t.columns.0.x, t.columns.0.y, t.columns.0.z, t.columns.0.w,
                               t.columns.1.x, t.columns.1.y, t.columns.1.z, t.columns.1.w,
                               t.columns.2.x, t.columns.2.y, t.columns.2.z, t.columns.2.w,
                               t.columns.3.x, t.columns.3.y, t.columns.3.z, t.columns.3.w]
        let hit: [Float]? = target.map { [$0.x, $0.y, $0.z] }
        return DraftPhoto(relativePath: relativePath, camera: camera, target: hit, verticalFov: verticalFov,
                          isAuto: isAuto, createdAt: createdAt)
    }
}

/// Builds the plan from scanned rooms: StructureBuilder merges them (they must share the scan's coordinates);
/// a single room can also be used on its own.
enum ScanBuilder {
    struct Built {
        var result: ScanResult?
        var failure: String?
    }

    static func build(rooms: [CapturedRoom], names: [String], photos: [PendingPhoto], projectName: String,
                      floorY: Double?, usdz: URL?) async -> Built {
        let fixed: Float? = floorY.map { Float($0) }
        do {
            let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: rooms)
            let plan = RoomPlanAdapter.makePlan(structure: structure, scannedRooms: rooms, roomNames: names,
                                                photos: photos, projectName: projectName, floorY: fixed)
            if let usdz { try? structure.export(to: usdz, exportOptions: .parametric) }
            return Built(result: plan, failure: nil)
        } catch {
            if rooms.count == 1, let room = rooms.first {
                let plan = RoomPlanAdapter.makePlan(room: room, roomName: names.first ?? RoomName.generic(1),
                                                    photos: photos, projectName: projectName, floorY: fixed)
                if let usdz { try? room.export(to: usdz, exportOptions: .parametric) }
                return Built(result: plan, failure: nil)
            }
            return Built(result: nil, failure: String(localized: "Couldn’t merge the rooms: \(error.localizedDescription)"))
        }
    }
}
