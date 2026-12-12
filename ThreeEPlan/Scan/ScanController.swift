import ARKit
import CoreImage
import Foundation
import RoomPlan
import UIKit

/// Multi-room scan flow: scan a room → name it → scan the next one (same ARSession, so rooms line up automatically) → merge into the whole home.
/// A new scan is saved on the phone after every room, so it can be continued later (see ScanDraftStorage).
final class ScanController: NSObject, ObservableObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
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
    /// Adding rooms or continuing a scan: the saved room map was recognised, so the new rooms share its coordinates
    @Published private(set) var located = false
    @Published private(set) var locatingSeconds = 0
    /// Rooms saved on the phone so far
    @Published private(set) var savedRoomCount = 0
    /// Continuing a scan without finding its saved rooms: the rooms scanned now, to be joined at a door
    @Published private(set) var laterRooms: ScanOutput?

    // Cooling and power saving
    /// This room is scanned with the light preview (camera at 30 fps and a 2D sketch, no live 3D model)
    @Published private(set) var lightPreview = false
    @Published private(set) var sketch: LiveSketch?
    /// What RoomPlan asks for, shown in the light preview
    @Published private(set) var instruction: String?
    /// The phone is hot: finish this room so the scan can rest; it is finished for you at this time
    @Published private(set) var restDeadline: Date?
    /// The scan rests: camera and depth sensor off until the phone cools
    @Published private(set) var cooling = false
    /// After the rest: finding the room again so the next rooms line up
    @Published private(set) var relocatingAfterRest = false
    private lazy var lightSession: RoomCaptureSession = {
        // The same AR session as the full preview, so the rooms keep lining up. Once a room used it, the rest of the
        // scan does too: only one capture session drives the AR session from then on.
        let session = RoomCaptureSession(arSession: self.arSession)
        session.delegate = self
        self.lightUsed = true
        return session
    }()
    private var lightUsed = false
    private var liveRoom: CapturedRoom?
    private var lastSketch = Date.distantPast
    private var decision = CoolScanDecision()
    private var restAfterRoom = false
    private var sessionResting = false
    private var autoTicks = 0
    /// North from the phone's compass while scanning, in the scan's axes (which are the plan's)
    private let compass = CompassReader()
    private var north = NorthEstimate()
    private(set) var output: ScanOutput?
    let extending: ScanExtension?
    let projectName: String
    /// Rooms that were already saved when this scan was continued
    let resumedRoomCount: Int
    private var worldMap: ARWorldMap?
    private var locateTimer: Timer?
    private var locateStart = Date()

    let captureView: RoomCaptureView
    private var capturedRooms: [CapturedRoom] = []
    private var photos: [PendingPhoto] = []
    private let workDir: URL
    private let ciContext = CIContext()
    private let photoQueue = DispatchQueue(label: "roomscan.photo", qos: .utility)

    // Saving progress: new scans only (rooms added to a project are not saved as an unfinished scan)
    private let draftId: UUID?
    private let draftCreatedAt: Date
    private let draftQueue = DispatchQueue(label: "roomscan.draft", qos: .utility)
    private var discarded = false
    /// Index of the first room scanned without finding the saved rooms (and of its first photo)
    private var frameStart: Int?
    private var photoStart = 0

    // Auto photos: only when the phone is held steady and has moved or turned
    private static let autoInterval: TimeInterval = 0.4
    private static let maxAutoPerRoom = 30
    private var autoTimer: Timer?
    private var lastShotTransform: simd_float4x4?
    private var previousTickTransform: simd_float4x4?
    private var roomAutoCount = 0

    init(projectName: String, extending: ScanExtension? = nil, resuming: ScanDraft? = nil) {
        self.projectName = projectName
        self.extending = extending
        var mapURL: URL?
        if let resuming {
            mapURL = resuming.worldMapURL
        } else if let url = extending?.worldMapURL, extending?.floorY != nil {
            mapURL = url
        }
        var map: ARWorldMap?
        if let mapURL, let data = try? Data(contentsOf: mapURL) {
            map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
        }
        worldMap = map
        // With a saved map the scan runs on our own AR session, which first relocalises on that map
        captureView = map != nil ? RoomCaptureView(frame: .zero, arSession: ARSession()) : RoomCaptureView(frame: .zero)
        if let resuming {
            draftId = resuming.id
            draftCreatedAt = resuming.info.createdAt
            workDir = resuming.directory
            capturedRooms = resuming.rooms
            photos = resuming.photos
            resumedRoomCount = resuming.rooms.count
        } else if extending == nil {
            let id = UUID()
            draftId = id
            draftCreatedAt = Date()
            workDir = ScanDraftStorage.directory(id)
            resumedRoomCount = 0
        } else {
            draftId = nil
            draftCreatedAt = Date()
            workDir = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
            resumedRoomCount = 0
        }
        try? FileManager.default.createDirectory(at: workDir.appendingPathComponent("photos"), withIntermediateDirectories: true)
        super.init()
        captureView.delegate = self
        if let resuming {
            roomNames = resuming.info.roomNames
            savedRoomCount = resuming.rooms.count
            photoCount = resuming.photos.filter { !$0.isAuto }.count
            autoPhotoCount = resuming.photos.filter { $0.isAuto }.count
        }
    }

    // RoomCaptureViewDelegate requires NSCoding; archiving isn't needed here
    required init?(coder: NSCoder) { return nil }
    func encode(with coder: NSCoder) {}

    /// Rooms already in the project when adding rooms
    var existingRoomCount: Int { extending?.existingRoomNames.count ?? 0 }
    var currentRoomNumber: Int { existingRoomCount + capturedRooms.count + 1 }
    /// This scan continues one saved earlier
    var isResumed: Bool { resumedRoomCount > 0 }
    /// The finished rooms are kept on the phone if the scan is left now
    var keepsProgress: Bool { draftId != nil && savedRoomCount > 0 }
    /// Continuing without the saved rooms' map: the new rooms are joined at a door at the end
    var joinsAtDoor: Bool { frameStart != nil }

    /// The AR session of the scan; it keeps running after the scan so elements can be placed with the camera.
    var arSession: ARSession { captureView.captureSession.arSession }

    // MARK: - Flow control

    func start() {
        guard phase == .idle else { return }
        compass.start()
        choosePreview()
        if let worldMap {
            locate(worldMap)
        } else if isResumed {
            // A saved scan without its room map: the next rooms are joined to it at a door
            startJoiningAtDoor()
            run()
        } else {
            run()
        }
    }

    // MARK: - Adding rooms or continuing a scan: finding the saved room map first

    private func locate(_ map: ARWorldMap, afterRest: Bool = false) {
        relocatingAfterRest = afterRest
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
        // After a rest the rooms are found again in this scan's own frame: nothing changes about where they belong
        if !relocatingAfterRest { located = true }
        relocatingAfterRest = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        run()
    }

    /// Scan without the saved map; the new rooms are then placed by a shared door.
    func skipLocating() {
        guard phase == .locating else { return }
        locateTimer?.invalidate()
        locateTimer = nil
        let afterRest = relocatingAfterRest
        relocatingAfterRest = false
        if !afterRest { located = false }
        arSession.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        // Not found again after a rest: the next rooms are in a new frame, joined to the others at a door at the end
        if isResumed || afterRest, frameStart == nil { startJoiningAtDoor() }
        run()
    }

    /// From here on the rooms are in other coordinates than the saved ones. The saved scan on the phone stays as it
    /// was (its rooms and map), so leaving now still keeps it.
    private func startJoiningAtDoor() {
        frameStart = capturedRooms.count
        photoStart = photos.count
    }

    func finishRoom() {
        guard phase == .scanning else { return }
        phase = .processing
        stopAutoTimer()
        restDeadline = nil
        if lightPreview {
            lightSession.stop(pauseARSession: false)
        } else {
            captureView.captureSession.stop(pauseARSession: false)
        }
    }

    func confirmName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        roomNames.append(trimmed.isEmpty ? RoomName.generic(existingRoomCount + roomNames.count + 1) : trimmed)
        phase = .betweenRooms
        saveDraft()
        if restAfterRoom { startRest() }
    }

    // MARK: - Cooling down

    /// How warm the phone is now, from the scan screen (on the main thread)
    func heatChanged(_ level: HeatLevel, lowPower: Bool, charging: Bool) {
        decision = CoolScan.decide(level, lowPower: lowPower, charging: charging, settings: CoolScanSettings.load())
        switch phase {
        case .scanning:
            checkHeatWhileScanning()
        case .processing, .naming:
            if decision.stopNow || decision.finishRoomSoon { restAfterRoom = true }
        case .betweenRooms:
            if !cooling, decision.stopNow || decision.finishRoomSoon { startRest() }
        default:
            break
        }
    }

    private func checkHeatWhileScanning() {
        if decision.stopNow {
            finishRoomToRest()
        } else if decision.finishRoomSoon {
            if restDeadline == nil { restDeadline = Date().addingTimeInterval(CoolScan.hotGrace) }
        } else {
            restDeadline = nil
        }
    }

    /// Light preview for this room when cooling is on, and for every room after the first that used it
    private func choosePreview() {
        lightPreview = lightUsed || CoolScan.useLightPreview(.now, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                             settings: CoolScanSettings.load())
    }

    /// Finish this room now; once it is named the scan rests until the phone cools
    func finishRoomToRest() {
        guard phase == .scanning else { return }
        restAfterRoom = true
        finishRoom()
    }

    /// Camera and depth sensor off: the room map is kept first, so the scan can find the rooms again after
    private func startRest() {
        restAfterRoom = false
        guard !cooling else { return }
        cooling = true
        stopAutoTimer()
        let session = arSession
        session.getCurrentWorldMap { [weak self] map, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let map { self.worldMap = map }
                guard self.cooling else { return }
                // Without a fresh map the rooms couldn't be found again after: the camera stays on (no room is being
                // captured) and only the screen rests
                guard map != nil else { return }
                session.pause()
                self.sessionResting = true
            }
        }
    }

    /// Cool enough (or the user goes on anyway): find the scanned rooms again, then scan the next room
    func endRest(scanNext: Bool) {
        guard cooling else { return }
        cooling = false
        guard sessionResting else {
            if scanNext { run() }
            return
        }
        sessionResting = false
        if let map = worldMap {
            if scanNext {
                locate(map, afterRest: true)
            } else {
                // Running again on the room map, so the camera after the scan still finds the rooms
                let config = ARWorldTrackingConfiguration()
                config.initialWorldMap = map
                config.planeDetection = [.horizontal, .vertical]
                arSession.run(config, options: [.resetTracking, .removeExistingAnchors])
            }
        } else {
            arSession.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
            if frameStart == nil { startJoiningAtDoor() }
            if scanNext { run() }
        }
    }

    func rescanLastRoom() {
        if capturedRooms.count > max(resumedRoomCount, frameStart ?? 0) {
            capturedRooms.removeLast()
            saveDraft()
        }
        if restAfterRoom {
            // Hot: rest first, the room is scanned again with "Next room"
            phase = .betweenRooms
            startRest()
        } else {
            run()
        }
    }

    func nextRoom() {
        if cooling {
            endRest(scanNext: true)
        } else {
            run()
        }
    }

    func retry() { run() }

    func finishAll(projectName: String) {
        guard !capturedRooms.isEmpty else { return }
        // Rested to cool down: the map kept before the camera went off is the scan's map (the camera is still finding
        // the rooms again when the scan ends)
        let restedMap: ARWorldMap? = (sessionResting || relocatingAfterRest) ? worldMap : nil
        if cooling { endRest(scanNext: false) }
        locateTimer?.invalidate()
        locateTimer = nil
        relocatingAfterRest = false
        phase = .building
        stopAutoTimer()
        // The AR session is kept running: the camera placement right after the scan uses the same coordinates.
        let session = captureView.captureSession.arSession
        let rooms = capturedRooms, names = roomNames, photos = self.photos, workDir = self.workDir
        let queue = photoQueue, drafts = draftQueue
        // Adding rooms: on the recognised map the rooms keep the project's floor height and the map is saved again
        // (it now covers the old and the new rooms); without it the map belongs to another frame and is not kept.
        let adding = extending != nil
        let placedByMap = adding && located
        let fixedFloor: Double? = placedByMap ? extending?.floorY : nil
        // Continuing a scan without finding its saved rooms: those rooms and the new ones are built apart, then
        // joined at a door. The saved map still fits the saved rooms, so it is kept as it is.
        let separate = frameStart != nil
        let split: Int? = ScanResume.splitIndex(frameStart: frameStart, roomCount: rooms.count)
        let photoSplit = min(photoStart, photos.count)
        let mapURL = workDir.appendingPathComponent(ScanController.worldMapFile)
        // Read only in the rooms' own axes (before any rooms joined at a door), so it belongs to the rooms built first
        let north: NorthEstimate? = self.north.isEmpty ? nil : self.north

        Task {
            // Wait for photos and saves still being written in the background
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in drafts.async { c.resume() } }
            // Save the room map so the camera can find these rooms again later
            let keepMap: Bool = !separate && (!adding || placedByMap)
            _ = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                guard keepMap else { c.resume(returning: false); return }
                if let restedMap, let data = try? NSKeyedArchiver.archivedData(withRootObject: restedMap, requiringSecureCoding: true) {
                    drafts.async { c.resume(returning: (try? data.write(to: mapURL, options: .atomic)) != nil) }
                    return
                }
                session.getCurrentWorldMap { map, _ in
                    guard let map, let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) else {
                        c.resume(returning: false)
                        return
                    }
                    // Through the save queue, so an older map saved with the last room can't overwrite this one
                    drafts.async { c.resume(returning: (try? data.write(to: mapURL, options: .atomic)) != nil) }
                }
            }
            // Any map in the folder belongs to the rooms built first: this scan's map, or the saved scan's map
            let mapFile: String? = FileManager.default.fileExists(atPath: mapURL.path) ? ScanController.worldMapFile : nil
            let original = workDir.appendingPathComponent("roomplan_original.usdz")

            if let split {
                let saved = await ScanBuilder.build(rooms: Array(rooms.prefix(split)), names: Array(names.prefix(split)),
                                                    photos: Array(photos.prefix(photoSplit)), projectName: projectName,
                                                    floorY: nil, usdz: original)
                let later = await ScanBuilder.build(rooms: Array(rooms.dropFirst(split)), names: Array(names.dropFirst(split)),
                                                    photos: Array(photos.dropFirst(photoSplit)), projectName: projectName,
                                                    floorY: nil, usdz: nil)
                await MainActor.run {
                    guard let first = saved.result, let second = later.result else {
                        self.phase = .failed(saved.failure ?? later.failure ?? String(localized: "Couldn’t merge the rooms"))
                        return
                    }
                    var firstPlan = first.plan
                    if let north { firstPlan.north = north }
                    self.output = ScanOutput(plan: firstPlan, design: first.design, workDir: workDir,
                                             spatial: SpatialAnchor(floorY: first.floorY, worldMapFile: mapFile))
                    self.laterRooms = ScanOutput(plan: second.plan, design: second.design, workDir: workDir)
                    self.phase = .done
                }
                return
            }

            let built = await ScanBuilder.build(rooms: rooms, names: names, photos: photos, projectName: projectName,
                                                floorY: fixedFloor, usdz: original)
            await MainActor.run {
                if let result = built.result {
                    let spatial: SpatialAnchor? = (adding && !placedByMap) ? nil
                        : SpatialAnchor(floorY: result.floorY, worldMapFile: mapFile)
                    var plan = result.plan
                    // Rooms placed by hand later are turned, so their compass readings would not fit
                    if let north, !adding || placedByMap { plan.north = north }
                    self.output = ScanOutput(plan: plan, design: result.design, workDir: workDir,
                                             spatial: spatial, placedByMap: placedByMap)
                    self.phase = .done
                } else {
                    self.phase = .failed(built.failure ?? String(localized: "Couldn’t merge the rooms"))
                }
            }
        }
    }

    static let worldMapFile = "worldmap.arexperience"

    func shutdown() {
        compass.stop()
        stopAutoTimer()
        locateTimer?.invalidate()
        locateTimer = nil
        captureView.captureSession.stop()
        if lightUsed { lightSession.stop() }
        captureView.captureSession.arSession.pause()
        // A new scan that never finished a room leaves nothing behind
        if draftId != nil, capturedRooms.isEmpty {
            let dir = workDir
            draftQueue.async { try? FileManager.default.removeItem(at: dir) }
        }
    }

    // MARK: - Saving progress

    /// Saves the finished rooms, their names, the photos and the room map on the phone, so the scan survives the
    /// app closing and can be continued from the projects list.
    private func saveDraft() {
        guard let draftId, !discarded, frameStart == nil else { return }
        var names = roomNames
        while names.count < capturedRooms.count { names.append(suggestedName) }
        let info = ScanDraftInfo(id: draftId, projectName: projectName, createdAt: draftCreatedAt, updatedAt: Date(),
                                 roomNames: Array(names.prefix(capturedRooms.count)), photos: photos.map(\.draft))
        let rooms = capturedRooms, dir = workDir, drafts = draftQueue
        savedRoomCount = rooms.count
        drafts.async { ScanDraftStorage.write(info, rooms: rooms, to: dir) }
        guard !rooms.isEmpty else { return }
        let mapURL = dir.appendingPathComponent(Self.worldMapFile)
        arSession.getCurrentWorldMap { map, _ in
            guard let map, let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) else { return }
            drafts.async {
                guard FileManager.default.fileExists(atPath: dir.path) else { return }
                try? data.write(to: mapURL, options: .atomic)
            }
        }
    }

    /// Deletes the scan from the phone, saved rooms included
    func discardDraft() {
        guard let draftId else { return }
        discarded = true
        savedRoomCount = 0
        draftQueue.async { ScanDraftStorage.delete(draftId) }
    }

    private func run() {
        phase = .scanning
        restDeadline = nil
        choosePreview()
        if lightPreview {
            liveRoom = nil
            sketch = nil
            instruction = nil
            lightSession.run(configuration: RoomCaptureSession.Configuration())
        } else {
            captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        }
        roomAutoCount = 0
        lastShotTransform = nil
        previousTickTransform = nil
        stopAutoTimer()
        autoTimer = Timer.scheduledTimer(withTimeInterval: Self.autoInterval, repeats: true) { [weak self] _ in
            self?.autoTick()
        }
        // Still hot (going on anyway after a rest): the warning and the time left start again
        checkHeatWhileScanning()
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
        autoTicks += 1
        if phase == .scanning, let restDeadline, Date() >= restDeadline {
            finishRoomToRest()
            return
        }
        if lightPreview, phase == .scanning, let room = liveRoom, Date().timeIntervalSince(lastSketch) > 1 {
            lastSketch = Date()
            sketch = LiveSketch.make(room, camera: arSession.currentFrame?.camera.transform)
        }
        // North: the compass against the camera's direction, twice a second, in the rooms' own axes only
        if phase == .scanning, frameStart == nil, autoTicks % 2 == 0, let frame = arSession.currentFrame,
           let reading = compass.north(camera: frame.camera.transform) {
            north.add(angle: reading.angle, weight: reading.weight)
        }
        // Cooling: fewer automatic photos, none when hot
        let every = max(1, Int((decision.photoInterval / Self.autoInterval).rounded()))
        guard !decision.photosPaused, autoTicks % every == 0 else { return }
        guard autoPhotoEnabled, phase == .scanning, roomAutoCount < min(Self.maxAutoPerRoom, decision.photosPerRoom),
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
            self.roomFinished(processedResult)
        }
    }

    private func roomFinished(_ room: CapturedRoom) {
        capturedRooms.append(room)
        let taken = (extending?.existingRoomNames ?? []) + roomNames
        suggestedName = RoomPlanAdapter.suggestName(for: room, existing: taken)
        phase = .naming
        // Saved straight away with the suggested name, so the room is kept even before it is named
        saveDraft()
    }

    // MARK: - RoomCaptureSessionDelegate (light preview)

    // Only the light preview's session reports here (the full preview's session reports to its view)

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        guard session !== captureView.captureSession else { return }
        DispatchQueue.main.async { self.liveRoom = room }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        guard session !== captureView.captureSession else { return }
        let text = instruction.text
        DispatchQueue.main.async {
            if self.instruction != text { self.instruction = text }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        guard session !== captureView.captureSession else { return }
        DispatchQueue.main.async {
            // Only a room the user finished (not the scan being closed)
            guard self.phase == .processing else { return }
            if let error {
                self.phase = .failed(String(localized: "Couldn’t process this room: \(error.localizedDescription)"))
                return
            }
            Task {
                do {
                    let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                    await MainActor.run { self.roomFinished(room) }
                } catch {
                    await MainActor.run {
                        self.phase = .failed(String(localized: "Couldn’t process this room: \(error.localizedDescription)"))
                    }
                }
            }
        }
    }
}
