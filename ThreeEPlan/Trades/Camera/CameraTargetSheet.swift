import SwiftUI

/// Before the camera: choose the room, or one wall of it (the most precise), on the plan or from the lists.
/// The camera then takes taps only there and puts the elements in that room.
struct CameraTargetSheet: View {
    let plan: FloorPlanData
    /// The button that confirms (opening the camera, or using the choice inside it)
    var confirmTitle: String = tr("Open the camera", "افتح الكاميرا")
    var onConfirm: (PlacementTarget) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var target: PlacementTarget

    init(plan: FloorPlanData, target: PlacementTarget, confirmTitle: String? = nil, onConfirm: @escaping (PlacementTarget) -> Void) {
        self.plan = plan
        if let confirmTitle { self.confirmTitle = confirmTitle }
        self.onConfirm = onConfirm
        _target = State(initialValue: target)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FloorPlanView(plan: plan, highlightRoomId: target.room(in: plan)?.id, selectedWallId: target.wallId, onTap: tapped)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.secondarySystemBackground))
                    .overlay(alignment: .top) {
                        Text(tr("Tap a room or a wall on the plan", "اضغط على غرفة أو حائط في المسقط"))
                            .font(.footnote)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 8)
                    }
                controls
            }
            .navigationTitle(tr("Where to record", "مكان التسجيل"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "إلغاء")) { dismiss() }
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(target.title(in: plan), systemImage: target.wallId != nil ? "rectangle.portrait" : "square.dashed")
                .font(.headline)
            Text(help).font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip(tr("Whole project", "كل المشروع"), selected: target.isAnywhere) { target = .anywhere }
                    ForEach(plan.rooms) { room in
                        chip(room.name, selected: target.room(in: plan)?.id == room.id && target.wallId == nil) {
                            target = PlacementTarget(roomId: room.id, wallId: nil)
                        }
                    }
                }
            }
            if let room = target.room(in: plan) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip(tr("All walls", "كل الحوائط"), selected: target.wallId == nil) {
                            target = PlacementTarget(roomId: room.id, wallId: nil)
                        }
                        ForEach(target.walls(in: plan)) { wall in
                            chip("\(wall.id) · \(Units.meters(wall.length)) m", selected: target.wallId == wall.id) {
                                target = PlacementTarget(roomId: room.id, wallId: wall.id)
                            }
                        }
                    }
                }
            }
            Button {
                onConfirm(target)
            } label: {
                Label(confirmTitle, systemImage: "camera.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.bar)
    }

    private var help: String {
        if target.wallId != nil {
            return tr("Most precise: only this wall takes taps, even through a doorway, and elements go into this room.",
                      "الأدق: هذا الحائط وحده يستقبل الضغطات حتى من خلال باب، والعناصر تُسجَّل في هذه الغرفة.")
        }
        if target.roomId != nil {
            return tr("Only this room's walls, floor and ceiling take taps; elements go into this room, even on a wall it shares.",
                      "حوائط هذه الغرفة وأرضيتها وسقفها فقط تستقبل الضغطات، والعناصر تُسجَّل فيها حتى على حائط مشترك.")
        }
        return tr("Any wall the camera sees takes taps; the room comes from the wall or floor you tap.",
                  "أي حائط تراه الكاميرا يستقبل الضغطات، والغرفة تُعرف من الحائط أو الأرضية التي تضغط عليها.")
    }

    private func tapped(_ hit: PlanHit) {
        switch hit {
        case .wall(let id, _):
            if let wall = plan.wall(id) { target = target.picking(wall: wall) }
        case .opening(let id):
            if let o = plan.opening(id), let wall = plan.wall(o.wallId) { target = target.picking(wall: wall) }
        case .floor(let p):
            target = PlacementTarget.picking(point: p, plan: plan)
        case .column, .nothing:
            break
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
