import SwiftUI

/// The project's real layers (the same as in the exported DXF and PDF): show, hide, show only one, and everything on
/// each. Tapping an element opens its control.
struct SurveyLayersSheet: View {
    let layers: [SurveyLayer]
    @Binding var hidden: Set<String>
    var onPick: (SurveyLayer, SurveyMember) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = []

    private var sections: [String] {
        var seen: [String] = []
        for l in layers where !seen.contains(l.section) { seen.append(l.section) }
        return seen
    }

    var body: some View {
        NavigationStack {
            List {
                allSection
                ForEach(sections, id: \.self) { section in
                    Section(section) {
                        ForEach(layers.filter { $0.section == section }) { layer in
                            row(layer)
                            if open.contains(layer.id) {
                                ForEach(layer.members) { member in memberRow(layer, member) }
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("Layers", "الطبقات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "تم")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private var allSection: some View {
        Section {
            HStack(spacing: 10) {
                Button { withAnimation { hidden = SurveyLayerChoice.usual } } label: {
                    Label(tr("Show all", "إظهار الكل"), systemImage: "eye").frame(maxWidth: .infinity)
                }
                Button { withAnimation { hidden = Set(layers.map(\.id)) } } label: {
                    Label(tr("Hide all", "إخفاء الكل"), systemImage: "eye.slash").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
        } footer: {
            Text(tr("The eye shows or hides a layer, “Only” leaves it alone on screen, and the arrow lists what is on it.",
                    "العين تُظهر الطبقة أو تخفيها، و«فقط» تعرضها وحدها، والسهم يعرض ما عليها من عناصر."))
        }
    }

    private func isOnly(_ id: String) -> Bool {
        !hidden.contains(id) && layers.allSatisfy { $0.id == id || hidden.contains($0.id) }
    }

    private func row(_ layer: SurveyLayer) -> some View {
        let visible = !hidden.contains(layer.id)
        return HStack(spacing: 10) {
            Button {
                if visible { hidden.insert(layer.id) } else { hidden.remove(layer.id) }
            } label: {
                Image(systemName: visible ? "eye.fill" : "eye.slash")
                    .foregroundStyle(visible ? Color.accentColor : Color.secondary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(visible ? tr("Hide", "إخفاء") : tr("Show", "إظهار"))
            Circle().fill(Color(layer.color.ui)).frame(width: 12, height: 12)
                .overlay(Circle().stroke(Color.primary.opacity(0.15)))
            VStack(alignment: .leading, spacing: 1) {
                Text(layer.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(verbatim: "\(layer.id) · \(layer.count)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .opacity(visible ? 1 : 0.5)
            Spacer(minLength: 4)
            onlyButton(layer.id)
            expandButton(layer)
        }
    }

    private func onlyButton(_ id: String) -> some View {
        let only = isOnly(id)
        return Button(tr("Only", "فقط")) {
            // A second tap brings the usual ones back
            withAnimation { hidden = only ? SurveyLayerChoice.usual : Set(layers.map(\.id).filter { $0 != id }) }
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .tint(only ? Color.accentColor : Color.secondary)
        .controlSize(.small)
    }

    @ViewBuilder
    private func expandButton(_ layer: SurveyLayer) -> some View {
        if layer.members.isEmpty {
            Color.clear.frame(width: 26, height: 1)
        } else {
            Button {
                withAnimation {
                    if open.contains(layer.id) { open.remove(layer.id) } else { open.insert(layer.id) }
                }
            } label: {
                Image(systemName: open.contains(layer.id) ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 26, height: 34)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(tr("What is on it", "عناصر الطبقة"))
        }
    }

    private func memberRow(_ layer: SurveyLayer, _ member: SurveyMember) -> some View {
        Button { onPick(layer, member) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(member.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    if !member.detail.isEmpty {
                        Text(member.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "slider.horizontal.3").font(.footnote).foregroundStyle(Color.accentColor)
            }
            .padding(.leading, 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A card under the model for the picked element: what it is, and what can be done with it
struct ElementCard<Actions: View>: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    let onClose: () -> Void
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                    .frame(width: 40, height: 40).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(tr("Close", "إغلاق"))
            }
            HStack(spacing: 6) { actions }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

/// One button of an element's card
struct CardAction: View {
    let title: String
    let icon: String
    var role: ButtonRole? = nil
    let run: () -> Void

    var body: some View {
        Button(role: role, action: run) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .tint(role == .destructive ? Color.red : Color.accentColor)
    }
}
