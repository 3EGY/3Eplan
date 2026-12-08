import Foundation

struct Project: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var plan: FloorPlanData
    var electrical: ElectricalDesign? = nil

    var photoCount: Int { Set(plan.annotations.flatMap(\.photos) + plan.sitePhotos.map(\.path)).count }
}

/// Result handed to ProjectStore when a scan finishes. workDir contains photos/ and roomplan_original.usdz (if any)
struct ScanOutput {
    var plan: FloorPlanData
    var electrical: ElectricalDesign? = nil
    var workDir: URL
}
