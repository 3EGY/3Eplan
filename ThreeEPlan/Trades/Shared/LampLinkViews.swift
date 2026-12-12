import SwiftUI

/// What to choose the lamps or the switch of
struct LampLinkTarget: Identifiable, Equatable {
    let id: UUID
    var gang = 0
}

/// The lamps each button of a switch works, or the switch that works a lamp: chosen from either side.
struct LampLinkEditor: View {
    let itemId: UUID
    let plan: FloorPlanData
    let wiring: WiringSettings
    @Binding var design: TradeDesign
    /// The button shown first
    var gang = 0

    var body: some View {
        Form {
            if let item = design.item(itemId) {
                if item.isLamp {
                    LampSwitchSections(item: item, plan: plan, wiring: wiring, design: $design)
                } else if item.isLightSwitch {
                    SwitchLampSections(item: item, plan: plan, wiring: wiring, design: $design, gang: gang)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        design.item(itemId)?.isLamp == true ? tr("Switch of the lamp", "مفتاح اللمبة") : tr("Lamps of the switch", "لمبات المفتاح")
    }
}

/// The choice on a sheet of its own: one change of the project when done
struct LampLinkSheet: View {
    let target: LampLinkTarget
    let plan: FloorPlanData
    let wiring: WiringSettings
    let onDone: (TradeDesign) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var design: TradeDesign
    private let original: TradeDesign

    init(target: LampLinkTarget, plan: FloorPlanData, wiring: WiringSettings, design: TradeDesign, onDone: @escaping (TradeDesign) -> Void) {
        self.target = target
        self.plan = plan
        self.wiring = wiring
        self.onDone = onDone
        original = design
        _design = State(initialValue: design)
    }

    var body: some View {
        NavigationStack {
            LampLinkEditor(itemId: target.id, plan: plan, wiring: wiring, design: $design, gang: target.gang)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Done", "تم")) {
                            if design != original { onDone(design) }
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
        }
        .interactiveDismissDisabled(design != original)
        .presentationDetents([.large])
    }
}

// MARK: - From the switch

private struct SwitchLampSections: View {
    let item: PlanItem
    let plan: FloorPlanData
    let wiring: WiringSettings
    @Binding var design: TradeDesign
    @State private var chosen: Int
    @State private var showsFar = false

    init(item: PlanItem, plan: FloorPlanData, wiring: WiringSettings, design: Binding<TradeDesign>, gang: Int) {
        self.item = item
        self.plan = plan
        self.wiring = wiring
        _design = design
        _chosen = State(initialValue: gang)
    }

    /// Lamps of one room
    private struct Place: Identifiable {
        var id: String
        var name: String
        var lamps: [PlanItem]
    }

    private var room: String? { LampLinks.room(of: item, in: plan) }
    private var lamps: [PlanItem] { design.items.filter(\.isLamp) }
    private var near: [PlanItem] { lamps.filter { LampLinks.room(of: $0, in: plan) == room } }

    private var far: [Place] {
        var out: [Place] = []
        for r in plan.rooms where r.id != room {
            out.append(Place(id: r.id, name: r.name, lamps: lamps.filter { LampLinks.room(of: $0, in: plan) == r.id }))
        }
        if room != nil {
            out.append(Place(id: "", name: tr("Elsewhere", "أماكن أخرى"), lamps: lamps.filter { LampLinks.room(of: $0, in: plan) == nil }))
        }
        return out.filter { !$0.lamps.isEmpty }
    }

    var body: some View {
        let circuits = LightingCircuits.build(design)
        if let info = circuits.lightSwitch(item.id) {
            sections(info, circuits, min(max(chosen, 0), info.gangs.count - 1))
        }
    }

    @ViewBuilder
    private func sections(_ info: LightingCircuits.Switch, _ circuits: LightingCircuits, _ gang: Int) -> some View {
        let on = Set(info.lamps(gang))
        let all = Set(info.allLamps)
        head(info)
        LinkRunsAlert(lamps: circuits.lamps.filter { all.contains($0.id) && $0.problem != nil }, plan: plan, wiring: wiring, design: $design)
        here(info, circuits, gang, on, all)
        if isFarShown(all) {
            ForEach(far) { place in
                Section(place.name) { ForEach(place.lamps) { lamp in row(lamp, on, circuits, gang) } }
            }
        }
        if !lamps.isEmpty { quick(info, on, gang) }
    }

    private func head(_ info: LightingCircuits.Switch) -> some View {
        Section {
            LinkHeader(item: item, plan: plan)
            if info.gangs.count > 1 {
                Picker(tr("Button", "الزر"), selection: $chosen) {
                    ForEach(info.gangs.indices, id: \.self) { g in
                        Text(verbatim: LampLinks.buttonName(g) + " (\(info.lamps(g).count))").tag(g)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } footer: {
            if !info.partners.isEmpty { Text(partnersText(info.partners)) }
        }
    }

    private func partnersText(_ ids: [UUID]) -> String {
        let codes = LampLinks.codes(ids, design)
        return tr("Two-way with \(codes): the same lamps work from both.", "مفتاح سلم مع \(codes): نفس اللمبات تعمل من المفتاحين.")
    }

    private func here(_ info: LightingCircuits.Switch, _ circuits: LightingCircuits, _ gang: Int, _ on: Set<UUID>, _ all: Set<UUID>) -> some View {
        let name = LampLinks.buttonName(gang)
        let title = info.gangs.count > 1 ? tr("\(name) works", "\(name) يشغّل") : tr("The switch works", "المفتاح يشغّل")
        let others = lamps.count - near.count
        return Section {
            ForEach(near) { lamp in row(lamp, on, circuits, gang) }
            if near.isEmpty { Text(tr("No lamps in this room", "لا توجد لمبات في هذه الغرفة")).foregroundStyle(.secondary) }
            if others > 0, !isFarShown(all) {
                Button(tr("Lamps of other rooms (\(others))", "لمبات الغرف الأخرى (\(others))"), systemImage: "plus") { withAnimation { showsFar = true } }
            }
        } header: {
            Text(title)
        } footer: {
            Text(tr("Tap a lamp to put it on the button, and again to take it off.", "اضغط على اللمبة لتعمل من هذا الزر، ومرة أخرى لإزالتها منه."))
        }
    }

    private func isFarShown(_ all: Set<UUID>) -> Bool {
        if showsFar { return true }
        for place in far where place.lamps.contains(where: { all.contains($0.id) }) { return true }
        return false
    }

    private func row(_ lamp: PlanItem, _ on: Set<UUID>, _ circuits: LightingCircuits, _ gang: Int) -> some View {
        let mine = on.contains(lamp.id)
        let problem = mine ? circuits.lamp(lamp.id)?.problem : nil
        let note = problem?.title ?? (mine ? tr("Works from this button", "تعمل من هذا الزر") : LampLinks.caption(lamp.id, circuits, design))
        return LinkRow(item: lamp, title: lamp.catalog.title + " · " + lamp.code, note: note, isWarning: problem != nil, isOn: mine) {
            give([lamp.id], mine ? .noSwitch : .button(item.id, gang))
        }
    }

    private func give(_ ids: [UUID], _ choice: LampChoice) {
        design = LampLinks.apply([LampLinks.Change(lamps: ids, choice: choice)], to: design, plan: plan, wiring: wiring)
    }

    private func quick(_ info: LightingCircuits.Switch, _ on: Set<UUID>, _ gang: Int) -> some View {
        let several = info.gangs.count > 1
        let every = several ? tr("All lamps of the room on this button", "كل لمبات الغرفة على هذا الزر") : tr("All lamps of the room", "كل لمبات الغرفة")
        return Section(tr("Quick choices", "اختيار سريع")) {
            if !near.isEmpty {
                Button(every, systemImage: "lightbulb.2") { give(near.map(\.id), .button(item.id, gang)) }
                    .disabled(near.allSatisfy { on.contains($0.id) })
            }
            if several {
                Button(tr("Share the lamps out over the buttons", "توزيع اللمبات على الأزرار"), systemImage: "wand.and.stars") {
                    design = LampLinks.spread(item.id, in: design, plan: plan, wiring: wiring)
                }
            }
            if lamps.contains(where: { $0.light?.switchId == item.id }) {
                Button(tr("Back to automatic", "الرجوع للاختيار التلقائي"), systemImage: "arrow.uturn.backward") {
                    design = LampLinks.automatic(item.id, in: design, plan: plan, wiring: wiring)
                }
            }
        }
    }
}

// MARK: - From the lamp

private struct LampSwitchSections: View {
    let item: PlanItem
    let plan: FloorPlanData
    let wiring: WiringSettings
    @Binding var design: TradeDesign

    /// Those of the lamp's room first
    private var switches: [PlanItem] {
        let room = LampLinks.room(of: item, in: plan)
        let all = design.items.filter(\.isLightSwitch)
        let near = all.filter { LampLinks.room(of: $0, in: plan) == room }
        let nearIds = Set(near.map(\.id))
        return near + all.filter { !nearIds.contains($0.id) }
    }

    private var isAutomatic: Bool { item.lightSpec.choice == .automatic }

    private func choose(_ choice: LampChoice) {
        design = LampLinks.apply([LampLinks.Change(lamps: [item.id], choice: choice)], to: design, plan: plan, wiring: wiring)
    }

    var body: some View {
        let circuits = LightingCircuits.build(design)
        let info = circuits.lamp(item.id)
        Section { LinkHeader(item: item, plan: plan) }
        if let info, info.problem != nil, info.problem != .unlinked {
            LinkRunsAlert(lamps: [info], plan: plan, wiring: wiring, design: $design)
        }
        Section(tr("Works from", "تعمل من")) {
            LinkRow(item: nil, title: tr("Automatic", "تلقائي"), note: automaticNote(circuits), isOn: isAutomatic) { choose(.automatic) }
            LinkRow(item: nil, title: tr("No switch", "بدون مفتاح"), note: "", isOn: item.lightSpec.choice == .noSwitch) { choose(.noSwitch) }
        }
        ForEach(switches) { s in
            if let w = circuits.lightSwitch(s.id) { section(s, w, info) }
        }
        if switches.isEmpty {
            Section { Text(tr("There are no light switches in this project yet.", "لا توجد مفاتيح إضاءة في هذا المشروع بعد.")).foregroundStyle(.secondary) }
        }
    }

    private func automaticNote(_ circuits: LightingCircuits) -> String {
        let note = tr("The switch its wires come from", "المفتاح الذي يصل منه السلك")
        guard isAutomatic, circuits.lamp(item.id)?.switches.isEmpty == false else { return note }
        return note + ": " + LampLinks.caption(item.id, circuits, design)
    }

    /// The switch's room, and whether the lamp works from it by itself
    private func place(_ s: PlanItem, _ info: LightingCircuits.Lamp?) -> String {
        var parts: [String] = []
        if let name = s.roomId.flatMap({ plan.room($0)?.name }) { parts.append(name) }
        if isAutomatic, info?.switches.first == s.id { parts.append(tr("works it now", "تعمل منه الآن")) }
        return parts.joined(separator: " · ")
    }

    private func section(_ s: PlanItem, _ w: LightingCircuits.Switch, _ info: LightingCircuits.Lamp?) -> some View {
        let mine = !isAutomatic && (info?.switches.contains(s.id) ?? false)
        let place = self.place(s, info)
        return Section {
            if w.gangs.count > 1 {
                LinkHeader(item: s, plan: plan, note: place)
                ForEach(w.gangs.indices, id: \.self) { g in
                    LinkRow(item: nil, title: LampLinks.buttonName(g), note: others(w, g), isOn: mine && info?.gang == g) { choose(.button(s.id, g)) }
                }
            } else {
                LinkRow(item: s, title: s.catalog.title + " · " + s.code, note: [place, others(w, 0)].filter { !$0.isEmpty }.joined(separator: " · "), isOn: mine) {
                    choose(.button(s.id, nil))
                }
            }
        }
    }

    /// The other lamps of a button
    private func others(_ w: LightingCircuits.Switch, _ gang: Int) -> String {
        let list = w.lamps(gang).filter { $0 != item.id }
        guard !list.isEmpty else { return tr("no other lamps", "لا توجد لمبات أخرى") }
        return tr("with", "مع") + " " + LampLinks.codes(list, design)
    }
}

// MARK: - Pieces

private struct LinkHeader: View {
    let item: PlanItem
    let plan: FloorPlanData
    var note: String?

    private var text: String { note ?? item.roomId.flatMap { plan.room($0)?.name } ?? "" }

    var body: some View {
        HStack(spacing: 12) {
            LinkIcon(item: item, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.catalog.title + " · " + item.code).font(.headline)
                if !text.isEmpty { Text(verbatim: text).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct LinkIcon: View {
    let item: PlanItem
    let size: CGFloat

    var body: some View {
        Image(systemName: item.catalog.icon).foregroundStyle(item.color)
            .frame(width: size, height: size)
            .background(item.color.opacity(0.12), in: RoundedRectangle(cornerRadius: size / 4))
    }
}

/// Something to choose, with a tick
private struct LinkRow: View {
    let item: PlanItem?
    let title: String
    let note: String
    var isWarning = false
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let item { LinkIcon(item: item, size: 34) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).foregroundStyle(Color.primary)
                    if !note.isEmpty { Text(verbatim: note).font(.caption).foregroundStyle(isWarning ? Color.orange : Color.secondary) }
                }
                Spacer(minLength: 0)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Lamps that stay dark for want of a run
private struct LinkRunsAlert: View {
    let lamps: [LightingCircuits.Lamp]
    let plan: FloorPlanData
    let wiring: WiringSettings
    @Binding var design: TradeDesign

    var body: some View {
        if let problem = lamps.first?.problem {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(problem.title, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    Text(verbatim: LampLinks.codes(lamps.map(\.id), design) + " · " + problem.fix).font(.caption).foregroundStyle(.secondary)
                }
                Button(tr("Lay the runs", "مدّ الخطوط تلقائيًا"), systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                    design = RoutePlanner.run(plan, design: design, trade: .electrical, settings: wiring).design
                }
            }
        }
    }
}

/// For an element's card: what each button of the switch works, or where the lamp is worked from. Opens the choice.
struct LampLinkStrip: View {
    let item: PlanItem
    let plan: FloorPlanData
    let design: TradeDesign
    let onDesign: (TradeDesign) -> Void

    @EnvironmentObject private var settingsStore: SettingsStore
    @State private var target: LampLinkTarget?

    var body: some View {
        if item.isLamp || item.isLightSwitch {
            lines(LightingCircuits.build(design))
                .sheet(item: $target) { target in
                    LampLinkSheet(target: target, plan: plan, wiring: settingsStore.settings.wiring, design: design, onDone: onDesign)
                }
        }
    }

    private func lines(_ circuits: LightingCircuits) -> some View {
        VStack(spacing: 6) {
            if item.isLamp {
                line(tr("Works from", "تعمل من"), LampLinks.caption(item.id, circuits, design), circuits.lamp(item.id)?.problem != nil, 0)
            } else if let info = circuits.lightSwitch(item.id) {
                ForEach(info.gangs.indices, id: \.self) { g in button(info, g, circuits) }
            }
        }
    }

    private func button(_ info: LightingCircuits.Switch, _ g: Int, _ circuits: LightingCircuits) -> some View {
        let lamps = info.lamps(g)
        let name = LampLinks.buttonName(g)
        let lead = info.gangs.count > 1 ? tr("\(name) works", "\(name) يشغّل") : tr("Works", "يشغّل")
        let text = lamps.isEmpty ? tr("Choose its lamps", "اختر اللمبات") : LampLinks.codes(lamps, design)
        let warns = lamps.contains { id in circuits.lamp(id)?.problem != nil }
        return line(lead, text, warns, g)
    }

    private func line(_ lead: String, _ text: String, _ warns: Bool, _ gang: Int) -> some View {
        Button { target = LampLinkTarget(id: item.id, gang: gang) } label: {
            HStack(spacing: 8) {
                Image(systemName: item.isLamp ? "lightswitch.on" : "lightbulb").foregroundStyle(Color.accentColor)
                Text(verbatim: lead).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength: 0)
                if warns { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
