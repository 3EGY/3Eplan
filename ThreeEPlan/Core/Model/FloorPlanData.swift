import Foundation

/// 2D point / vector (metres)
struct Vec2: Codable, Hashable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }

    var length: Double { (x * x + y * y).squareRoot() }
    var normalized: Vec2 {
        let l = length
        return l > 0 ? Vec2(x / l, y / l) : Vec2(0, 0)
    }
    /// Normal obtained by rotating 90° counter-clockwise
    var perpendicular: Vec2 { Vec2(-y, x) }
    func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
}

/// 3D point / vector (metres, Z up, floor at z = 0)
struct Vec3: Codable, Hashable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }

    var length: Double { (x * x + y * y + z * z).squareRoot() }
    var xy: Vec2 { Vec2(x, y) }
}

/// Single source of truth for the whitebox and the dimensioned plan. The exported scene.json is this struct itself, so field names are chosen to be easy for an AI to read.
struct FloorPlanData: Codable, Equatable {
    var schemaVersion: Int
    var meta: Meta
    var rooms: [Room]
    var walls: [Wall]
    var openings: [Opening]
    var fixtures: [Fixture]
    var annotations: [Annotation]
    /// Site photos (taken automatically while scanning, or manually), with camera pose
    var sitePhotos: [SitePhoto] = []
    /// Columns: pilasters (formed by several wall segments, detected automatically) and freestanding columns (added manually or detected)
    var columns: [Column] = []
    /// Staircases: found while scanning, or placed by the user
    var stairs: [Stair] = []
    /// Where north is on the plan, learnt from the phone's compass while scanning and using the camera
    var north: NorthEstimate? = nil

    enum CodingKeys: String, CodingKey {
        case schemaVersion, meta, rooms, walls, openings, fixtures, annotations, sitePhotos, columns, stairs, north
    }

    enum ColumnKind: String, Codable {
        /// Pilaster / wall pier: already represented by the walls in wallIds, so no separate geometry is generated
        case pilaster
        /// Freestanding column: generated as its own box
        case freestanding
    }

    struct Column: Codable, Identifiable, Hashable {
        var id: String
        var kind: ColumnKind
        var center: Vec2
        /// Width along yaw
        var width: Double
        /// Depth perpendicular to yaw
        var depth: Double
        var yaw: Double
        var height: Double
        /// Walls that form this pilaster
        var wallIds: [String]
        /// detected = found automatically, manual = added by the user
        var source: String
    }

    struct SitePhoto: Codable, Identifiable, Hashable {
        var id: String
        /// Path relative to the export package root, e.g. photos/AUTO_xxx.jpg
        var path: String
        var roomId: String?
        /// The wall the photo mainly shows
        var wallId: String?
        var cameraPosition: Vec3
        /// Camera direction (unit vector)
        var cameraDirection: Vec3
        /// “Up” direction of the portrait frame (unit vector)
        var cameraUp: Vec3
        /// Vertical field of view of the portrait frame (degrees)
        var verticalFov: Double
        /// Point at the centre of the frame
        var target: Vec3?
        var isAuto: Bool
        var createdAt: Date
    }

    struct Meta: Codable, Equatable {
        var projectName: String
        var createdAt: Date
        var device: String
        var appVersion: String
        var units: String
        var coordinateSystem: String
        var notes: [String]

        static func make(projectName: String) -> Meta {
            Meta(
                projectName: projectName,
                createdAt: Date(),
                device: DeviceInfo.model,
                appVersion: DeviceInfo.appVersion,
                units: "meters",
                coordinateSystem: "Right-handed, Z up (same as Blender), floor at z = 0",
                notes: [
                    "Wall start/end lie on the room-side face of the wall; thickness extrudes toward `outward`",
                    "Opening centerOffset is the distance from the wall start to the opening center",
                    "Opening hinge left/right is as seen standing in the room facing the wall (looking toward outward); style is set by the user, missing means unconfirmed",
                    "Opening above / below say what closes the wall over and under it: wall (default), glass or open",
                    "stairs climb from start along yaw (radians); base is the level of their bottom, rise the height climbed",
                    "measuredLength is a tape-measured wall length entered by the user; prefer it when present",
                    "Walls with isCurved = true are curved walls approximated as straight lines",
                    "sitePhotos are on-site photos; cameraPosition/cameraDirection/cameraUp/verticalFov recreate the camera",
                ]
            )
        }
    }

