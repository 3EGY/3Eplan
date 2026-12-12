import ARKit
import SwiftUI

/// Where the camera session comes from: the scan that just finished, or a new session that recognises a saved room
/// map (the one this camera saved last time, else the scan's) or is lined up with two corners of a wall.
enum ARPlacementSource {
    case live(ARSession)
    /// The scan's room map, and where the camera keeps its own
    case saved(URL?, cameraMap: URL? = nil)
}

/// A corner tapped while lining up: the real point and where on the screen
struct AlignTap: Equatable {
    var point: SIMD3<Float>
    var x: CGFloat
}

/// Live camera: tap the real switch, socket, basin or light and it is recorded on the plan at that position.
/// Existing elements keep the real height; proposed ones follow the standard heights and rules.
struct ARPlacementScreen: View {
    let plan: FloorPlanData
    let floorY: Double
    let source: ARPlacementSource
    let onSave: (TradeDesign) -> Void
    /// North on the plan learnt in this session (with what was known before), handed back on Done
    var onNorth: ((NorthEstimate) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var design: TradeDesign
    @State private var trade: Trade = .electrical
    @State private var typeId = "el.so1"
    @State private var status: ItemStatus = .existing
    @State private var session: ARSession?
    @State private var ownsSession = false
    @State private var tracking: TrackingInfo = .initializing
    @State private var pending: PendingPlacement?
    @State private var toast: ToastMessage?
    @State private var added: [UUID] = []
    @State private var selectedId: UUID?
    @State private var loadError: String?
    @State private var showPicker = false
    @State private var expanded = true
    /// The room or wall taps count on
    @State private var target: PlacementTarget
    @State private var choosingTarget = false
    @State private var torchToken: UUID?

    // Lining up with the plan
    @State private var stage: AlignStage
    @State private var mapping: SpatialMapping
    @State private var alignFace: WallFace?
    /// The wall was chosen by hand (or as the target), so north doesn't change it
    @State private var wallPicked = false
    @State private var alignTaps: [AlignTap] = []
    /// Two corners that don't fit well: asked before using them
    @State private var alignResult: SpatialAlign.Result?
    /// Lining up again: the placement to go back to on Cancel
    @State private var previousMapping: SpatialMapping?
    /// The floor height came from the corner taps; a floor seen by the camera replaces it
    @State private var floorFromTaps = false
    /// The placement is sure enough to learn north from
    @State private var trusted = true
    @State private var recognizeStart = Date()
    @State private var compass = CompassReader()
    /// North in this session's axes: guides the lining up
    @State private var sessionNorth = NorthEstimate()
    /// Readings not yet in the plan's north (taken before lining up)
    @State private var pendingNorth = NorthEstimate()
    /// North on the plan: what the project knew, plus this session
    @State private var learnedNorth: NorthEstimate
    private let northAtStart: Int
    /// Where the camera looks (session axes), while lining up
    @State private var cameraDirection: Vec2?
    @State private var ticks = 0
    /// The plan held by an ARKit anchor: it follows ARKit's corrections and is saved in the camera's room map
    @State private var planAnchor: ARAnchor?
    /// The mapping the anchor was last put at
    @State private var anchorMapping: SpatialMapping?
    /// Where the corners (or the camera's own room map) put the plan: locking on the real walls starts from here
    @State private var refineBase: PlanPlacement?
    /// Real walls the plan is locked on
    @State private var lockedWalls = 0
    /// The camera's own room map was loaded; its plan anchor says where the plan is
    @State private var cameraMapPlan: SpatialMapping?
    @State private var savingMap = false
    @State private var savedMapWalls = 0
    @State private var lastMapSave = Date.distantPast

    /// Seconds to wait for the saved room map before lining up with two corners
    private static let recognizeSeconds: TimeInterval = 8
    /// The room map the camera saves in the project after lining up well
    static let cameraMapFile = "camera_roommap.arexperience"
    private static let planAnchorName = "3eplan.plan"
    private let alignTimer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    init(plan: FloorPlanData, floorY: Double, source: ARPlacementSource, design: TradeDesign,
         target: PlacementTarget = .anywhere, initialTrade: Trade? = nil, north: NorthEstimate? = nil,
         onSave: @escaping (TradeDesign) -> Void, onNorth: ((NorthEstimate) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        self.plan = plan
        self.floorY = floorY
        self.source = source
        self.onSave = onSave
        self.onNorth = onNorth
        self.onClose = onClose
        _design = State(initialValue: design)
        _target = State(initialValue: target)
        _mapping = State(initialValue: SpatialMapping(floorY: floorY))
        _learnedNorth = State(initialValue: north ?? NorthEstimate())
        northAtStart = north?.samples ?? 0
        if case .live = source {
            _stage = State(initialValue: .aligned)
        } else {
            _stage = State(initialValue: .recognizing)
        }
        if let initialTrade, initialTrade.placesItems {
            _trade = State(initialValue: initialTrade)
            _typeId = State(initialValue: Catalog.items(for: initialTrade).first?.id ?? "el.so1")
        }
    }

    private var settings: TradeSettings { settingsStore.settings }
    private var trades: [Trade] { Trade.allCases.filter(\.placesItems) }
    private var selected: PlanItem? { selectedId.flatMap { design.item($0) } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                ARPlacementView(session: session, plan: plan, mapping: mapping, design: design,
                                selectedId: selectedId, target: target, showModel: stage == .aligned,
                                aligning: stage == .corners && alignResult == nil, marks: alignTaps.map(\.point),
                                onTap: handle, onTracking: trackingChanged, onAlignTap: alignTap)
                    .ignoresSafeArea()
            } else if let loadError {
                ContentUnavailableView(tr("Camera unavailable", "الكاميرا غير متاحة"), systemImage: "camera.metering.unknown",
                                       description: Text(loadError))
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
            Image(systemName: "plus.viewfinder").font(.system(size: 30, weight: .light)).foregroundStyle(.white.opacity(0.7))
                .allowsHitTesting(false)
            VStack(spacing: 8) {
                topBar
                targetBar
                if let message = tracking.message, session != nil, stage != .recognizing {
                    Label(message, systemImage: "viewfinder")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.white)
                }
                if stage == .aligned, refineBase != nil, !floorFromTaps {
                    Label(lockText, systemImage: lockedWalls > 0 ? "checkmark.seal.fill" : "rectangle.portrait.and.arrow.forward")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background((lockedWalls > 0 ? Color.green : Color.blue).opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                }
                if stage == .aligned, floorFromTaps {
                    Label(tr("Point at the floor for a moment so the heights are exact", "وجّه الكاميرا إلى الأرضية لحظة لتكون الارتفاعات دقيقة"),
                          systemImage: "arrow.down.to.line")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.blue.opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                }
                Spacer()
                switch stage {
                case .recognizing:
                    recognizingCard
                case .corners:
                    cornersCard
                case .aligned:
                    if let item = selected { selectedCard(item) }
                    panel
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .toast($toast)
        .placementDialogs(pending: $pending, plan: plan, design: design, settings: settings, place: place)
        .sheet(isPresented: $showPicker) {
            ItemPickerSheet(trade: $trade, status: $status) { id in typeId = id; showPicker = false }
        }
        .sheet(isPresented: $choosingTarget) {
            CameraTargetSheet(plan: plan, target: target, confirmTitle: tr("Record here", "سجّل هنا")) { t in
                target = t
                choosingTarget = false
            }
        }
        .onChange(of: design) { _, value in onSave(value) }
        .onChange(of: trade) { _, t in
            if Catalog.item(typeId).trade != t, let first = Catalog.items(for: t).first { typeId = first.id }
        }
        .task { start() }
        .onDisappear {
            compass.stop()
            if ownsSession { session?.pause() }
            if let torchToken { TorchController.shared.detach(torchToken) }
        }
        .onReceive(alignTimer) { _ in tickAlign() }
        .onChange(of: session != nil) { _, ready in
            guard ready, torchToken == nil, let s = session else { return }
            torchToken = TorchController.shared.attach { s.currentFrame }
        }
        .keepsScreenAwake()
        .coolsWhileOpen()
        .statusBarHidden()
    }

    // MARK: - Session

    private func start() {
        guard session == nil else { return }
        switch source {
        case .live(let s):
            session = s
            stage = .aligned
            compass.start()
        case .saved(let url, let cameraMap):
            guard ARWorldTrackingConfiguration.isSupported else {
                loadError = tr("This device does not support world tracking.", "هذا الجهاز لا يدعم تتبع المكان.")
                return
            }
            let s = ARSession()
            ownsSession = true
            compass.start()
            let config = ARWorldTrackingConfiguration()
            config.planeDetection = [.horizontal, .vertical]
            // The camera's own room map (today's light and furniture) knows where the plan is; rooms added on the scan's
            // map since then make that one newer
            var map: ARWorldMap?
            if (Self.modified(cameraMap) ?? .distantPast) > (Self.modified(url) ?? .distantPast),
               let camera = cameraMap.flatMap(Self.loadMap),
               let anchor = camera.anchors.first(where: { $0.name == Self.planAnchorName }) {
                map = camera
                cameraMapPlan = SpatialMapping(anchor: anchor.transform)
            } else {
                map = url.flatMap(Self.loadMap)
            }
            if let map {
                // First a few seconds to recognise the saved room map; then two corners of a wall
                config.initialWorldMap = map
                s.run(config, options: [.resetTracking, .removeExistingAnchors])
                session = s
                tracking = .relocalizing
                stage = .recognizing
                recognizeStart = Date()
            } else {
                s.run(config, options: [.resetTracking, .removeExistingAnchors])
                session = s
                tracking = .initializing
                startCorners(fresh: false)
            }
        }
    }

    // MARK: - Lining up with the plan

    private func trackingChanged(_ info: TrackingInfo) {
        tracking = info
        guard stage == .recognizing, info == .ready else { return }
        if let saved = cameraMapPlan {
            // The camera's room map: its anchor (as ARKit has it now) says where the plan is, and the walls refine it
            let anchor = session?.currentFrame?.anchors.first { $0.name == Self.planAnchorName }
            let m = anchor.map { SpatialMapping(anchor: $0.transform) } ?? saved
            mapping = m
            planAnchor = anchor
            anchorMapping = anchor == nil ? nil : m
            if anchor == nil { setMapping(m) }
            refineBase = m.placement
        } else {
            // The scan's room map: the plan lies as it was scanned
            setMapping(SpatialMapping(floorY: floorY))
            refineBase = nil
        }
        lockedWalls = 0
        stage = .aligned
        trusted = true
        sessionNorth = NorthEstimate()
        pendingNorth = NorthEstimate()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toast = ToastMessage(text: tr("Room recognised", "تم التعرّف على الغرفة"))
    }

    private func tickAlign() {
        guard let session, let frame = session.currentFrame else { return }
        ticks += 1
        let t = frame.camera.transform
        if stage != .aligned {
            let f = -t.columns.2
            let flat = Vec2(Double(f.x), Double(-f.z))
            cameraDirection = flat.length > 0.3 ? flat.normalized : nil
        }
        if ticks % 2 == 0, let reading = compass.north(camera: t) {
            sessionNorth.add(angle: reading.angle, weight: reading.weight)
            if stage == .aligned {
                if trusted { learnedNorth.add(angle: reading.angle - mapping.placement.yaw, weight: reading.weight) }
            } else {
                pendingNorth.add(angle: reading.angle, weight: reading.weight)
            }
        }
        switch stage {
        case .recognizing:
            if Date().timeIntervalSince(recognizeStart) > Self.recognizeSeconds { startCorners(fresh: true) }
        case .corners:
            autoPickWall()
        case .aligned:
            followAnchor(frame)
            if floorFromTaps, let y = Self.floorHeight(frame) {
                var m = mapping
                m.floorY = y
                setMapping(m)
                floorFromTaps = false
            }
            if ticks % 4 == 0 { lockOnWalls(frame) }
            if ticks % 8 == 0 { saveCameraMap(frame) }
        }
    }

    /// Puts the plan here, and its ARKit anchor with it
    private func setMapping(_ m: SpatialMapping) {
        mapping = m
        guard ownsSession, let session else { return }
        if let planAnchor { session.remove(anchor: planAnchor) }
        let anchor = ARAnchor(name: Self.planAnchorName, transform: m.anchorTransform)
        session.add(anchor: anchor)
        planAnchor = anchor
        anchorMapping = m
    }

    /// ARKit moved the plan's anchor as it corrected its picture of the room: the plan (and where locking starts) moves too
    private func followAnchor(_ frame: ARFrame) {
        guard let id = planAnchor?.identifier, let set = anchorMapping,
              let anchor = frame.anchors.first(where: { $0.identifier == id }) else { return }
        let now = SpatialMapping(anchor: anchor.transform)
        let d = now.placement.difference(set.placement)
        guard d.shift > 0.005 || d.turn > 0.002 || abs(now.floorY - set.floorY) > 0.005 else { return }
        let delta = now.placement.after(set.placement.inverted)
        refineBase = refineBase.map { delta.after($0) }
        mapping = now
        anchorMapping = now
    }

    /// Every wall face, from each of its rooms
    private var planFaces: [WallFace] {
        plan.walls.flatMap { w -> [WallFace] in
            let rooms = w.roomIds.compactMap { plan.room($0) }
            return rooms.isEmpty ? [SpatialAlign.face(of: w)] : rooms.map { SpatialAlign.face(of: w, in: $0) }
        }
    }

    /// Locks the plan on the real wall surfaces ARKit found: about a centimetre, where the tapped corners are a few off
    private func lockOnWalls(_ frame: ARFrame) {
        guard let base = refineBase else { return }
        let seen = frame.anchors.compactMap { ($0 as? ARPlaneAnchor).flatMap { SpatialAlign.SeenWall($0, floorY: mapping.floorY) } }
        guard !seen.isEmpty else { return }
        let c = frame.camera.transform.columns.3
        guard let r = SpatialAlign.refine(base, faces: planFaces, seen: seen, camera: Vec2(Double(c.x), Double(-c.z))) else { return }
        if lockedWalls == 0 {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toast = ToastMessage(text: tr("Locked on the real wall: the elements stay put", "تم التثبيت على الحائط الحقيقي: العناصر ثابتة في مكانها"))
        }
        lockedWalls = r.walls
        let d = r.placement.difference(mapping.placement)
        guard d.shift > 0.01 || d.turn > 0.005 else { return }
        setMapping(SpatialMapping(floorY: mapping.floorY, placement: r.placement))
    }

    private var lockText: String {
        switch lockedWalls {
        case 0: tr("Point at a wall for a moment to lock the plan on it", "وجّه الكاميرا إلى حائط لحظة ليثبت المخطط عليه")
        case 1: tr("Locked on a real wall", "مثبّت على حائط حقيقي")
        case 2: tr("Locked on 2 real walls", "مثبّت على حائطين حقيقيين")
        default: tr("Locked on \(lockedWalls) real walls", "مثبّت على \(lockedWalls) حوائط حقيقية")
        }
    }

    /// Saves this session's room map with the plan's anchor in it, once lined up well (and again as more walls lock):
    /// next time the camera recognises the room by itself. The scan's own map is left as it is.
    private func saveCameraMap(_ frame: ARFrame) {
        guard case .saved(_, let url?) = source, ownsSession, let session, !savingMap, trusted, planAnchor != nil,
              Date().timeIntervalSince(lastMapSave) > 10 else { return }
        // Recognised by the scan's map: exact already. Lined up by corners: once a real wall locks it.
        let walls = refineBase == nil ? 1 : lockedWalls
        guard walls > savedMapWalls else { return }
        switch frame.worldMappingStatus {
        case .mapped, .extending: break
        default: return
        }
        savingMap = true
        session.getCurrentWorldMap { map, _ in
            DispatchQueue.global(qos: .utility).async {
                var ok = false
                if let map, map.anchors.contains(where: { $0.name == Self.planAnchorName }),
                   let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) {
                    ok = (try? data.write(to: url, options: .atomic)) != nil
                }
                DispatchQueue.main.async {
                    savingMap = false
                    lastMapSave = Date()
                    if ok { savedMapWalls = walls }
                }
            }
        }
    }

    private static func modified(_ url: URL?) -> Date? {
        url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
    }

    private static func loadMap(_ url: URL) -> ARWorldMap? {
        guard FileManager.default.fileExists(atPath: url.path), let data = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }

    /// Walls to line up on: the chosen room's, else every wall
    private var alignWalls: [FloorPlanData.Wall] {
        if let room = target.room(in: plan) { return plan.walls.filter { $0.roomIds.contains(room.id) } }
        return plan.walls
    }

    /// The plan's turn in this session, from north on the plan and the compass now
    private var expectedYaw: Double? {
        guard learnedNorth.isReliable, let onPlan = learnedNorth.angle,
              sessionNorth.samples >= 4, sessionNorth.spreadDegrees <= 35, let now = sessionNorth.angle else { return nil }
        return SpatialAlign.expectedYaw(northOnPlan: onPlan, northInSession: now)
    }

    /// Where the camera looks on the plan, while lining up (known from north)
    private var cameraPlanDirection: Vec2? {
        guard let d = cameraDirection, let yaw = expectedYaw else { return nil }
        return PlanPlacement(yaw: yaw).inverseDirection(d)
    }

    /// Without the saved map (or not recognised in time): a fresh session, then two corners of a wall
    private func startCorners(fresh: Bool) {
        if fresh, ownsSession, let session {
            let config = ARWorldTrackingConfiguration()
            config.planeDetection = [.horizontal, .vertical]
            session.run(config, options: [.resetTracking, .removeExistingAnchors])
            tracking = .initializing
            sessionNorth = NorthEstimate()
            pendingNorth = NorthEstimate()
            planAnchor = nil
            anchorMapping = nil
            refineBase = nil
            lockedWalls = 0
            cameraMapPlan = nil
        }
        previousMapping = stage == .aligned ? mapping : nil
        stage = .corners
        alignTaps = []
        alignResult = nil
        if let id = target.wallId {
            pickWall(id)
        } else if alignFace.map({ f in !alignWalls.contains { $0.id == f.wallId } }) ?? true {
            let longest = alignWalls.filter { $0.length >= 0.6 }.max { $0.length < $1.length } ?? alignWalls.first
            if let longest { pickWall(longest.id) }
            wallPicked = false
        }
    }

    /// The wall to tap, seen from the chosen room (or, for a wall between two rooms, from the side the camera is on)
    private func pickWall(_ id: String) {
        guard let w = plan.wall(id) else { return }
        let rooms: [FloorPlanData.Room] = target.room(in: plan).map { [$0] } ?? w.roomIds.compactMap { plan.room($0) }
        var room = rooms.first
        if rooms.count > 1, let dir = cameraPlanDirection {
            room = rooms.max { SpatialAlign.face(of: w, in: $0).outward.dot(dir) < SpatialAlign.face(of: w, in: $1).outward.dot(dir) }
        }
        alignFace = SpatialAlign.face(of: w, in: room)
        wallPicked = true
        alignTaps = []
    }

    private func nextWall() {
        let walls = alignWalls.filter { $0.length >= 0.3 }
        guard !walls.isEmpty else { return }
        let i = walls.firstIndex { $0.id == alignFace?.wallId } ?? -1
        pickWall(walls[(i + 1) % walls.count].id)
    }

    /// With north known: the wall the camera faces, until a wall is chosen by hand or a corner tapped
    private func autoPickWall() {
        guard !wallPicked, alignTaps.isEmpty, let yaw = expectedYaw, let d = cameraDirection else { return }
        var faces: [WallFace] = []
        for w in alignWalls {
            let rooms: [FloorPlanData.Room] = target.room(in: plan).map { [$0] } ?? w.roomIds.compactMap { plan.room($0) }
            if rooms.isEmpty { faces.append(SpatialAlign.face(of: w)) }
            for r in rooms { faces.append(SpatialAlign.face(of: w, in: r)) }
        }
        guard let best = SpatialAlign.facingWall(faces, cameraDirection: d, yaw: yaw), best.off < 0.8 else { return }
        if alignFace != best.face { alignFace = best.face }
    }

    private func alignTap(_ point: SIMD3<Float>?, _ x: CGFloat) {
        guard stage == .corners, alignResult == nil else { return }
        guard tracking == .ready || tracking == .tooFast else {
            toast = ToastMessage(text: tracking.message ?? "", isError: true)
            return
        }
        guard alignFace != nil else {
            toast = ToastMessage(text: tr("Choose the wall on the small plan", "اختر الحائط من المخطط الصغير"), isError: true)
            return
        }
        guard let point else {
            toast = ToastMessage(text: tr("Aim at the corner where the two walls meet", "وجّه الكاميرا إلى الركن حيث يلتقي الحائطان"), isError: true)
            return
        }
        alignTaps.append(AlignTap(point: point, x: x))
        feedback()
        if alignTaps.count == 2 { finishCorners() }
    }

    private func finishCorners() {
        guard let face = alignFace, alignTaps.count == 2 else { return }
        let a = SpatialMapping.flat(alignTaps[0].point), b = SpatialMapping.flat(alignTaps[1].point)
        guard (b - a).length > 0.3 else {
            alignTaps = []
            toast = ToastMessage(text: tr("Those taps are too close: tap the two ends of the wall", "الضغطتان متقاربتان: اضغط على طرفي الحائط"), isError: true)
            return
        }
        // Left and right as the person sees them: standing in the room, they are on the right of left → right
        var left = a, right = b
        if let c = session?.currentFrame?.camera.transform.columns.3 {
            let camera = Vec2(Double(c.x), Double(-c.z))
            let u = b - a, v = camera - a
            if u.x * v.y - u.y * v.x > 0 { (left, right) = (b, a) }
        } else if alignTaps[1].x < alignTaps[0].x {
            (left, right) = (b, a)
        }
        let result = SpatialAlign.align(face: face, left: left, right: right, expectedYaw: expectedYaw)
        if result.isGood { useAlignment(result, trusted: true) } else { alignResult = result }
    }

    private func useAlignment(_ result: SpatialAlign.Result, trusted good: Bool) {
        var floor = alignTaps.map { Double($0.point.y) }.min() ?? floorY
        floorFromTaps = true
        if let frame = session?.currentFrame, let y = Self.floorHeight(frame) {
            floor = y
            floorFromTaps = false
        }
        setMapping(SpatialMapping(floorY: floor, placement: result.placement))
        refineBase = result.placement
        lockedWalls = 0
        stage = .aligned
        trusted = good
        if good { learnedNorth.merge(pendingNorth.turned(by: -result.placement.yaw)) }
        pendingNorth = NorthEstimate()
        alignTaps = []
        alignResult = nil
        previousMapping = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toast = ToastMessage(text: tr("Lined up with the plan (wall length off by \(Units.cm(abs(result.lengthError))) cm)",
                                      "تمت المطابقة مع المخطط (فرق طول الحائط \(Units.cm(abs(result.lengthError))) سم)"))
    }

    private func cancelRealign() {
        guard let previous = previousMapping else { return }
        setMapping(previous)
        stage = .aligned
        alignTaps = []
        alignResult = nil
        previousMapping = nil
    }

    /// The floor the camera sees: the lowest floor plane ARKit classified, else the lowest wide plane well below the phone
    private static func floorHeight(_ frame: ARFrame) -> Double? {
        let cameraY = frame.camera.transform.columns.3.y
        var classified: Float?
        var other: Float?
        for case let plane as ARPlaneAnchor in frame.anchors where plane.alignment == .horizontal {
            let y = (plane.transform * SIMD4<Float>(plane.center, 1)).y
            let area = plane.planeExtent.width * plane.planeExtent.height
            guard area >= 0.25, y < cameraY - 0.4 else { continue }
            if case .floor = plane.classification {
                classified = min(classified ?? y, y)
            } else if y < cameraY - 0.9 {
                other = min(other ?? y, y)
            }
        }
        return (classified ?? other).map { Double($0) }
    }

    // MARK: - Lining up: cards

    private var recognizingCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Recognising the room…", "جاري التعرّف على الغرفة…")).font(.subheadline.weight(.semibold))
                    Text(tr("Point at its walls and corners. If it isn’t recognised in a few seconds, you line it up with two taps.",
                            "وجّه الكاميرا إلى حوائطها وأركانها. لو لم يتعرّف عليها خلال ثوانٍ، تطابقها بضغطتين."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Button {
                startCorners(fresh: true)
            } label: {
                Label(tr("Line up now with 2 taps", "طابق الآن بضغطتين"), systemImage: "hand.tap")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var cornersCard: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AlignMiniMap(plan: plan, walls: alignWalls, face: alignFace,
                             north: learnedNorth.isReliable ? learnedNorth.unit : nil,
                             camera: cameraPlanDirection, onPick: pickWall)
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Line up with the plan", "مطابقة المكان مع المخطط")).font(.subheadline.weight(.semibold))
                    Text(tr("Face the orange wall and tap its two ends, where it meets the walls beside it (low, near the floor).",
                            "واجه الحائط البرتقالي واضغط على طرفيه حيث يلتقي بالحائطين المجاورين (في الأسفل قرب الأرضية)."))
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    if let hint = turnHint {
                        Label(hint.text, systemImage: hint.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(hint.ok ? Color.green : Color.orange)
                    }
                    if let side = wallSideText {
                        Text(side).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(tr("Taps: \(alignTaps.count) of 2", "الضغطات: \(alignTaps.count) من 2"))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
                Spacer(minLength: 0)
            }
            if let result = alignResult {
                resultWarning(result)
            } else {
                HStack {
                    Button(tr("Other wall", "حائط آخر")) { nextWall() }
                        .buttonStyle(.bordered)
                    if !alignTaps.isEmpty {
                        Button(tr("Undo tap", "تراجع عن الضغطة")) { alignTaps.removeLast() }
                            .buttonStyle(.bordered)
                    }
                    Spacer()
                    if previousMapping != nil {
                        Button(tr("Cancel", "إلغاء")) { cancelRealign() }
                            .buttonStyle(.bordered)
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Which way to turn to face the orange wall, from north
    private var turnHint: (text: String, icon: String, ok: Bool)? {
        guard let face = alignFace, let yaw = expectedYaw, let d = cameraDirection else { return nil }
        let turn = SpatialAlign.turn(toFace: face, cameraDirection: d, yaw: yaw) * 180 / .pi
        if abs(turn) <= 25 { return (tr("You are facing it", "أنت تواجهه"), "checkmark.circle.fill", true) }
        let deg = Int(abs(turn).rounded())
        return turn > 0 ? (tr("Turn left about \(deg)°", "استدر لليسار حوالي \(deg)°"), "arrow.turn.up.left", false)
                        : (tr("Turn right about \(deg)°", "استدر لليمين حوالي \(deg)°"), "arrow.turn.up.right", false)
    }

    /// The wall's side of the room by the compass, and its length
    private var wallSideText: String? {
        guard let face = alignFace else { return nil }
        let length = Units.meters(face.length)
        guard learnedNorth.isReliable, let bearing = learnedNorth.bearing(of: face.outward) else {
            return tr("\(length) m long · north is learnt as you use the camera", "طوله \(length) م · يتعلّم التطبيق اتجاه الشمال مع استخدام الكاميرا")
        }
        let side = SpatialAlign.compassName(bearing)
        return tr("The \(side) wall of the room · \(length) m", "حائط \(side) في الغرفة · \(length) م")
    }

    private func resultWarning(_ r: SpatialAlign.Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(problemText(r), systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(tr("Tap again", "أعد الضغط")) {
                    alignResult = nil
                    alignTaps = []
                }
                .buttonStyle(.borderedProminent)
                Button(tr("Use anyway", "استخدمه على أي حال")) { useAlignment(r, trusted: false) }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
    }

    private func problemText(_ r: SpatialAlign.Result) -> String {
        if abs(r.lengthError) > 0.2, let face = alignFace {
            let found = Units.meters(face.length + r.lengthError)
            let planned = Units.meters(face.length)
            return tr("Your taps are \(found) m apart but this wall is \(planned) m. Maybe it is another wall, or a tap missed the corner.",
                      "المسافة بين ضغطتيك \(found) م لكن هذا الحائط \(planned) م. ربما هو حائط آخر، أو أن ضغطة لم تصب الركن.")
        }
        let off = Int(abs((r.northError ?? 0) * 180 / .pi).rounded())
        return tr("North says this is another wall (about \(off)° off). Choose the wall you are facing.",
                  "اتجاه الشمال يقول إنه حائط آخر (فرق حوالي \(off)°). اختر الحائط الذي تواجهه.")
    }

    // MARK: - Placing

    private func handle(_ hits: [PlacementHit]) {
        guard stage == .aligned else { return }
        guard tracking == .ready || tracking == .tooFast else {
            toast = ToastMessage(text: tracking.message ?? "", isError: true); return
        }
        if case .item(let id)? = hits.first {
            selectedId = selectedId == id ? nil : id
            return
        }
        selectedId = nil
        let item = Catalog.item(typeId)
        switch item.mount {
        case .wall:
            let wallHit = hits.lazy.compactMap { h -> (id: String, point: Vec3)? in
                if case .wall(let id, let p) = h, let w = plan.wall(id), target.accepts(wall: w) { return (id, p) }
                return nil
            }.first
            guard let wallHit, let wall = plan.wall(wallHit.id) else {
                if target.isAnywhere {
                    toast = ToastMessage(text: tr("Aim at the wall and tap the element's real position", "وجّه الكاميرا إلى الحائط واضغط على مكان العنصر الحقيقي"), isError: true)
                } else {
                    toast = ToastMessage(text: tr("Aim at \(target.title(in: plan)) (highlighted) and tap the element's real position",
                                                  "وجّه الكاميرا إلى \(target.title(in: plan)) (المظلل) واضغط على مكان العنصر الحقيقي"), isError: true)
                }
                return
            }
            let offset = PlacementEngine.offset(of: wallHit.point.xy, on: wall)
            let (draft, question) = PlacementEngine.begin(typeId: item.id, status: status, wall: wall, tapOffset: offset,
                                                          tapHeight: wallHit.point.z, design: design, plan: plan, settings: settings, source: "camera")
            if let question { pending = PendingPlacement(draft: draft, question: question) } else { place(draft) }
        case .ceiling, .floor:
            let point: Vec3? = hits.lazy.compactMap { h -> Vec3? in
                switch h {
                case .ceiling(let p) where item.mount == .ceiling && target.accepts(point: p.xy, plan: plan): return p
                case .floor(let p) where item.mount == .floor && target.accepts(point: p.xy, plan: plan): return p
                default: return nil
                }
            }.first
            guard let point else {
                toast = ToastMessage(text: item.mount == .ceiling ? tr("Aim at the ceiling", "وجّه الكاميرا إلى السقف")
                                     : tr("Aim at the floor", "وجّه الكاميرا إلى الأرضية"), isError: true)
                return
            }
            var element = PlacementEngine.makeFreeItem(typeId: item.id, status: status, at: point.xy, design: design, plan: plan, source: "camera")
            if let room = target.roomId(for: nil, plan: plan) { element.roomId = room }
            design.put(element)
            added.append(element.id)
            feedback()
            toast = ToastMessage(text: PlacementText.added(element, notes: []))
        }
    }

    private func place(_ draft: PlacementDraft) {
        switch PlacementEngine.finalize(draft, design: design, plan: plan, settings: settings) {
        case .success(let placed):
            var element = placed
            // On a wall two rooms share, the element goes into the chosen room
            if let room = target.roomId(for: element.wallId.flatMap { plan.wall($0) }, plan: plan) { element.roomId = room }
            var d = design
            PlacementEngine.commit(element, into: &d, partner: draft.groupWith)
            design = d
            added.append(element.id)
            feedback()
            toast = ToastMessage(text: PlacementText.added(element, notes: draft.notes))
        case .failure(let error):
            toast = ToastMessage(text: error.message, isError: true)
        }
    }

    private func feedback() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }

    private func undoLast() {
        guard let id = added.popLast() else { return }
        let code = design.item(id)?.code ?? ""
        design.removeItem(id)
        toast = ToastMessage(text: tr("\(code) removed", "تم حذف \(code)"))
    }

    private func close() {
        onSave(design)
        if learnedNorth.samples > northAtStart { onNorth?(learnedNorth) }
        if let onClose { onClose() } else { dismiss() }
    }

    // MARK: - Overlay

    private var topBar: some View {
        HStack {
            Button { close() } label: {
                Label(tr("Done", "تم"), systemImage: "checkmark").font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            Text(tr("\(added.count) recorded", "تم تسجيل \(added.count)"))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
            Spacer()
            if stage == .aligned {
                Button { startCorners(fresh: false) } label: {
                    Image(systemName: "camera.viewfinder").font(.headline)
                        .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(tr("Line up again", "إعادة المطابقة"))
            }
            TorchButton()
            Button { undoLast() } label: {
                Image(systemName: "arrow.uturn.backward").font(.headline)
                    .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
            }
            .disabled(added.isEmpty)
            .accessibilityLabel(tr("Undo last", "تراجع عن الأخير"))
        }
        .foregroundStyle(.primary)
    }

    /// Where taps count, and the button to change it
    private var targetBar: some View {
        Button { choosingTarget = true } label: {
            HStack(spacing: 8) {
                Image(systemName: target.isAnywhere ? "scope" : "mappin.and.ellipse")
                Text(target.title(in: plan)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(tr("Change", "تغيير")).font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.25), in: Capsule())
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private func selectedCard(_ item: PlanItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.catalog.icon).foregroundStyle(item.color)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.code) · \(item.catalog.title)").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(tr("height \(Units.cm(item.position.z)) cm", "ارتفاع \(Units.cm(item.position.z)) سم")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(item.status == .existing ? tr("Make proposed", "اجعله مقترح") : tr("Mark existing", "اجعله قائم")) {
                var copy = item
                copy.status = item.status == .existing ? .proposed : .existing
                design.put(copy)
            }
            .buttonStyle(.bordered).font(.caption)
            Button(role: .destructive) { design.removeItem(item.id); selectedId = nil } label: { Image(systemName: "trash") }
                .buttonStyle(.bordered)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var panel: some View {
        VStack(spacing: 8) {
            HStack {
                Text(tr("Tap the real position of:", "اضغط على المكان الحقيقي لـ:")).font(.caption).foregroundStyle(.secondary)
                Text(Catalog.item(typeId).title).font(.caption.weight(.semibold))
                Spacer()
                Button { withAnimation { expanded.toggle() } } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                }
            }
            .padding(.horizontal, 4)
            if expanded {
                TradeBarFiltered(selection: $trade, trades: trades)
                HStack {
                    StatusPicker(status: $status)
                    Button { showPicker = true } label: { Image(systemName: "square.grid.2x2") }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal)
                ItemPalette(trade: trade, selection: $typeId)
            }
        }
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
