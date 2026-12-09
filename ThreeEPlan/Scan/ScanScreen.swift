import RoomPlan
import SwiftUI

struct ScanScreen: View {
    let projectName: String
    /// Set when adding rooms to an existing project
    let extending: ScanExtension?
    var onFinish: (ScanOutput) -> Void

    @StateObject private var controller: ScanController
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCancel = false
    @State private var showCamera = false
    @State private var showJoin = false
    /// Elements recognised by the scan plus those recorded with the camera
    @State private var design: TradeDesign?
    @State private var torchToken: UUID?
    @ObservedObject private var heat = HeatWatcher.shared
    @State private var chargingDismissed = false
    /// North learnt by the camera right after the scan (with the scan's own)
    @State private var cameraNorth: NorthEstimate?

    /// `resuming`: continue a scan saved on the phone
    init(projectName: String, extending: ScanExtension? = nil, resuming: ScanDraft? = nil,
         onFinish: @escaping (ScanOutput) -> Void) {
        self.projectName = projectName
        self.extending = extending
        self.onFinish = onFinish
        _controller = StateObject(wrappedValue: ScanController(projectName: projectName, extending: extending, resuming: resuming))
    }

    var body: some View {
        ZStack {
            if controller.lightPreview {
                // Cooling: the camera picture only, at 30 frames a second, and a 2D sketch instead of the live 3D model
                LightCameraView(session: controller.arSession)
                    .ignoresSafeArea()
            } else {
                RoomCaptureContainer(view: controller.captureView)
                    .ignoresSafeArea()
            }

            VStack(spacing: 10) {
                topBar
                heatBanners
                if let tip { tipBubble(tip) }
                Spacer()
                if controller.lightPreview, controller.phase == .scanning {
                    lightPreviewPanel
                }
                bottomControls
            }
            .padding()

            if controller.phase == .building {
                Color.black.opacity(0.5).ignoresSafeArea()
                ProgressView("Merging rooms and building the model…")
                    .tint(.white)
                    .foregroundStyle(.white)
            }

            if controller.phase == .done, let output = controller.output {
                Color.black.opacity(0.45).ignoresSafeArea()
                ScanDonePanel(output: output, design: design ?? output.design,
                              cameraAvailable: extending == nil && !controller.joinsAtDoor && output.spatial != nil,
                              adding: extending != nil,
                              later: controller.laterRooms,
                              onCamera: { showCamera = true },
                              onOpen: {
                                  if controller.laterRooms != nil { showJoin = true } else { finish(output) }
                              })
                    .padding()
            }
        }
        .background(joinLayer)
        .onAppear {
            updateHeat()
            controller.start()
            let session = controller.arSession
            torchToken = TorchController.shared.attach { session.currentFrame }
        }
        .onDisappear {
            controller.shutdown()
            if let torchToken { TorchController.shared.detach(torchToken) }
        }
        .keepsScreenAwake()
        .coolsWhileOpen()
        .onChange(of: heat.level) { _, level in
            updateHeat()
            // Cool enough during a rest: a tap on the hand, the scan can go on
            if controller.cooling, level <= .warm { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
        .onChange(of: heat.lowPower) { _, _ in updateHeat() }
        .onChange(of: heat.charging) { _, _ in updateHeat() }
        .onChange(of: controller.cooling) { _, resting in heat.resting = resting }
        .onChange(of: controller.phase) { _, phase in
            if phase == .done, let output = controller.output { design = output.design }
        }
        .fullScreenCover(isPresented: $showCamera) {
            if let output = controller.output {
                ARPlacementScreen(plan: output.plan, floorY: output.spatial?.floorY ?? 0, source: .live(controller.arSession),
                                  design: design ?? output.design, north: output.plan.north,
                                  onSave: { design = $0 },
                                  onNorth: { cameraNorth = $0 },
                                  onClose: { showCamera = false; finish(output) })
                    .environmentObject(settingsStore)
            }
        }
        .sheet(isPresented: Binding(get: { controller.phase == .naming }, set: { _ in })) {
            RoomNameSheet(roomNumber: controller.existingRoomCount + controller.roomNames.count + 1,
                          suggested: controller.suggestedName,
                          onConfirm: controller.confirmName,
                          onRescan: controller.rescanLastRoom)
                .presentationDetents([.medium])
                .interactiveDismissDisabled()
        }
        .alert("Scan error", isPresented: Binding(get: { failureMessage != nil }, set: { _ in })) {
            Button("Rescan this room") { controller.retry() }
            Button(controller.keepsProgress ? tr("Save and exit", "احفظ واخرج") : String(localized: "Exit"), role: .cancel) {
                dismiss()
            }
        } message: {
            Text(failureMessage ?? "")
        }
        .confirmationDialog(controller.keepsProgress ? tr("Leave the scan?", "الخروج من المسح؟") : String(localized: "Discard this scan?"),
                            isPresented: $confirmCancel, titleVisibility: .visible) {
            if controller.keepsProgress {
                Button(tr("Save and exit", "احفظ واخرج")) { dismiss() }
                Button(tr("Delete the scan", "احذف المسح"), role: .destructive) {
                    controller.discardDraft()
                    dismiss()
                }
            } else {
                Button("Discard", role: .destructive) {
                    controller.discardDraft()
                    dismiss()
                }
            }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text(exitMessage)
        }
    }

    /// Continuing a scan without its room map: the new rooms are placed at a door shared with the saved rooms
    private var joinLayer: some View {
        Color.clear
            .fullScreenCover(isPresented: $showJoin) {
                if let output = controller.output, let later = controller.laterRooms {
                    RoomAlignScreen(base: output.plan, baseDesign: output.design, output: later,
                                    onMerge: { plan, merged, _ in
                                        var result = output
                                        result.plan = plan
                                        result.design = merged
                                        showJoin = false
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onFinish(result) }
                                    },
                                    onCancel: { showJoin = false })
                }
            }
    }

    private var exitMessage: String {
        let n = controller.savedRoomCount
        guard controller.keepsProgress else { return String(localized: "Rooms you’ve scanned won’t be saved.") }
        if controller.joinsAtDoor {
            return tr("The \(n) saved rooms stay on this phone. Rooms scanned since you continued are not kept.",
                      "الغرف المحفوظة (\(n)) تبقى على الجهاز، أما الغرف الممسوحة بعد الاستكمال فلن تُحفظ.")
        }
        return tr("The \(n) finished rooms stay saved on this phone. Continue the scan later from the projects list.",
                  "الغرف المكتملة (\(n)) تبقى محفوظة على الجهاز، وتقدر تكمل المسح لاحقًا من قائمة المشاريع.")
    }

    private var progressText: String {
        if controller.joinsAtDoor {
            return tr("The new rooms are joined to the saved ones at a door at the end",
                      "الغرف الجديدة تُربط بالمحفوظة عند باب مشترك في النهاية")
        }
        return tr("Saved on this phone · rooms: \(controller.savedRoomCount)",
                  "محفوظ على الجهاز · غرف: \(controller.savedRoomCount)")
    }

    private func finish(_ output: ScanOutput) {
        var result = output
        if let design { result.design = design }
        if let cameraNorth { result.plan.north = cameraNorth }
        onFinish(result)
    }

    private var failureMessage: String? {
        if case .failed(let msg) = controller.phase { return msg }
        return nil
    }

    private func updateHeat() {
        controller.heatChanged(heat.level, lowPower: heat.lowPower, charging: heat.charging)
    }

    private var tip: String? {
        switch controller.phase {
        case .locating:
            if controller.relocatingAfterRest {
                return tr("Cooled down. Slowly look around the walls, doors and corners of the room you finished last, until it is recognised, so the next rooms line up",
                          "تمت الاستراحة. حرّك الكاميرا ببطء على حوائط وأبواب وأركان آخر غرفة أنهيتها حتى يتعرّف عليها، لتكون الغرف التالية في مكانها")
            }
            if controller.isResumed {
                return tr("Stand in one of the rooms saved in this scan and slowly look around its walls, doors and corners until it is recognised",
                          "قف في غرفة من الغرف المحفوظة في هذا المسح وحرّك الكاميرا ببطء على حوائطها وأبوابها وأركانها حتى يتعرّف عليها")
            }
            return tr("Stand in a room you scanned before and slowly look around its walls, doors and corners until it is recognised",
                      "قف في غرفة ممسوحة من قبل وحرّك الكاميرا ببطء على حوائطها وأبوابها وأركانها حتى يتعرّف عليها")
        case .scanning:
            let move: String = controller.autoPhotoEnabled
                ? String(localized: "Move slowly and aim at corners, doors and windows. Hold still to take a photo automatically")
                : String(localized: "Move slowly and aim at corners, doors and windows")
            guard controller.isResumed, controller.roomNames.count == controller.resumedRoomCount else { return move }
            let lead: String = controller.joinsAtDoor
                ? tr("Continuing the saved scan: these rooms are joined to it at a shared door at the end.",
                     "استكمال المسح المحفوظ: هذه الغرف تُربط به عند باب مشترك في النهاية.")
                : tr("Continuing the saved scan: its rooms were found, the next room lines up with them.",
                     "استكمال المسح المحفوظ: تم التعرّف على غرفه، والغرفة التالية ستكون في مكانها معها.")
            return lead + "\n" + move
        case .betweenRooms: return String(localized: "Walk to the next doorway, then tap “Next room”. Keep the app open so rooms line up automatically")
        default: return nil
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .locating:
            if controller.relocatingAfterRest { return tr("Finding the rooms again", "إعادة التعرّف على الغرف") }
            return tr("Finding the scanned rooms", "جاري التعرّف على الغرف الممسوحة")
        case .scanning: return String(localized: "Room \(controller.currentRoomNumber) · Scanning")
        case .processing: return String(localized: "Room \(controller.currentRoomNumber) · Processing")
        case .naming, .betweenRooms: return String(localized: "Rooms done: \(controller.roomNames.count)")
        case .building: return String(localized: "Building model")
        default: return String(localized: "Getting ready")
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                confirmCancel = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Exit scan")
            Spacer()
            Text(statusText)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
            Spacer()
            HStack(spacing: 8) {
                HeatChip()
                TorchButton()
            }
        }
        .foregroundStyle(.primary)
    }

    // MARK: - Cooling and power saving

    /// Hot phone: finish the room so the scan can rest. Charging: unplug if you can.
    @ViewBuilder private var heatBanners: some View {
        if controller.phase == .scanning, let deadline = controller.restDeadline {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "thermometer.high")
                    Text(tr("The phone is hot. Finish this room so it can cool down; it is finished for you in",
                            "الجهاز ساخن. أنهِ هذه الغرفة ليبرد؛ ستُنهى تلقائيًا خلال"))
                    Text(deadline, style: .timer).monospacedDigit()
                }
                .font(.footnote.weight(.semibold))
                Button {
                    controller.finishRoomToRest()
                } label: {
                    Label(tr("Finish room and rest", "أنهِ الغرفة واسترح"), systemImage: "snowflake")
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }
            .multilineTextAlignment(.center)
            .padding(10)
            .background(Color.orange.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        if heat.decision.warnCharging, !chargingDismissed,
           [.scanning, .locating, .betweenRooms].contains(controller.phase) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill").foregroundStyle(.yellow)
                Text(tr("Charging while scanning heats the phone. Unplug it if you can.",
                        "الشحن أثناء المسح يرفع حرارة الجهاز. افصل الشاحن إن أمكن."))
                    .font(.caption)
                Button {
                    chargingDismissed = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel(tr("Hide", "إخفاء"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }

    /// Light preview: the room found so far from above, and what RoomPlan asks for
    private var lightPreviewPanel: some View {
        HStack(alignment: .bottom) {
            if let instruction = controller.instruction {
                Text(instruction)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            LiveSketchView(sketch: controller.sketch ?? LiveSketch())
        }
    }

    /// The scan rests: camera and depth sensor off until the phone cools
    private var coolingPanel: some View {
        let cool = heat.level <= .warm
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "snowflake")
                Text(tr("Resting to cool down", "استراحة للتبريد")).font(.headline)
                Spacer()
                Label(heat.level.title, systemImage: heat.level.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(heat.level.color)
            }
            Text(cool
                 ? tr("Cool enough. Tap “Next room”: the scan first finds the rooms again, then goes on.",
                      "الحرارة مناسبة الآن. اضغط «الغرفة التالية»: يتعرّف المسح على الغرف أولًا ثم يكمل.")
                 : tr("The camera and depth sensor are off and the rooms are saved. Keep the phone still, out of its case and out of the sun; you’ll feel a tap when it has cooled.",
                      "الكاميرا وحساس العمق متوقفان والغرف محفوظة. اترك الجهاز ساكنًا بدون جراب وبعيدًا عن الشمس؛ ستشعر باهتزاز عندما يبرد."))
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func tipBubble(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var bottomControls: some View {
        switch controller.phase {
        case .locating:
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(controller.relocatingAfterRest ? tr("Looking for the rooms you scanned…", "البحث عن الغرف التي مسحتها…")
                         : controller.isResumed ? tr("Looking for the saved rooms…", "البحث عن الغرف المحفوظة…")
                         : tr("Looking for the rooms of this project…", "البحث عن غرف هذا المشروع…"))
                        .font(.subheadline)
                }
                if controller.locatingSeconds >= 20 {
                    Text(tr("Not recognised yet? Go back to a scanned room, or scan now and place the new rooms by a shared door.",
                            "لم يتعرّف عليها بعد؟ ارجع إلى غرفة ممسوحة، أو امسح الآن وضع الغرف الجديدة عند باب مشترك."))
                        .font(.footnote).multilineTextAlignment(.center)
                }
                // After a rest the rooms scanned after it can be joined at a door, but only once per scan
                if !(controller.relocatingAfterRest && controller.joinsAtDoor) {
                    Button {
                        controller.skipLocating()
                    } label: {
                        Label(tr("Scan now, place by a door later", "امسح الآن وضعها عند باب لاحقًا"), systemImage: "door.left.hand.open")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                }
                if controller.relocatingAfterRest {
                    Button {
                        controller.finishAll(projectName: projectName)
                    } label: {
                        Label("Done — build home", systemImage: "cube")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                }
            }
            .foregroundStyle(.white)
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))

        case .scanning:
            HStack(alignment: .bottom) {
                roundButton("camera", String(localized: "Photo here"), badge: controller.photoCount) { controller.capturePhoto() }
                Spacer()
                Button {
                    controller.finishRoom()
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.title.weight(.semibold))
                            .frame(width: 72, height: 72)
                            .overlay(Circle().stroke(.white, lineWidth: 4))
                            .background(.ultraThinMaterial, in: Circle())
                        Text("Finish room").font(.caption)
                    }
                }
                Spacer()
                roundButton("camera.aperture",
                            controller.autoPhotoEnabled ? String(localized: "Auto photo on") : String(localized: "Auto photo off"),
                            badge: controller.autoPhotoCount) {
                    controller.autoPhotoEnabled.toggle()
                }
                .opacity(controller.autoPhotoEnabled ? 1 : 0.6)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)

        case .processing:
            ProgressView("Processing this room…")
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))

        case .betweenRooms:
            VStack(spacing: 12) {
                if controller.cooling { coolingPanel }
                if controller.keepsProgress || controller.joinsAtDoor {
                    Label(progressText, systemImage: controller.joinsAtDoor ? "door.left.hand.open" : "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(controller.joinsAtDoor ? Color.orange : Color.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                Text(controller.roomNames.joined(separator: " · "))
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                HStack(spacing: 12) {
                    Button {
                        controller.nextRoom()
                    } label: {
                        if controller.cooling, heat.level > .warm {
                            Label(tr("Go on anyway", "أكمل على أي حال"), systemImage: "thermometer.high")
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Next room", systemImage: "door.left.hand.open")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(controller.cooling && heat.level > .warm ? Color.orange : Color.accentColor)
                    Button {
                        controller.finishAll(projectName: projectName)
                    } label: {
                        Label("Done — build home", systemImage: "cube")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(controller.roomNames.isEmpty)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                .controlSize(.large)
            }

        default:
            EmptyView()
        }
    }

    private func roundButton(_ icon: String, _ title: String, badge: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text("\(badge)")
                                .font(.caption2.bold())
                                .padding(5)
                                .background(.blue, in: Circle())
                                .foregroundStyle(.white)
                        }
                    }
                Text(title).font(.caption)
            }
            .frame(width: 64)
        }
    }
}

private struct RoomCaptureContainer: UIViewRepresentable {
    let view: RoomCaptureView
    func makeUIView(context: Context) -> RoomCaptureView { view }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

struct RoomNameSheet: View {
    let roomNumber: Int
    let suggested: String
    var onConfirm: (String) -> Void
    var onRescan: () -> Void

    @State private var name = ""
    private let presets = RoomName.presets

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Room name", text: $name)
                        .font(.title3)
                } footer: {
                    Text("The name is included in the data exported for AI, so pick an accurate one.")
                }
                Section("Suggestions") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 8) {
                        ForEach(presets, id: \.self) { p in
                            Button(p) { name = p }
                                .buttonStyle(.bordered)
                                .tint(name == p ? .accentColor : .secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Name room \(roomNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Rescan") { onRescan() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { onConfirm(name) }
                }
            }
        }
        .onAppear { name = suggested }
    }
}


/// Shown when the home is built: offers to record the existing elements with the camera straight away,
/// while the scan session still knows exactly where every wall is.
private struct ScanDonePanel: View {
    let output: ScanOutput
    let design: TradeDesign
    let cameraAvailable: Bool
    var adding = false
    /// Rooms scanned after continuing a saved scan without finding it; they are placed at a door before opening
    var later: ScanOutput? = nil
    let onCamera: () -> Void
    let onOpen: () -> Void