    struct Room: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        /// Type recognised by RoomPlan: livingRoom / bedroom / kitchen / bathroom / diningRoom / unidentified
        var category: String
        /// Floor outline (counter-clockwise)
        var floorPolygon: [Vec2]
        var height: Double
        var area: Double
    }

    struct Wall: Codable, Identifiable, Hashable {
        var id: String
        /// Rooms the wall belongs to (a wall shared by two rooms lists both)
        var roomIds: [String]
        var start: Vec2
        var end: Vec2
        var length: Double
        var height: Double
        var thickness: Double
        /// Unit normal pointing out of the room
        var outward: Vec2
        var measuredLength: Double?
        var isCurved: Bool
        /// The thickness follows the building settings (missing: yes while it is still the default 12 cm)
        var thicknessLinked: Bool? = nil
        /// The height follows the building settings (missing: no, a scanned wall keeps its measured height)
        var heightLinked: Bool? = nil

        var followsBuildingThickness: Bool { thicknessLinked ?? (abs(thickness - 0.12) < 0.0005) }
        var followsBuildingHeight: Bool { heightLinked ?? false }

        var direction: Vec2 { (end - start).normalized }
        var midpoint: Vec2 { (start + end) * 0.5 }
        /// The “left hand” direction when standing in the room facing this wall
        var leftDirection: Vec2 { outward.perpendicular }
    }

    enum OpeningKind: String, Codable, CaseIterable {
        case door, window, opening
    }

    /// Door/window style. RoomPlan can't detect it, so the user sets it in the app; nil means not confirmed yet
    enum OpeningStyle: String, Codable, CaseIterable {
        case swingDoor, slidingDoor, foldingDoor
        case casementWindow, slidingWindow, fixedWindow, awningWindow

        static func styles(for kind: OpeningKind) -> [OpeningStyle] {
            switch kind {
            case .door: return [.swingDoor, .slidingDoor, .foldingDoor]
            case .window: return [.casementWindow, .slidingWindow, .fixedWindow, .awningWindow]
            case .opening: return []
            }
        }
    }

    /// Which side the hinge is on: left / right when standing in the room facing the wall
    enum HingeSide: String, Codable, CaseIterable {
        case left, right
    }

    struct Opening: Codable, Identifiable, Hashable {
        var id: String
        var kind: OpeningKind
        var wallId: String
        var centerOffset: Double
        var width: Double
        var height: Double
        var sillHeight: Double
        var isOpen: Bool?
        var style: OpeningStyle?
        /// Hinge position of a swing door / casement window
        var hinge: HingeSide?
        /// Whether a swing door opens out of the room (default: opens inward)
        var opensOutward: Bool?
        /// What closes the wall above and below it (missing: masonry)
        var above: OpeningFill?
        var below: OpeningFill?
        /// How solid the glass looks in 3D, 0…1 (missing: the usual see-through)
        var opacity: Double?

        static let usualGlass = 0.35
        var fillAbove: OpeningFill { above ?? .wall }
        var fillBelow: OpeningFill { below ?? .wall }
        var glassOpacity: Double { min(max(opacity ?? Opening.usualGlass, 0.05), 1) }
    }

    /// Fixed fixtures (toilet, stove, …) that determine plumbing and electrical points; a reference layer
    struct Fixture: Codable, Identifiable, Hashable {
        var id: String
        var category: String
        var name: String
        var roomId: String?
        var center: Vec3
        /// x = width, y = depth, z = height
        var size: Vec3
        /// Rotation around the Z axis (radians)
        var yaw: Double
    }

    enum AnnotationKind: String, Codable {
        case note, measurement
    }

    struct Annotation: Codable, Identifiable, Hashable {
        var id: String
        var number: Int
        var kind: AnnotationKind
        var text: String
        var position: Vec3
        var endPosition: Vec3?
        var distance: Double?
        /// Path relative to the export package root, e.g. photos/abc.jpg
        var photos: [String]
        var cameraPosition: Vec3?
        var cameraDirection: Vec3?
        var createdAt: Date
    }
}

