import SwiftUI

/// The layers of a drawing: show, hide, show only one, move one into another, rename and delete them.
struct DrawingLayersSheet<Top: View>: View {
    let drawing: CADDrawing
    /// One change of the drawing (an undo step in the editor)
    var change: ((inout CADDrawing) -> Void) -> Void
    /// The layer new lines go on, in the editor
    var current: String?
    var onCurrent: ((String) -> Void)?
    /// Selects everything on a layer, in the editor
    var onSelect: ((String) -> Void)?
    /// Rows above the layers
    @ViewBuilder var top: Top

    @Environment(\.dismiss) private var dismiss
    @State private var moving: Move?
    @State private var renaming: String?
    @State private var nameInput = ""
    @State private var deleting: String?
    @State private var problem: String?

    private struct Move {
        var from: String
        var to: String
    }

    var body: some View {
        NavigationStack {
            List {
                top
                Section {
                    HStack(spacing: 10) {
                        Button { setAll(true) } label: {
                            Label(tr("Show all", "إظهار الكل"), systemImage: "eye").frame(maxWidth: .infinity)
                        }
                        Button { setAll(false) } label: {
                            Label(tr("Hide all", "إخفاء الكل"), systemImage: "eye.slash").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                }
                Section {
                    let counts = Self.counts(drawing)
                    ForEach(drawing.layers) { layer in row(layer, count: counts[layer.id] ?? 0) }
                } header: {
                    Text(tr("Layers", "الطبقات"))
                } footer: {
                    Text(tr("“Only” shows one layer alone. The ⋯ button moves a layer into another, renames or deletes it.",
                            "«فقط» تعرض الطبقة وحدها، وزر ⋯ ينقل الطبقة إلى طبقة أخرى أو يعيد تسميتها أو يحذفها."))
                }
            }
            .navigationTitle(tr("Layers", "الطبقات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { dismiss() } }
            }
            .background(questions)
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private static func counts(_ d: CADDrawing) -> [String: Int] {
        var out: [String: Int] = [:]
        for e in d.entities { out[e.layer, default: 0] += 1 }
        return out
    }

    private func isOnly(_ id: String) -> Bool { drawing.layers.allSatisfy { $0.visible == ($0.id == id) } }

    private func row(_ layer: CADDrawing.Layer, count: Int) -> some View {
        let c = CADDrawing.color(aci: layer.aci)
        let only = isOnly(layer.id)
        return HStack(spacing: 10) {
            Button { setVisible(layer.id, !layer.visible) } label: {
                Image(systemName: layer.visible ? "eye.fill" : "eye.slash")
                    .foregroundStyle(layer.visible ? Color.accentColor : Color.secondary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(layer.visible ? tr("Hide", "إخفاء") : tr("Show", "إظهار"))
            Circle().fill(Color(red: c.r, green: c.g, blue: c.b)).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(layer.id).font(.subheadline.weight(.medium)).lineLimit(1)
                    if layer.id == current {
                        Image(systemName: "pencil.circle.fill").font(.caption).foregroundStyle(.orange)
                            .accessibilityLabel(tr("New lines go on it", "الرسم الجديد عليها"))
                    }
                }
                Text(tr("\(count) elements", "\(count) عنصر")).font(.caption2).foregroundStyle(.secondary)
            }
            .opacity(layer.visible ? 1 : 0.5)
            Spacer(minLength: 4)
            Button(tr("Only", "فقط")) { showOnly(layer.id, already: only) }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(only ? Color.accentColor : Color.secondary)
                .controlSize(.small)
            actions(layer)
        }
    }

    private func actions(_ layer: CADDrawing.Layer) -> some View {
        let others = drawing.layers.filter { $0.id != layer.id }
        return Menu {
            if let onCurrent {
                Button(tr("Draw on it", "الرسم عليها"), systemImage: "pencil") { onCurrent(layer.id) }
            }
            if let onSelect {
                Button(tr("Select what is on it", "تحديد ما عليها"), systemImage: "checkmark.circle") {
                    dismiss()
                    onSelect(layer.id)
                }
            }
            if !others.isEmpty {
                Menu(tr("Move it into another layer", "نقلها إلى طبقة أخرى")) {
                    ForEach(others) { other in
                        Button(other.id) { moving = Move(from: layer.id, to: other.id) }
                    }
                }
            }
            Button(tr("Rename", "إعادة التسمية"), systemImage: "character.cursor.ibeam") {
                nameInput = layer.id
                renaming = layer.id
            }
            Button(tr("Delete", "حذف"), systemImage: "trash", role: .destructive) { deleting = layer.id }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 34, height: 34)
        }
        .accessibilityLabel(tr("More", "المزيد"))
    }

    /// Questions before moving, renaming and deleting, kept out of `body` so the compiler checks them separately
    private var questions: some View {
        Color.clear
            .confirmationDialog(moving.map { tr("Move “\($0.from)” into “\($0.to)”", "نقل «\($0.from)» إلى «\($0.to)»") } ?? "",
                                isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), titleVisibility: .visible) {
                Button(tr("Move and remove the empty layer", "نقل وحذف الطبقة الفارغة")) { merge(removing: true) }
                Button(tr("Move and keep the empty layer", "نقل مع إبقاء الطبقة الفارغة")) { merge(removing: false) }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
            .alert(tr("Rename layer", "إعادة تسمية الطبقة"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(tr("Layer name", "اسم الطبقة"), text: $nameInput)
                Button(tr("Save", "حفظ")) { rename() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
            .confirmationDialog(tr("Delete “\(deleting ?? "")” and everything on it?", "حذف «\(deleting ?? "")» وكل ما عليها؟"),
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button(tr("Delete", "حذف"), role: .destructive) { delete() }
                Button(tr("Cancel", "إلغاء"), role: .cancel) {}
            }
            .alert(tr("Layers", "الطبقات"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: {
                Text(problem ?? "")
            }
    }

    // MARK: - Changes

    private func setVisible(_ id: String, _ visible: Bool) {
        change { d in
            if let i = d.layers.firstIndex(where: { $0.id == id }) { d.layers[i].visible = visible }
        }
    }

    private func setAll(_ visible: Bool) {
        change { d in
            for i in d.layers.indices { d.layers[i].visible = visible }
        }
    }

    /// Only this layer; a second tap shows all of them again
    private func showOnly(_ id: String, already: Bool) {
        if already { setAll(true) } else { change { d in DrawingEdit.showOnly(id, in: &d) } }
    }

    private func merge(removing: Bool) {
        guard let m = moving else { return }
        change { d in DrawingEdit.mergeLayer(m.from, into: m.to, removing: removing, in: &d) }
        moving = nil
    }

    private func rename() {
        guard let old = renaming else { return }
        let new = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard new != old else { return }
        guard !new.isEmpty, drawing.layer(new) == nil else {
            problem = tr("This name is empty or already taken.", "هذا الاسم فارغ أو مستخدم لطبقة أخرى.")
            return
        }
        change { d in DrawingEdit.renameLayer(old, to: new, in: &d) }
        if current == old { onCurrent?(new) }
    }

    private func delete() {
        guard let id = deleting else { return }
        deleting = nil
        guard drawing.layers.count > 1 else {
            problem = tr("A drawing keeps at least one layer.", "لا بد أن تبقى طبقة واحدة على الأقل.")
            return
        }
        change { d in DrawingEdit.deleteLayer(id, in: &d) }
    }
}

/// Everything known about what is selected in a drawing, in two columns; it folds up to its title
struct DrawingDetailsPanel: View {
    let rows: [DetailRow]
    @AppStorage("drawingEditor.details") private var open = true

    private var title: String { rows.first.map { "\($0.title): \($0.value)" } ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
                    Text(tr("Details", "التفاصيل")).font(.footnote.weight(.bold))
                    Text(title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: open ? "chevron.down" : "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .topLeading)], alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in cell(row) }
                    }
                }
                .frame(maxHeight: 150)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }

    private func cell(_ row: DetailRow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.title).font(.caption2).foregroundStyle(.secondary)
            Text(row.value).font(.footnote.weight(.semibold)).lineLimit(3).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
