import SwiftUI

/// What the lighting screen works on: the project's elements, the switches and the time of day, and the light worked out
@MainActor
final class LightingModel: ObservableObject {
    /// How the scene is shown, the same for every project
    struct Show: Codable, Equatable {
        var gain = 1.0
        var ceiling = false
        var halo = true
        var cones = false
    }

    let projectId: UUID
    let plan: FloorPlanData
    let stage = LightStage()

    @Published private(set) var design: TradeDesign
    @Published private(set) var circuits: LightingCircuits
    @Published var state: LightingState {
        didSet { if state != oldValue { stateChanged(oldValue) } }
    }
    @Published var show: Show {
        didSet { if show != oldValue { showChanged(oldValue) } }
    }
    @Published var map = false {
        didSet { if map != oldValue { redraw(); markLamps() } }
    }
    @Published private(set) var progress = 0.0
    @Published private(set) var rooms: [LightBaker.RoomLight] = []
    @Published private(set) var inside = false
    @Published var toast: ToastMessage?
    /// A lamp was tapped in the scene
    var onLamp: (UUID) -> Void = { _ in }
    /// A button with no lamps was tapped
    var onEmptyButton: (UUID, Int) -> Void = { _, _ in }

    private let worker = LightWorker()
    private let folder: URL
    private let save: (TradeDesign) -> Void
    private var beams: [LightBaker.Beam] = []
    private var starting: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    /// The elements as they were last saved
    private var saved: TradeDesign

    init(project: Project, folder: URL, save: @escaping (TradeDesign) -> Void) {
        projectId = project.id
        plan = project.plan
        self.folder = folder
        self.save = save
        var design = project.design
        var state = LightingState()
        state.hour = 16
        if let data = UserDefaults.standard.data(forKey: Self.stateKey(project.id)),
           let kept = try? JSONDecoder().decode(LightingState.self, from: data) { state = kept }
        var show = Show()
        if let data = UserDefaults.standard.data(forKey: Self.showKey),
           let kept = try? JSONDecoder().decode(Show.self, from: data) { show = kept }
        if let screen = DemoMode.screen, screen.hasPrefix("light") {
            design = RoutePlanner.run(project.plan, design: design, trade: .electrical, settings: WiringSettings()).design
            state = LightingState()
            state.hour = screen.hasSuffix("day") ? 15 : 21
        }
        self.design = design
        saved = design
        self.state = state
        self.show = show
        circuits = LightingCircuits.build(design)

        stage.showCeilings(show.ceiling)
        stage.onTap = { [weak self] hits in self?.tapped(hits) }
        worker.onMesh = { [weak self] mesh in MainActor.assumeIsolated { self?.take(mesh) } }
        worker.onBeams = { [weak self] beams in MainActor.assumeIsolated { self?.take(beams) } }
        worker.onPicture = { [weak self] colors, sky, progress in MainActor.assumeIsolated { self?.take(colors, sky, progress) } }
        worker.onProgress = { [weak self] progress in MainActor.assumeIsolated { self?.progress = progress } }
        worker.onReport = { [weak self] rooms in MainActor.assumeIsolated { self?.rooms = rooms } }
    }

    private static func stateKey(_ id: UUID) -> String { "lighting." + id.uuidString }

    /// The switches and the time of day as they were left in the lighting view
    static func savedState(_ id: UUID) -> LightingState {
        guard let data = UserDefaults.standard.data(forKey: stateKey(id)),
              let kept = try? JSONDecoder().decode(LightingState.self, from: data) else { return LightingState() }
        return kept
    }
    private static let showKey = "lighting.view"

    // MARK: - The work

    private var order: LightWorker.Order {
        LightWorker.Order(design: design, state: state, look: LightPainter.Look(gain: show.gain, map: map))
    }

    func open() {
        IESLibrary.shared.useProject(folder)
        start()
    }

