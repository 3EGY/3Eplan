import ARKit
import SwiftUI

/// Where the camera session comes from: the scan that just finished, or a saved map of the room.
enum ARPlacementSource {
    case live(ARSession)
    case saved(URL)
}

/// Live camera: tap the real switch, socket, basin or light and it is recorded on the plan at that position.
/// Existing elements keep the real height; proposed ones follow the standard heights and rules.
struct ARPlacementScreen: View {
    let plan: FloorPlanData
    let floorY: Double
    let source: ARPlacementSource
    let onSave: (TradeDesign) -> Void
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

    init(plan: FloorPlanData, floorY: Double, source: ARPlacementSource, design: TradeDesign,
         target: PlacementTarget = .anywhere, initialTrade: Trade? = nil,
         onSave: @escaping (TradeDesign) -> Void, onClose: (() -> Void)? = nil) {
        self.plan = plan
        self.floorY = floorY
        self.source = source
        self.onSave = onSave
        self.onClose = onClose
        _design = State(initialValue: design)
        _target = State(initialValue: target)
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
                ARPlacementView(session: session, plan: plan, mapping: SpatialMapping(floorY: floorY), design: design,
                                selectedId: selectedId, target: target, onTap: handle, onTracking: { tracking = $0 })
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
                if let message = tracking.message, session != nil {
                    Label(message, systemImage: "viewfinder")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.white)
                }
                Spacer()
                if let item = selected { selectedCard(item) }
                panel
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
            if ownsSession { session?.pause() }
            if let torchToken { TorchController.shared.detach(torchToken) }
        }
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
        case .saved(let url):
            guard ARWorldTrackingConfiguration.isSupported else {
                loadError = tr("This device does not support world tracking.", "هذا الجهاز لا يدعم تتبع المكان.")
                return
            }
            do {
                let data = try Data(contentsOf: url)
                guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let config = ARWorldTrackingConfiguration()
                config.initialWorldMap = map
                config.planeDetection = [.horizontal, .vertical]
                let s = ARSession()
                s.run(config, options: [.resetTracking, .removeExistingAnchors])
                ownsSession = true
                session = s
                tracking = .relocalizing
            } catch {
                loadError = tr("The saved room map could not be opened. Scan the room again to use the camera.",
                               "تعذّر فتح خريطة الغرفة المحفوظة. امسح الغرفة من جديد لاستخدام الكاميرا.")
            }
        }
    }

    // MARK: - Placing

    private func handle(_ hits: [PlacementHit]) {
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
