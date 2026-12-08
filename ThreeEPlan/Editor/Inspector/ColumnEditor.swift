import SwiftUI

/// Edit a column: manually added columns can be resized, moved and rotated; detected pilasters take their size from the walls and can only be confirmed or untagged
struct ColumnEditor: View {
    @State var column: FloorPlanData.Column
    let isNew: Bool
    var onSave: (FloorPlanData.Column) -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(column: FloorPlanData.Column, isNew: Bool,
         onSave: @escaping (FloorPlanData.Column) -> Void, onDelete: @escaping () -> Void) {
        _column = State(initialValue: column)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var editable: Bool { column.wallIds.isEmpty }

    private func mm(_ keyPath: WritableKeyPath<FloorPlanData.Column, Double>) -> Binding<Int> {
        Binding(
            get: { Int((column[keyPath: keyPath] * 1000).rounded()) },
            set: { column[keyPath: keyPath] = Double(max($0, 50)) / 1000 }
        )
    }

    /// Move along the column's own width (u) and depth (v) directions
    private func move(u: Double, v: Double) {
        let du = Vec2(cos(column.yaw), sin(column.yaw)), dv = du.perpendicular
        column.center = column.center + du * u + dv * v
    }

    var body: some View {
        NavigationStack {
            Form {
                if editable {
                    Section {
                        Picker("Type", selection: $column.kind) {
                            Text("On wall").tag(FloorPlanData.ColumnKind.pilaster)
                            Text("Freestanding").tag(FloorPlanData.ColumnKind.freestanding)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section("Dimensions") {
                        numberRow("Width", value: mm(\.width))
                        numberRow("Depth", value: mm(\.depth))
                        numberRow("Height", value: mm(\.height))
                        Button("Rotate 90°", systemImage: "rotate.right") {
                            var c = column
                            c.yaw += .pi / 2
                            (c.width, c.depth) = (c.depth, c.width)
                            column = c
                        }
                    }
                    Section {
                        HStack {
                            Spacer()
                            Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                                GridRow {
                                    Color.clear.frame(width: 44, height: 1)
                                    nudge("chevron.up") { move(u: 0, v: 0.05) }
                                    Color.clear.frame(width: 44, height: 1)
                                }
                                GridRow {
                                    nudge("chevron.left") { move(u: -0.05, v: 0) }
                                    Text("5 cm").font(.caption).foregroundStyle(.secondary)
                                    nudge("chevron.right") { move(u: 0.05, v: 0) }
                                }
                                GridRow {
                                    Color.clear.frame(width: 44, height: 1)
                                    nudge("chevron.down") { move(u: 0, v: -0.05) }
                                    Color.clear.frame(width: 44, height: 1)
                                }
                            }
                            Spacer()
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    } header: {
                        Text("Position")
                    } footer: {
                        Text("Check the result on the floor plan. Directions follow the column's own width and depth.")
                    }
                } else {
                    Section {
                        LabeledContent("Dimensions", value: "\(Fmt.mm(column.width)) × \(Fmt.mm(column.depth)) \(L10n.millimeter)")
                        LabeledContent("Walls", value: column.wallIds.joined(separator: L10n.isArabic ? "، " : ", "))
                    } footer: {
                        Text("This column was detected from the scanned walls, so its size follows the walls. If it isn't really a column (for example a bump in the wall), remove the tag; the walls stay.")
                    }
                }

                if !isNew {
                    Section {
                        Button(editable ? String(localized: "Delete this column") : String(localized: "Not a column — remove tag"),
                               role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? String(localized: "Add column") : L10n.column(column))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(column)
                        dismiss()
                    }
                }
            }
            .confirmationDialog(editable ? String(localized: "Delete this column?") : String(localized: "Remove column tag?"),
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(editable ? String(localized: "Delete") : String(localized: "Remove tag"), role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func nudge(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 44, height: 32)
        }
        .buttonStyle(.bordered)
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
