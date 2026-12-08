import SwiftUI

/// Edit a door or window: kind, style, swing, position, size; also used to add and delete
struct OpeningEditor: View {
    let plan: FloorPlanData
    @State var opening: FloorPlanData.Opening
    let isNew: Bool
    var onSave: (FloorPlanData.Opening) -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(plan: FloorPlanData, opening: FloorPlanData.Opening, isNew: Bool,
         onSave: @escaping (FloorPlanData.Opening) -> Void, onDelete: @escaping () -> Void) {
        self.plan = plan
        _opening = State(initialValue: opening)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var wall: FloorPlanData.Wall? { plan.wall(opening.wallId) }

    /// Values are edited in millimetres and converted back to metres when saved
    private func mm(_ keyPath: WritableKeyPath<FloorPlanData.Opening, Double>) -> Binding<Int> {
        Binding(
            get: { Int((opening[keyPath: keyPath] * 1000).rounded()) },
            set: { opening[keyPath: keyPath] = Double(max($0, 0)) / 1000 }
        )
    }

    /// Distance (mm) from the opening's left edge to the left corner; changing it moves the opening sideways
    private var leftGap: Binding<Int> {
        Binding(
            get: { Int(((plan.cornerGaps(of: opening)?.left ?? 0) * 1000).rounded()) },
            set: { newValue in
                guard let w = wall else { return }
                let gap = Double(newValue) / 1000
                // Which end of the wall the left corner is at decides the direction to measure in
                let leftIsEnd = w.direction.dot(w.leftDirection) > 0
                opening.centerOffset = leftIsEnd ? w.length - gap - opening.width / 2 : gap + opening.width / 2
                clamp()
            }
        )
    }

    private func nudge(_ deltaMM: Int) {
        leftGap.wrappedValue += deltaMM
    }

    /// Keep the opening inside the wall and no taller than the wall
    private func clamp() {
        guard let w = wall else { return }
        opening.width = min(max(opening.width, 0.2), w.length)
        opening.centerOffset = min(max(opening.centerOffset, opening.width / 2), w.length - opening.width / 2)
        if opening.kind != .window { opening.sillHeight = 0 }
        opening.height = min(max(opening.height, 0.2), w.height - opening.sillHeight)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $opening.kind) {
                        Text("Door").tag(FloorPlanData.OpeningKind.door)
                        Text("Window").tag(FloorPlanData.OpeningKind.window)
                        Text("Opening").tag(FloorPlanData.OpeningKind.opening)
                    }
                    .pickerStyle(.segmented)

                    let styles = FloorPlanData.OpeningStyle.styles(for: opening.kind)
                    if !styles.isEmpty {
                        Picker("Style", selection: $opening.style) {
                            Text("Not set").tag(FloorPlanData.OpeningStyle?.none)
                            ForEach(styles, id: \.self) { style in
                                Text(L10n.style(style)).tag(FloorPlanData.OpeningStyle?.some(style))
                            }
                        }
                    }

                    if opening.kind == .door && (opening.style == nil || opening.style == .swingDoor || opening.style == .foldingDoor)
                        || opening.kind == .window && opening.style == .casementWindow {
                        Picker("Hinge side", selection: Binding(
                            get: { opening.hinge ?? .left },
                            set: { opening.hinge = $0 })) {
                            Text("Left").tag(FloorPlanData.HingeSide.left)
                            Text("Right").tag(FloorPlanData.HingeSide.right)
                        }
                        .pickerStyle(.segmented)
                        .environment(\.layoutDirection, .leftToRight)
                    }
                    if opening.kind == .door && (opening.style == nil || opening.style == .swingDoor) {
                        Picker("Opens", selection: Binding(
                            get: { opening.opensOutward ?? false },
                            set: { opening.opensOutward = $0 })) {
                            Text("Inward").tag(false)
                            Text("Outward").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("Left and right are as seen standing in this room, facing the wall.")
                }

                Section("Position") {
                    numberRow("From left corner", value: leftGap)
                    HStack {
                        ForEach([-100, -10, 10, 100], id: \.self) { step in
                            Button(step > 0 ? "+\(step)" : "\(step)") { nudge(step) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if let gaps = plan.cornerGaps(of: opening) {
                        LabeledContent("From right corner", value: "\(Fmt.mm(gaps.right)) \(L10n.millimeter)")
                    }
                }

                Section("Dimensions") {
                    numberRow("Width", value: mm(\.width))
                    numberRow("Height", value: mm(\.height))
                    if opening.kind == .window {
                        numberRow("Sill height", value: mm(\.sillHeight))
                    }
                }

                if let wall {
                    Section {
                        LabeledContent("Wall", value: "\(wall.id) · \(Fmt.mm(wall.length)) × \(Fmt.mm(wall.height)) \(L10n.millimeter)")
                    }
                }

                if !isNew {
                    Section {
                        Button("Delete this door or window", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? String(localized: "Add door or window") : L10n.title(opening))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        clamp()
                        onSave(opening)
                        dismiss()
                    }
                }
            }
            .onChange(of: opening.kind) { _, kind in
                // When the kind changes, switch the style to one of that kind's styles
                if let style = opening.style, !FloorPlanData.OpeningStyle.styles(for: kind).contains(style) {
                    opening.style = nil
                }
                if kind != .window { opening.sillHeight = 0 }
            }
            .confirmationDialog("Delete this door or window?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func numberRow(_ title: LocalizedStringKey, value: Binding<Int>) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                Text("mm").foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}
