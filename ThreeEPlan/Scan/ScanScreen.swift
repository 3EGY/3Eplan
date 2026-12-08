import RoomPlan
import SwiftUI

struct ScanScreen: View {
    let projectName: String
    var onFinish: (ScanOutput) -> Void

    @StateObject private var controller = ScanController()
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCancel = false

    var body: some View {
        ZStack {
            RoomCaptureContainer(view: controller.captureView)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                topBar
                if let tip { tipBubble(tip) }
                Spacer()
                bottomControls
            }
            .padding()

            if controller.phase == .building {
                Color.black.opacity(0.5).ignoresSafeArea()
                ProgressView("Merging rooms and building the model…")
                    .tint(.white)
                    .foregroundStyle(.white)
            }
        }
        .onAppear { controller.start() }
        .onDisappear { controller.shutdown() }
        .onChange(of: controller.phase) { _, phase in
            if phase == .done, let output = controller.output { onFinish(output) }
        }
        .sheet(isPresented: Binding(get: { controller.phase == .naming }, set: { _ in })) {
            RoomNameSheet(roomNumber: controller.roomNames.count + 1,
                          suggested: controller.suggestedName,
                          onConfirm: controller.confirmName,
                          onRescan: controller.rescanLastRoom)
                .presentationDetents([.medium])
                .interactiveDismissDisabled()
        }
        .alert("Scan error", isPresented: Binding(get: { failureMessage != nil }, set: { _ in })) {
            Button("Rescan this room") { controller.retry() }
            Button("Exit", role: .cancel) { dismiss() }
        } message: {
            Text(failureMessage ?? "")
        }
        .confirmationDialog("Discard this scan?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("Rooms you’ve scanned won’t be saved.")
        }
    }

    private var failureMessage: String? {
        if case .failed(let msg) = controller.phase { return msg }
        return nil
    }

    private var tip: String? {
        switch controller.phase {
        case .scanning:
            return controller.autoPhotoEnabled
                ? String(localized: "Move slowly and aim at corners, doors and windows. Hold still to take a photo automatically")
                : String(localized: "Move slowly and aim at corners, doors and windows")
        case .betweenRooms: return String(localized: "Walk to the next doorway, then tap “Next room”. Keep the app open so rooms line up automatically")
        default: return nil
        }
    }

    private var statusText: String {
        switch controller.phase {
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
            Color.clear.frame(width: 40, height: 40)
        }
        .foregroundStyle(.primary)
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
                Text(controller.roomNames.joined(separator: " · "))
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                HStack(spacing: 12) {
                    Button {
                        controller.nextRoom()
                    } label: {
                        Label("Next room", systemImage: "door.left.hand.open")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        controller.finishAll(projectName: projectName)
                    } label: {
                        Label("Done — build home", systemImage: "cube")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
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