extension FloorPlanData {
    /// Projects saved by older versions have no sitePhotos field; default to empty when decoding
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        meta = try c.decode(Meta.self, forKey: .meta)
        rooms = try c.decode([Room].self, forKey: .rooms)
        walls = try c.decode([Wall].self, forKey: .walls)
        openings = try c.decode([Opening].self, forKey: .openings)
        fixtures = try c.decode([Fixture].self, forKey: .fixtures)
        annotations = try c.decode([Annotation].self, forKey: .annotations)
        sitePhotos = try c.decodeIfPresent([SitePhoto].self, forKey: .sitePhotos) ?? []
        columns = try c.decodeIfPresent([Column].self, forKey: .columns) ?? []
        stairs = try c.decodeIfPresent([Stair].self, forKey: .stairs) ?? []
        north = try c.decodeIfPresent(NorthEstimate.self, forKey: .north)
    }

    func wall(_ id: String) -> Wall? { walls.first { $0.id == id } }
    func room(_ id: String) -> Room? { rooms.first { $0.id == id } }
    func openings(on wallId: String) -> [Opening] { openings.filter { $0.wallId == wallId } }

    /// Returns the wall height when it differs from its room's ceiling height by more than 3 cm (usually a wall under a beam or a dropped ceiling)
    func differingWallHeight(_ wall: Wall) -> Double? {
        guard let roomHeight = wall.roomIds.compactMap({ room($0)?.height }).max(),
              abs(wall.height - roomHeight) > 0.03 else { return nil }
        return wall.height
    }

    var totalArea: Double { rooms.reduce(0) { $0 + $1.area } }

    func opening(_ id: String) -> Opening? { openings.first { $0.id == id } }
    func stair(_ id: String) -> Stair? { stairs.first { $0.id == id } }
    func column(_ id: String) -> Column? { columns.first { $0.id == id } }

    /// The two endpoints of a door/window on the wall line (the room-side face of the wall)
    func segment(of o: Opening) -> (Vec2, Vec2)? {
        guard let w = wall(o.wallId) else { return nil }
        let d = w.direction
        return (w.start + d * (o.centerOffset - o.width / 2), w.start + d * (o.centerOffset + o.width / 2))
    }

    /// Distances from the opening's left edge to the left corner and from its right edge to the right corner (standing in the room facing the wall)
    func cornerGaps(of o: Opening) -> (left: Double, right: Double)? {
        guard let w = wall(o.wallId) else { return nil }
        let startGap = o.centerOffset - o.width / 2
        let endGap = w.length - (o.centerOffset + o.width / 2)
        return w.direction.dot(w.leftDirection) > 0 ? (endGap, startGap) : (startGap, endGap)
    }
    var maxHeight: Double { rooms.map(\.height).max() ?? walls.map(\.height).max() ?? 0 }
    var nextAnnotationNumber: Int { (annotations.map(\.number).max() ?? 0) + 1 }

    var bounds: (min: Vec2, max: Vec2) {
        var pts = walls.flatMap { [$0.start, $0.end] }
        pts += rooms.flatMap(\.floorPolygon)
        pts += stairs.flatMap(\.corners)
        guard let first = pts.first else { return (Vec2(0, 0), Vec2(1, 1)) }
        var lo = first, hi = first
        for p in pts {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        return (lo, hi)
    }

    /// Recompute areas, wall lengths and outward normals. Call after any geometry change.
    mutating func recomputeDerived() {
        for i in rooms.indices {
            rooms[i].floorPolygon = Geo.ensureCCW(rooms[i].floorPolygon)
            rooms[i].area = Geo.polygonArea(rooms[i].floorPolygon)
        }
        for i in walls.indices {
            var w = walls[i]
            w.length = (w.end - w.start).length
            let n = w.direction.perpendicular
            if let room = rooms.first(where: { w.roomIds.contains($0.id) }) {
                let c = Geo.centroid(room.floorPolygon)
                w.outward = (c - w.midpoint).dot(n) > 0 ? n * -1 : n
            } else {
                w.outward = n
            }
            walls[i] = w
        }
    }
}

enum Fmt {
    static func positiveMillimeters(_ text: String) -> Double? {
        let digits = text.compactMap { $0.wholeNumberValue }.filter { (0...9).contains($0) }.map { String($0) }.joined()
        guard let value = Double(digits), value.isFinite, value > 0 else { return nil }
        return value
    }

    static func mm(_ meters: Double) -> String { String(Int((meters * 1000).rounded())) }
    static func area(_ a: Double) -> String { String(format: "%.1f", a) }
}

enum JSONCoding {
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