    func start() {
        worker.start(plan, photometry: IESLibrary.shared.photometry, points: 80_000, order: order)
    }

    func stop() {
        starting?.cancel()
        worker.stop()
        saveNow()
    }

    private func redraw() { worker.change(order) }

    private func take(_ mesh: LightMesh) {
        stage.load(mesh, plan: plan)
        if DemoMode.screen == "lightmap" { map = true }
        if DemoMode.screen?.hasPrefix("lightin") == true, let room = plan.rooms.first { enter(room.id) }
    }

    private func take(_ beams: [LightBaker.Beam]) {
        self.beams = beams
        markLamps()
    }

    private func take(_ colors: [Data], _ sky: DrawingColor, _ progress: Double) {
        stage.paint(colors, sky: map ? DrawingColor(0.04, 0.05, 0.08) : sky)
        self.progress = progress
    }

    private func stateChanged(_ old: LightingState) {
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.stateKey(projectId)) }
        redraw()
        // Only the time of day moves while it is slid
        if state.off != old.off || state.levels != old.levels || state.needsRuns != old.needsRuns { markLamps() }
    }

    private func showChanged(_ old: Show) {
        if let data = try? JSONEncoder().encode(show) { UserDefaults.standard.set(data, forKey: Self.showKey) }
        if show.ceiling != old.ceiling { stage.showCeilings(show.ceiling) }
        if show.gain != old.gain { redraw() }
        if show.halo != old.halo || show.cones != old.cones { markLamps() }
    }

    /// Glows around the lamps that are on, and the dots of the switches
    private func markLamps() {
        let levels = circuits.levels(state, design: design)
        var lamps: [LightStage.Lamp] = []
        for item in design.items where item.isLamp {
            let spec = item.lightSpec
            let color = (DrawingColor(hex: spec.swatch) ?? DrawingColor(1, 1, 1)).ui
            lamps.append(LightStage.Lamp(id: item.id, level: levels[item.id] ?? 0, color: color, lumens: spec.lumens, beam: spec.beam, shape: spec.shape,
                                         onCeiling: item.catalog.mount == .ceiling))
        }
        var dots: [LightStage.SwitchDot] = []
        for s in circuits.switches {
            guard let item = design.item(s.id) else { continue }
            let n = item.wallId.flatMap { plan.wall($0)?.outward } ?? Vec2(0, 0)
            let at = Vec3(item.position.x - n.x * 0.03, item.position.y - n.y * 0.03, item.position.z)
            let on = s.gangs.contains { gang in gang.contains { (levels[$0] ?? 0) > 0 } }
            dots.append(LightStage.SwitchDot(id: s.id, at: at, isOn: on))
        }
        stage.setLamps(lamps, beams: beams, switches: dots, halo: show.halo, cones: show.cones, hidden: map)
    }

    // MARK: - Changing the project

    func change(_ edit: (inout TradeDesign) -> Void) {
        var d = design
        edit(&d)
        guard d != design else { return }
        design = d
        circuits = LightingCircuits.build(d)
        markLamps()
        starting?.cancel()
        starting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { self?.start() }
        }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    /// The elements, for screens that change them
    var editable: Binding<TradeDesign> {
        Binding(get: { self.design }, set: { new in self.change { $0 = new } })
    }

    private func saveNow() {
        saving?.cancel()
        saving = nil
        guard !DemoMode.isActive, design != saved else { return }
        saved = design
        save(design)
    }

    func setLight(_ ids: [UUID], _ edit: (inout LightSpec) -> Void) {
        change { d in
            for id in ids {
                guard var item = d.item(id) else { continue }
                var spec = item.lightSpec
                edit(&spec)
                item.light = spec
                d.put(item)
            }
        }
    }

    func resetLight(_ id: UUID) {
        change { d in
            guard var item = d.item(id) else { return }
            item.resetLight()
            d.put(item)
        }
    }

    /// Gives a lamp's light to the others of its type
    func share(_ id: UUID, inRoom: Bool) {
        guard let item = design.item(id) else { return }
        let spec = item.lightSpec
        let others = design.items.filter { $0.id != id && $0.typeId == item.typeId && (!inRoom || $0.roomId == item.roomId) }
        setLight(others.map(\.id)) { s in
            let choice = s.choice
            s = spec
            s.choice = choice
        }
        toast = ToastMessage(text: tr("Applied to \(others.count) lamps", "تم التطبيق على \(others.count) لمبة"))
    }

    func layRuns(_ settings: WiringSettings) {
        let out = RoutePlanner.run(plan, design: design, trade: .electrical, settings: settings)
        change { $0 = out.design }
        toast = ToastMessage(text: RunsListView.outcomeText(out), isError: out.made == 0)
    }

    // MARK: - Switches

    func isOn(_ id: UUID, _ gang: Int) -> Bool { !state.off.contains(LightingCircuits.key(id, gang)) }

    func flip(_ id: UUID, _ gang: Int) {
        let key = LightingCircuits.key(id, gang)
        if state.off.contains(key) { state.off.remove(key) } else { state.off.insert(key) }
    }

    func turnAll(on: Bool) {
        var off = Set<String>()
        if !on {
            var seen = Set<UUID>()
            for s in circuits.switches {
                // One end of a two-way pair is enough
                if s.partners.contains(where: { seen.contains($0) }) { continue }
                seen.insert(s.id)
                for g in s.gangs.indices { off.insert(LightingCircuits.key(s.id, g)) }
            }
        }
        state.off = off
    }

    /// How strongly each lamp shines now
    var levels: [UUID: Double] { circuits.levels(state, design: design) }

    var anyOn: Bool { levels.values.contains { $0 > 0 } }

    // MARK: - Looking about

    func enter(_ roomId: String) {
        guard let room = plan.room(roomId) else { return }
        let c = Geo.centroid(room.floorPolygon)
        // From a corner, a step in
        var at = c
        var far = 0.0
        for p in room.floorPolygon {
            let q = p + (c - p) * 0.28
            let d = (q - c).length
            if d > far, Geo.pointInPolygon(q, room.floorPolygon) {
                far = d
                at = q
            }
        }
        inside = true
        stage.stand(at, look: far > 0.05 ? c : Vec2(c.x + 1, c.y))
    }

    func overview() {
        inside = false
        stage.overview()
    }

    private func tapped(_ hits: [LightHit]) {
        for h in hits {
            if h.type == "trade element", let id = UUID(uuidString: h.id), let item = design.item(id) {
                if item.isLightSwitch {
                    tapSwitch(item, at: h.point)
                    return
                }
                if item.isLamp {
                    onLamp(id)
                    return
                }
                continue
            }
            if inside, h.type == "floor" {
                stage.stand(h.point.xy)
                return
            }
            return
        }
    }

    /// The button under the finger
    private func tapSwitch(_ item: PlanItem, at p: Vec3) {
        guard let s = circuits.lightSwitch(item.id) else { return }
        var gang = 0
        if s.gangs.count > 1, let wall = item.wallId.flatMap({ plan.wall($0) }) {
            let n = Vec2(-wall.outward.x, -wall.outward.y)
            let d = Vec2(p.x - item.position.x, p.y - item.position.y)
            let across = d.x * n.y - d.y * n.x
            let width = max(item.resolvedSize.x, 0.05)
            let place = Int(((across / width + 0.5) * Double(s.gangs.count)).rounded(.down))
            gang = min(max(place, 0), s.gangs.count - 1)
        }
        if let problem = s.problem, state.needsRuns {
            toast = ToastMessage(text: item.code + ": " + problem.title, isError: true)
        } else if s.lamps(gang).isEmpty {
            onEmptyButton(item.id, gang)
            return
        }
        flip(item.id, gang)
    }
}
