import ARKit
import CoreImage
import Foundation
import RoomPlan
import UIKit

/// Multi-room scan flow: scan a room → name it → scan the next one (same ARSession, so rooms line up automatically) → merge into the whole home
final class ScanController: NSObject, ObservableObject, RoomCaptureViewDelegate {
    enum Phase: Equatable {
        case idle, locating, scanning, processing, naming, betweenRooms, building, done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var roomNames: [String] = []
    @Published private(set) var suggestedName = RoomName.living
    @Published private(set) var photoCount = 0
    @Published private(set) var autoPhotoCount = 0
    @Published var autoPhotoEnabled = true
    /// Adding rooms: the saved room map was recognised, so the new rooms share the project's coordinates
    @Published private(set) var located = false
    @Published private(set) var locatingSeconds = 0
    private(set) var output: ScanOutput?
    let extending: ScanExtension?
    private var worldMap: ARWorldMap?
    private var locateTimer: Timer?
    private var locateStart = Date()

    let captureView: RoomCaptureView
    private var capturedRooms: [CapturedRoom] = []
    private var photos: [PendingPhoto] = []
    private let workDir: URL
    private let ciContext = CIContext()
    private let photoQueue = DispatchQueue(label: "roomscan.photo", qos: .utility)

    // Auto photos: only when the phone is held steady and has moved or turned
    private static let autoInterval: TimeInterval = 0.4
    private static let maxAutoPerRoom = 30
    private var autoTimer: Timer?
    private var lastShotTransform: simd_float4x4?
    private var previousTickTransform: simd_float4x4?
    private var roomAutoCount = 0

    init(extending: ScanExtension? = nil) {
        self.extending = extending
        var map: ARWorldMap?
        if let url = extending?.worldMapURL, extending?.floorY != nil, let data = try? Data(contentsOf: url) {
            map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
        }
        worldMap = map
        // With a saved map the scan runs on our own AR session, which first relocalises on that map
        captureView = map != nil ? RoomCaptureView(frame: .zero, arSession: ARSession()) : RoomCaptureView(frame: .zero)
        workDir = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        super.init()
        captureView.delegate = self
    }

    // RoomCaptureViewDelegate requires NSCoding; archiving isn't needed here
    required init?(coder: NSCoder) { return nil }
    func encode(with coder: NSCoder) {}

    /// Rooms already in the project when adding rooms
    var existingRoomCount: Int { extending?.existingRoomNames.count ?? 0 }
    var currentRoomNumber: Int { existingRoomCount + capturedRooms.count + 1 }

    /// The AR session of the scan; it keeps running after the scan so elements can be placed with the camera.
    var arSession: ARSession { captureView.captureSession.arSession }

    // MARK: - Flow control

    func start() {
        guard phase == .idle else { return }
        if let worldMap { locate(worldMap) } else { run() }
    }

    // MARK: - Adding rooms: finding the saved room map first

    private func locate(_ map: ARWorldMap) {
        phase = .locating
        let config = ARWorldTrackingConfiguration()
        config.initialWorldMap = map
        config.planeDetection = [.horizontal, .vertical]
        arSession.run(config, options: [.resetTracking, .removeExistingAnchors])
        locateStart = Date()
        locatingSeconds = 0
        locateTimer?.invalidate()
        locateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.locateTick() }
    }

    /// While relocalising, the tracking state stays limited; it becomes normal once the saved map is recognised.
    private func locateTick() {
        guard phase == .locating else { return }
        locatingSeconds = Int(Date().timeIntervalSince(locateStart))
        guard let frame = arSession.currentFrame, case .normal = frame.camera.trackingState else { return }
        locateTimer?.invalidate()
        locateTimer = nil
        located = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        run()
    }

    /// Scan without the saved map; the new rooms are then placed by a shared door.
    func skipLocating() {
        guard phase == .locating else { return }
        locateTimer?.invalidate()
        locateTimer = nil
        located = false
        arSession.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        run()
    }

    func finishRoom() {
        guard phase == .scanning else { return }
        phase = .processing
        stopAutoTimer()
        captureView.captureSession.stop(pauseARSession: false)
    }

