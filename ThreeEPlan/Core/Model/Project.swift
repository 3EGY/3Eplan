import Foundation

/// Links the plan to the AR session it was scanned in, so the camera can find the room again later.
/// AR world (Y up) = (x, z + floorY, -y) of the plan (Z up).
struct SpatialAnchor: Codable, Equatable {
    var floorY: Double
    /// File in the project folder holding the saved ARWorldMap
    var worldMapFile: String?
}

struct Project: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var plan: FloorPlanData
    /// Elements, routes and finishes of all trades
    var design = TradeDesign()
    var spatial: SpatialAnchor? = nil

    init(id: UUID, name: String, createdAt: Date, updatedAt: Date, plan: FloorPlanData,
         design: TradeDesign = TradeDesign(), spatial: SpatialAnchor? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.plan = plan
        self.design = design
        self.spatial = spatial
    }

    var photoCount: Int { Set(plan.annotations.flatMap(\.photos) + plan.sitePhotos.map(\.path)).count }

    private enum CodingKeys: String, CodingKey {
        case id, name, createdAt, updatedAt, plan, design, spatial
        /// 0.4 stored the electrical design here
        case electrical
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        plan = try c.decode(FloorPlanData.self, forKey: .plan)
        design = try c.decodeIfPresent(TradeDesign.self, forKey: .design)
            ?? c.decodeIfPresent(TradeDesign.self, forKey: .electrical) ?? TradeDesign()
        spatial = try c.decodeIfPresent(SpatialAnchor.self, forKey: .spatial)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(plan, forKey: .plan)
        try c.encode(design, forKey: .design)
        try c.encodeIfPresent(spatial, forKey: .spatial)
    }
}

/// Result handed to ProjectStore when a scan finishes. workDir contains photos/, roomplan_original.usdz and worldmap.arexperience (if any)
struct ScanOutput {
    var plan: FloorPlanData
    var design = TradeDesign()
    var workDir: URL
    var spatial: SpatialAnchor? = nil
    /// Rooms added to a project: true when the saved room map was recognised, so they are already in place
    var placedByMap = false
}

/// Scanning more rooms into an existing project
struct ScanExtension {
    /// The project's saved room map; when the camera recognises it the new rooms land in place automatically
    var worldMapURL: URL?
    var floorY: Double?
    var existingRoomNames: [String]
}

// MARK: - Scan progress

/// A scan that is not finished yet. It is saved after every room, so the rooms already scanned survive closing
/// the app, a call or a crash; it can then be continued, or opened as a project as it is.
struct ScanDraftInfo: Codable, Identifiable, Equatable {
    var id: UUID
    var projectName: String
    var createdAt: Date
    var updatedAt: Date
    var roomNames: [String]
    var photos: [DraftPhoto]
}

/// A photo of an unfinished scan, with its camera pose still in the coordinates of the scan
struct DraftPhoto: Codable, Equatable {
    var relativePath: String
    /// Camera pose: 16 numbers, column by column
    var camera: [Float]
    var target: [Float]?
    var verticalFov: Double
    var isAuto: Bool
    var createdAt: Date
}

enum ScanResume {
    /// Continuing a saved scan without finding its rooms again: the rooms scanned from `frameStart` on are in other
    /// coordinates, so they are built on their own and joined to the saved rooms at a door. Returns where they start,
    /// or nil when every room is built together.
    static func splitIndex(frameStart: Int?, roomCount: Int) -> Int? {
        guard let start = frameStart, start > 0, start < roomCount else { return nil }
        return start
    }
}