    var body: some View {
        let rooms: Int = output.plan.rooms.count + (later?.plan.rooms.count ?? 0)
        let area: Double = output.plan.totalArea + (later?.plan.totalArea ?? 0)
        let openings: Int = output.plan.openings.count + (later?.plan.openings.count ?? 0)
        let items: Int = design.items.count + (later?.design.items.count ?? 0)
        var title: String = tr("The plan is ready", "المخطط جاهز")
        if adding { title = tr("New rooms scanned", "تم مسح الغرف الجديدة") } else if later != nil { title = tr("Rooms scanned", "تم مسح الغرف") }
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text(title)
                .font(.title2.bold())
            HStack(spacing: 18) {
                stat("\(rooms)", tr("rooms", "غرف"))
                stat(Units.area(area), tr("m²", "م²"))
                stat("\(openings)", tr("openings", "فتحات"))
                stat("\(items)", tr("elements", "عناصر"))
            }
            if cameraAvailable {
                Text(tr("Now walk around and tap the real sockets, switches, lights and fixtures to record them on the plan.",
                        "الآن تجوّل واضغط على البرايز والمفاتيح والإنارة والأدوات الصحية الموجودة فعلًا لتسجيلها على المخطط."))
                    .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(action: onCamera) {
                    Label(tr("Record elements with the camera", "سجّل العناصر بالكاميرا"), systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
            if adding {
                Text(output.placedByMap
                     ? tr("The saved room map was recognised: the new rooms are already in their place.",
                          "تم التعرّف على الخريطة المحفوظة: الغرف الجديدة في مكانها الصحيح.")
                     : tr("Next, place them in the plan by a door they share with the old rooms.",
                          "الخطوة التالية: ضعها في المخطط عند باب مشترك مع الغرف القديمة."))
                    .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(action: onOpen) {
                    Label(tr("Place them in the project", "ضعها في المشروع"), systemImage: "square.on.square.dashed")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            } else if later != nil {
                Text(tr("The saved rooms weren’t found, so place the new rooms at a door they share with the saved rooms.",
                        "لم يتم التعرّف على الغرف المحفوظة، فضع الغرف الجديدة عند باب مشترك معها."))
                    .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(action: onOpen) {
                    Label(tr("Place the new rooms", "ضع الغرف الجديدة"), systemImage: "square.on.square.dashed")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Button(action: onOpen) {
                    Label(tr("Open the project", "افتح المشروع"), systemImage: "folder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
            }
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