    func confirmName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        roomNames.append(trimmed.isEmpty ? RoomName.generic(existingRoomCount + roomNames.count + 1) : trimmed)
        phase = .betweenRooms
    }

    func rescanLastRoom() {
        if !capturedRooms.isEmpty { capturedRooms.removeLast() }
        run()
    }

    func nextRoom() { run() }

    func retry() { run() }

    func finishAll(projectName: String) {
        guard !capturedRooms.isEmpty else { return }
        phase = .building
        stopAutoTimer()
        // The AR session is kept running: the camera placement right after the scan uses the same coordinates.
        let session = captureView.captureSession.arSession
        let rooms = capturedRooms, names = roomNames, photos = self.photos, workDir = self.workDir
        let queue = photoQueue
        // Adding rooms: on the recognised map the rooms keep the project's floor height and the map is saved again
        // (it now covers the old and the new rooms); without it the map belongs to another frame and is not kept.
        let adding = extending != nil
        let placedByMap = adding && located
        let fixedFloor: Double? = placedByMap ? extending?.floorY : nil

        Task {
            // Wait for photos still being written in the background
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
            // Save the room map so the camera can find this room again later
            let mapURL = workDir.appendingPathComponent(ScanController.worldMapFile)
            let keepMap: Bool = !adding || placedByMap
            let savedMap = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                guard keepMap else { c.resume(returning: false); return }
                session.getCurrentWorldMap { map, _ in
                    guard let map, let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true),
                          (try? data.write(to: mapURL, options: .atomic)) != nil else { c.resume(returning: false); return }
                    c.resume(returning: true)
                }
            }
            let original = workDir.appendingPathComponent("roomplan_original.usdz")
            var plan: ScanResult?
            var failure: String?
            do {
                let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: rooms)
                plan = RoomPlanAdapter.makePlan(structure: structure, scannedRooms: rooms, roomNames: names,
                                                photos: photos, projectName: projectName, floorY: fixedFloor.map { Float($0) })
                try? structure.export(to: original, exportOptions: .parametric)
            } catch {
                if rooms.count == 1, let room = rooms.first {
                    plan = RoomPlanAdapter.makePlan(room: room, roomName: names.first ?? RoomName.generic(1),
                                                    photos: photos, projectName: projectName, floorY: fixedFloor.map { Float($0) })
                    try? room.export(to: original, exportOptions: .parametric)
                } else {
                    failure = String(localized: "Couldn’t merge the rooms: \(error.localizedDescription)")
                }
            }
            let result = plan, message = failure
            await MainActor.run {
                if let result {
                    let spatial: SpatialAnchor? = (adding && !placedByMap) ? nil
                        : SpatialAnchor(floorY: result.floorY, worldMapFile: savedMap ? ScanController.worldMapFile : nil)
                    self.output = ScanOutput(plan: result.plan, design: result.design, workDir: workDir,
                                             spatial: spatial, placedByMap: placedByMap)
                    self.phase = .done
                } else {
                    self.phase = .failed(message ?? String(localized: "Couldn’t merge the rooms"))
                }
            }
        }
    }

    static let worldMapFile = "worldmap.arexperience"

    func shutdown() {
        stopAutoTimer()
        locateTimer?.invalidate()
        locateTimer = nil
        captureView.captureSession.stop()
        captureView.captureSession.arSession.pause()
    }

    private func run() {
        phase = .scanning
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        roomAutoCount = 0
        lastShotTransform = nil
        previousTickTransform = nil
        stopAutoTimer()
        autoTimer = Timer.scheduledTimer(withTimeInterval: Self.autoInterval, repeats: true) { [weak self] _ in
            self?.autoTick()
        }
    }

    private func stopAutoTimer() {
        autoTimer?.invalidate()
        autoTimer = nil
    }

    // MARK: - Photos (with camera pose, placed at the matching position in the model)

    /// Manual photo: the “Photo here” button, which also creates a note pin in the model
    func capturePhoto() {
        guard let frame = captureView.captureSession.arSession.currentFrame else { return }
        capture(frame, isAuto: false)
        photoCount += 1
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func autoTick() {
        guard autoPhotoEnabled, phase == .scanning, roomAutoCount < Self.maxAutoPerRoom,
              let frame = captureView.captureSession.arSession.currentFrame,
              case .normal = frame.camera.trackingState else {
            previousTickTransform = nil
            return
        }
        let t = frame.camera.transform
        defer { previousTickTransform = t }

        // Only shoot when the phone is steady, to avoid blur: < 8 cm movement and < 6° rotation between checks
        guard let prev = previousTickTransform,
              Self.distance(prev, t) < 0.08, Self.angle(prev, t) < 6 else { return }
        // Compared with the last photo, require a new position (> 70 cm) or angle (> 30°) to avoid duplicates
        if let last = lastShotTransform, Self.distance(last, t) < 0.7, Self.angle(last, t) < 30 { return }

        capture(frame, isAuto: true)
        lastShotTransform = t
        roomAutoCount += 1
        autoPhotoCount += 1
    }

    private func capture(_ frame: ARFrame, isAuto: Bool) {
        let session = captureView.captureSession.arSession
        var target: simd_float3?
        let query = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: .estimatedPlane, alignment: .any)
        if let hit = session.raycast(query).first {
            let c = hit.worldTransform.columns.3
            target = simd_float3(c.x, c.y, c.z)
        }

        // In portrait, the sensor's horizontal field of view is the frame's vertical field of view
        let fx = Double(frame.camera.intrinsics[0][0])
        let sensorWidth = Double(frame.camera.imageResolution.width)
        let fov = 2 * atan(sensorWidth / (2 * fx)) * 180 / .pi

        let rel = "photos/\(isAuto ? "AUTO" : "SCAN")_\(UUID().uuidString.prefix(8)).jpg"
        photos.append(PendingPhoto(relativePath: rel, cameraTransform: frame.camera.transform, target: target,
                                   verticalFov: fov, isAuto: isAuto, createdAt: Date()))

        let pixelBuffer = frame.capturedImage
        let url = workDir.appendingPathComponent(rel)
        let ctx = ciContext
        photoQueue.async {
            let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(.right)
            guard let cg = ctx.createCGImage(image, from: image.extent),
                  let data = UIImage(cgImage: cg).jpegData(compressionQuality: isAuto ? 0.7 : 0.85) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func distance(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        simd_distance(simd_float3(a.columns.3.x, a.columns.3.y, a.columns.3.z),
                      simd_float3(b.columns.3.x, b.columns.3.y, b.columns.3.z))
    }

    /// Angle between two camera directions (degrees)
    private static func angle(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        let fa = simd_normalize(simd_float3(a.columns.2.x, a.columns.2.y, a.columns.2.z))
        let fb = simd_normalize(simd_float3(b.columns.2.x, b.columns.2.y, b.columns.2.z))
        return acos(min(max(simd_dot(fa, fb), -1), 1)) * 180 / .pi
    }

    // MARK: - RoomCaptureViewDelegate

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            if let error {
                self.phase = .failed(String(localized: "Couldn’t process this room: \(error.localizedDescription)"))
                return
            }
            self.capturedRooms.append(processedResult)
            let taken = (self.extending?.existingRoomNames ?? []) + self.roomNames
            self.suggestedName = RoomPlanAdapter.suggestName(for: processedResult, existing: taken)
            self.phase = .naming
        }
    }
}
