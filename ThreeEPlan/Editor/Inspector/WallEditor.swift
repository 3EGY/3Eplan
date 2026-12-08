import SwiftUI

/// What the wall sheet changes; nil keeps a value as it is
struct WallChange {
    var length: Double?
    var movingEnd: WallEnd
    var thickness: Double?
    var height: Double?
}

/// Edit a wall: its length (the wall at the moving end follows), thickness and height; or delete it
struct WallEditor: View {
    let plan: FloorPlanData
    let wall: FloorPlanData.Wall
    /// Elements fixed to this wall, deleted with it
    let itemCount: Int
    var onSave: (WallChange) -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var lengthMM: Int
    @State private var thicknessMM: Int
    @State private var heightMM: Int
    @State private var movingEnd: WallEnd = .end
    @State private var confirmDelete = false

    init(plan: FloorPlanData, wall: FloorPlanData.Wall, itemCount: Int,
         onSave: @escaping (WallChange) -> Void, onDelete: @escaping () -> Void) {
        self.plan = plan
        self.wall = wall
        self.itemCount = itemCount
        self.onSave = onSave
        self.onDelete = onDelete
        _lengthMM = State(initialValue: Int((wall.length * 1000).rounded()))
        _thicknessMM = State(initialValue: Int((wall.thickness * 1000).rounded()))
        _heightMM = State(initialValue: Int((wall.height * 1000).rounded()))
    }

    private var openingCount: Int { plan.openings(on: wall.id).count }

    private func endTitle(_ end: WallEnd) -> String {
        let nb = WallEdit.neighbour(of: wall, at: end, in: plan)
        let side: String = end == .start ? tr("Start", "البداية") : tr("End", "النهاية")
        guard let nb else { return side }
        return "\(side) · \(nb.id)"
    }

    private var endFooter: String {
        if let nb = WallEdit.neighbour(of: wall, at: movingEnd, in: plan) {
            return tr("Wall \(nb.id) at that end moves with it, so the room stays closed. Doors, windows and elements keep their place.",
                      "الحائط \(nb.id) عند هذا الطرف يتحرك معه فتبقى الغرفة مغلقة، والأبواب والشبابيك والعناصر تبقى في مكانها.")
        }
        return tr("That end is free, so only this wall changes.", "هذا الطرف حر، فيتغير هذا الحائط وحده.")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    numberRow(tr("Length", "الطول"), value: $lengthMM)
                    Picker(tr("End that moves", "الطرف الذي يتحرك"), selection: $movingEnd) {
                        ForEach(WallEnd.allCases, id: \.self) { end in Text(endTitle(end)).tag(end) }
                    }
                    .pickerStyle(.segmented)
                    if let measured = wall.measuredLength {
                        Button {
                            lengthMM = Int((measured * 1000).rounded())
                        } label: {
                            Label(tr("Use the measured length (\(Fmt.mm(measured)))", "استخدم الطول المقاس (\(Fmt.mm(measured)))"),
                                  systemImage: "ruler")
                        }
                    }
                } header: {
                    Text(tr("Length", "الطول"))
                } footer: {
                    Text(endFooter)
                }

                Section {
                    numberRow(tr("Thickness", "السُمك"), value: $thicknessMM)
                    numberRow(tr("Height", "الارتفاع"), value: $heightMM)
                } footer: {
                    Text(tr("The thickness is drawn outward from the room side of the wall. Doors and windows stay inside a lower wall.",
                            "السُمك يُرسم للخارج من وش الحائط ناحية الغرفة، والأبواب والشبابيك تبقى داخل الحائط لو قلّ ارتفاعه."))
                }

                Section {
                    LabeledContent(tr("Rooms", "الغرف"),
                                   value: wall.roomIds.compactMap { plan.room($0)?.name }.joined(separator: " / "))
                    LabeledContent(tr("Doors and windows", "الأبواب والشبابيك"), value: "\(openingCount)")
                    LabeledContent(tr("Elements on it", "العناصر عليه"), value: "\(itemCount)")
                }

                Section {
                    Button(tr("Delete this wall", "احذف هذا الحائط"), role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(tr("Wall \(wall.id)", "الحائط \(wall.id)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "إلغاء")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save", "حفظ")) { save() }.bold()
                }
            }
            .confirmationDialog(tr("Delete wall \(wall.id)?", "حذف الحائط \(wall.id)؟"), isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(tr("Doors and windows on it: \(openingCount) · elements on it: \(itemCount). They are deleted with it; Undo brings everything back.",
                        "الأبواب والشبابيك عليه: \(openingCount) · العناصر عليه: \(itemCount). ستُحذف معه، وزر التراجع يرجّع كل شيء."))
            }
        }
    }

    private func save() {
        let length: Double = Double(lengthMM) / 1000
        let thickness: Double = Double(thicknessMM) / 1000
        let height: Double = Double(heightMM) / 1000
        let change = WallChange(
            length: abs(length - wall.length) >= 0.001 && lengthMM > 0 ? length : nil,
            movingEnd: movingEnd,
            thickness: abs(thickness - wall.thickness) >= 0.001 && thicknessMM > 0 ? thickness : nil,
            height: abs(height - wall.height) >= 0.001 && heightMM > 0 ? height : nil)
        onSave(change)
        dismiss()
    }

    private func numberRow(_ title: String, value: Binding<Int>) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                Text(tr("mm", "مم")).foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}
