import SwiftUI

extension WireColor {
    var swatch: Color { Color(uiColor: drawingColor.ui) }
}

/// One small coloured dot per wire (a cable shows as a square)
struct ConductorDots: View {
    let conductors: [Conductor]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(conductors.enumerated()), id: \.offset) { _, c in
                if c.role.isCable {
                    RoundedRectangle(cornerRadius: 2).fill(c.color.swatch)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 9, height: 9)
                } else {
                    Circle().fill(c.color.swatch).overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 9, height: 9)
                }
            }
        }
        .accessibilityLabel(conductors.map(\.title).joined(separator: ", "))
    }
}

/// The wires (or cables) in a run: how many, what each carries, its size and its colour
struct ConductorListEditor: View {
    @Binding var conductors: [Conductor]

    static let sizes: [Double] = [0.75, 1, 1.5, 2.5, 4, 6, 10, 16, 25]

    var body: some View {
        ForEach(Array(conductors.enumerated()), id: \.offset) { i, c in
            row(i, c)
        }
        .onDelete { conductors.remove(atOffsets: $0) }
        Menu {
            Button(tr("Wire", "سلك")) { conductors.append(nextWire) }
            Button(tr("Data cable (Cat6)", "كابل شبكة (Cat6)")) { conductors.append(.cable("Cat6")) }
            Button(tr("TV cable (coax)", "كابل دش (كواكسيال)")) { conductors.append(Conductor(role: .signal, color: .white, cable: "Coax")) }
            Button(tr("Telephone cable", "كابل تليفون")) { conductors.append(Conductor(role: .signal, color: .grey, cable: "Tel 2P")) }
        } label: {
            Label(tr("Add a wire or cable", "إضافة سلك أو كابل"), systemImage: "plus.circle")
        }
        if !conductors.isEmpty {
            Text(tr("\(conductors.count) in this run: ", "\(conductors.count) في هذا التمديد: ") + summary)
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var summary: String {
        let wires = conductors.filter { !$0.role.isCable }, cables = conductors.filter { $0.role.isCable }
        return [wires.isEmpty ? nil : RouteDrawing.wireText(wires) + " " + tr("mm²", "مم²"),
                cables.isEmpty ? nil : RouteDrawing.cableText(cables)].compactMap { $0 }.joined(separator: " + ")
    }

    /// Next wire in the usual order: line, neutral, earth
    private var nextWire: Conductor {
        let size = conductors.last(where: { !$0.role.isCable })?.sizeMM2 ?? 2.5
        let roles = Set(conductors.map(\.role))
        if !roles.contains(.line) && !roles.contains(.switched) { return .wire(.line, .red, size) }
        if !roles.contains(.neutral) { return .wire(.neutral, .black, size) }
        if !roles.contains(.earth) { return .wire(.earth, .yellowGreen, size) }
        return .wire(.line, .brown, size)
    }

    private func binding(_ i: Int, _ c: Conductor) -> Binding<Conductor> {
        Binding(get: { conductors.indices.contains(i) ? conductors[i] : c },
                set: { if conductors.indices.contains(i) { conductors[i] = $0 } })
    }

    @ViewBuilder private func row(_ i: Int, _ c: Conductor) -> some View {
        let value = binding(i, c)
        HStack(spacing: 8) {
            if c.role.isCable {
                RoundedRectangle(cornerRadius: 3).fill(c.color.swatch).frame(width: 16, height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.3), lineWidth: 0.5))
                TextField(tr("Cable", "الكابل"), text: value.cable).frame(minWidth: 60)
                Spacer(minLength: 0)
            } else {
                Circle().fill(c.color.swatch).frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 0.5))
                Picker(tr("Carries", "الوظيفة"), selection: value.role) {
                    ForEach(ConductorRole.allCases.filter { !$0.isCable }) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
                Spacer(minLength: 0)
                Picker(tr("Size", "المقاس"), selection: value.sizeMM2) {
                    ForEach(sizes(including: c.sizeMM2), id: \.self) { Text(Conductor.size($0) + " " + tr("mm²", "مم²")).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            Picker(tr("Colour", "اللون"), selection: value.color) {
                ForEach(WireColor.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    private func sizes(including s: Double) -> [Double] { Self.sizes.contains(s) ? Self.sizes : (Self.sizes + [s]).sorted() }
}

/// Run settings of a trade: one line per kind of run, the slack left in boxes and the level under the ceiling
struct WiringSettingsSection: View {
    @EnvironmentObject private var store: SettingsStore
    let trade: Trade

    private var kinds: [CircuitKind] { CircuitKind.automatic(for: trade) + [.manual] }

    var body: some View {
        Section {
            ForEach(kinds) { kind in
                NavigationLink {
                    CircuitKindEditor(kind: kind, trade: trade)
                } label: {
                    HStack {
                        Label(kind.title, systemImage: kind.icon)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(summary(kind)).font(.caption).foregroundStyle(.secondary)
                            if trade == .electrical { ConductorDots(conductors: store.settings.wiring.conductors(kind)) }
                        }
                    }
                }
            }
            if trade == .electrical {
                CentimeterStepper(title: tr("Wire left in each box", "طول السلك المتروك في كل علبة"), value: $store.settings.wiring.slack,
                                  range: 0...1, step: 0.05)
            }
            CentimeterStepper(title: tr("Runs below the ceiling", "منسوب التمديد تحت السقف"), value: $store.settings.wiring.ceilingDrop,
                              range: 0...0.6, step: 0.05)
        } header: {
            Text(tr("Runs", "التمديدات"))
        } footer: {
            Text(tr("Auto runs rise from each point into the ceiling (or drop under the floor when set), then go straight at right angles, sharing paths where they can. Each kind has its own conduit size and wires.",
                    "التمديدات التلقائية تطلع من كل نقطة إلى السقف (أو تنزل تحت الأرض إذا حُددت أرضية)، ثم تمشي بخطوط مستقيمة وزوايا قائمة في مجموعات قدر الإمكان. لكل نوع قطر خرطوم وأسلاك خاصة به."))
        }
    }

    private func summary(_ kind: CircuitKind) -> String {
        let w = store.settings.wiring
        var parts = ["Ø\(w.conduit(kind))"]
        let wires = w.conductors(kind).filter { !$0.role.isCable }, cables = w.conductors(kind).filter { $0.role.isCable }
        if !wires.isEmpty { parts.append(RouteDrawing.wireText(wires)) }
        if !cables.isEmpty { parts.append(RouteDrawing.cableText(cables)) }
        parts.append(w.isUnderFloor(kind) ? tr("floor", "أرضي") : tr("ceiling", "سقف"))
        if kind != .manual, !w.makes(kind) { parts.append(tr("off", "متوقف")) }
        return parts.joined(separator: " · ")
    }
}

/// One kind of run: made automatically or not, its conduit, under the floor or not, and its wires
struct CircuitKindEditor: View {
    @EnvironmentObject private var store: SettingsStore
    let kind: CircuitKind
    let trade: Trade

    static let diameters = [16, 20, 25, 32, 40, 50, 63, 75, 110]

    private var key: String { kind.rawValue }
    private var makes: Binding<Bool> {
        Binding(get: { store.settings.wiring.makes(kind) }, set: { store.settings.wiring.disabled[key] = $0 ? nil : true })
    }
    private var conduit: Binding<Int> {
        Binding(get: { store.settings.wiring.conduit(kind) }, set: { store.settings.wiring.conduitMM[key] = $0 })
    }
    private var underFloor: Binding<Bool> {
        Binding(get: { store.settings.wiring.isUnderFloor(kind) }, set: { store.settings.wiring.underFloor[key] = $0 })
    }
    private var conductors: Binding<[Conductor]> {
        Binding(get: { store.settings.wiring.conductors(kind) }, set: { store.settings.wiring.conductors[key] = $0 })
    }

    var body: some View {
        Form {
            Section {
                if kind != .manual {
                    Toggle(tr("Lay automatically", "تمديد تلقائي"), isOn: makes)
                }
                Picker(kind.isPipe ? tr("Pipe size", "قطر الماسورة") : tr("Conduit size", "قطر الخرطوم"), selection: conduit) {
                    ForEach(diameters, id: \.self) { Text("Ø\($0) " + tr("mm", "مم")).tag($0) }
                }
                Toggle(tr("Under the floor", "تمديد أرضي"), isOn: underFloor).disabled(kind == .drain)
            } footer: {
                Text(kind == .drain ? tr("Drains always run under the floor; a WC gets 110 mm.", "الصرف دائمًا أرضي؛ والمرحاض 110 مم.")
                     : tr("Not ticked: the run goes up into the ceiling. Ticked: it goes down under the floor.",
                          "بدون علامة: التمديد يطلع إلى السقف. مع العلامة: ينزل تحت الأرض."))
            }
            if !kind.isPipe {
                Section {
                    ConductorListEditor(conductors: conductors)
                } header: {
                    Text(tr("Wires in each run", "الأسلاك في كل تمديد"))
                } footer: {
                    Text(tr("Used for new runs of this kind. Each run can be changed on its own.", "تُستخدم للتمديدات الجديدة من هذا النوع، ويمكن تعديل كل تمديد على حدة."))
                }
            }
            Section {
                Button(tr("Standard values", "القيم القياسية"), role: .destructive) {
                    store.settings.wiring.conduitMM[key] = nil
                    store.settings.wiring.conductors[key] = nil
                    store.settings.wiring.underFloor[key] = nil
                    store.settings.wiring.disabled[key] = nil
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var diameters: [Int] {
        let d = store.settings.wiring.conduit(kind)
        return Self.diameters.contains(d) ? Self.diameters : (Self.diameters + [d]).sorted()
    }
}

/// The runs of a trade: lay them automatically, the runs drawn by hand (between sockets, extra runs), and the auto runs
/// by purpose. Tap a run to change its conduit, wires or route.
struct RunsListView: View {
    @Binding var design: TradeDesign
    let plan: FloorPlanData
    let trade: Trade
    let settings: TradeSettings
    let onDrawManual: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing: TradeRoute?
    @State private var message: String?
    @State private var confirmClear = false

    private var routes: [TradeRoute] { design.routes.filter { $0.layer.trade == trade }.sorted { $0.code < $1.code } }
    private var manual: [TradeRoute] { routes.filter { !$0.isAuto } }
    private var autoKinds: [CircuitKind] { CircuitKind.allCases.filter { k in routes.contains { $0.isAuto && $0.kind == k } } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    totals
                    Button {
                        let out = RoutePlanner.run(plan, design: design, trade: trade, settings: settings.wiring)
                        design = out.design
                        message = RunsListView.outcomeText(out)
                    } label: {
                        Label(tr("Lay the runs automatically", "رسم التمديدات تلقائيًا"), systemImage: "wand.and.stars")
                    }
                    if routes.contains(where: \.isAuto) {
                        Button(role: .destructive) { confirmClear = true } label: {
                            Label(tr("Remove the auto runs", "حذف التمديدات التلقائية"), systemImage: "trash")
                        }
                    }
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text(tr("Your manual runs, and auto runs you changed, are kept when the runs are laid again.",
                            "تمديداتك اليدوية والتمديدات التلقائية التي عدّلتها تبقى كما هي عند إعادة الرسم."))
                }
                Section {
                    ForEach(manual) { row($0) }
                    Button {
                        dismiss()
                        onDrawManual()
                    } label: {
                        Label(tr("Draw a manual run", "رسم تمديد يدوي"), systemImage: "hand.draw")
                    }
                } header: {
                    Text(tr("Manual and extra runs", "التمديدات اليدوية والإضافية"))
                } footer: {
                    Text(tr("For runs inside a room between sockets, or any extra run: tap the start element, the bends, then the end element.",
                            "للتمديدات داخل الغرفة بين البرايز وبعضها أو أي تمديد إضافي: اضغط على عنصر البداية ثم نقاط الانحناء ثم عنصر النهاية."))
                }
                ForEach(autoKinds) { kind in
                    Section {
                        ForEach(routes.filter { $0.isAuto && $0.kind == kind }) { row($0) }
                    } header: {
                        Label(kind.title, systemImage: kind.icon)
                    }
                }
            }
            .navigationTitle(tr("Runs", "التمديدات") + " – " + trade.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { dismiss() }.fontWeight(.semibold) } }
            .confirmationDialog(tr("Remove all auto runs of this trade?", "حذف كل التمديدات التلقائية لهذا التخصص؟"),
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button(tr("Remove", "حذف"), role: .destructive) {
                    design = RoutePlanner.clear(design, trade: trade)
                    message = nil
                }
            }
            .sheet(item: $editing) { route in
                RouteForm(design: design, route: route,
                          onSave: { value in design.put(value); editing = nil },
                          onDelete: { design.routes.removeAll { $0.id == route.id }; editing = nil })
            }
        }
    }

    static func outcomeText(_ out: RoutePlanner.Outcome) -> String {
        if out.made == 0 {
            return tr("Nothing to join: add switches, lights, sockets, a panel or an IT box (or water points, a valve and a chamber).",
                      "لا يوجد ما يتم توصيله: أضف مفاتيح وإضاءة وبرايز وطبلون أو صندوق شبكة (أو نقاط مياه ومحبس وغرفة تفتيش).")
        }
        var text = tr("\(out.made) runs laid", "تم رسم \(out.made) تمديد")
        if out.kept > 0 { text += tr(", \(out.kept) of yours kept", "، مع الإبقاء على \(out.kept) من تمديداتك") }
        if out.boxes > 0 { text += tr(", \(out.boxes) room boxes added", "، وإضافة \(out.boxes) بواط للغرف") }
        return text
    }

    private var totals: some View {
        let conduit = routes.reduce(0) { $0 + $1.length(in: design) * Double($1.quantity) }
        let wire = routes.reduce(0) { r, route in
            r + route.conductorLength(in: design, slack: settings.wiring.slack) * Double(route.quantity * route.conductors.filter { !$0.role.isCable }.count)
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(tr("\(routes.count) runs · \(manual.count) manual", "\(routes.count) تمديد · \(manual.count) يدوي")).font(.subheadline.weight(.semibold))
            Text((trade == .plumbing ? tr("Pipes", "المواسير") : tr("Conduits", "الخراطيم")) + ": " + Units.meters(conduit) + " " + tr("m", "م"))
                .font(.caption)
            if trade == .electrical {
                Text(tr("Wires", "الأسلاك") + ": " + Units.meters(wire) + " " + tr("m", "م")).font(.caption)
            }
        }
    }

    private func row(_ r: TradeRoute) -> some View {
        let a = design.item(r.startId), b = design.item(r.endId)
        return Button { editing = r } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.code) · \(a?.code ?? "?") → \(b?.code ?? "?")").font(.subheadline.weight(.semibold))
                    Text("\(a?.catalog.title ?? "") → \(b?.catalog.title ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("Ø\(r.diameterMM) · \(Units.meters(r.length(in: design))) \(tr("m", "م")) · "
                         + (r.underFloor ? tr("under the floor", "أرضي") : tr("ceiling", "سقف"))
                         + (r.conductorSummary.isEmpty ? "" : " · " + r.conductorSummary))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                ConductorDots(conductors: r.conductors)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The runs joined to an element, with their wires, shown under it when it is selected
struct ItemRunsStrip: View {
    let item: PlanItem
    let design: TradeDesign
    let onRun: (TradeRoute) -> Void

    var body: some View {
        let runs = design.routes.filter { $0.startId == item.id || $0.endId == item.id }
        if !runs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(runs) { r in
                        let other = design.item(r.startId == item.id ? r.endId : r.startId)
                        Button { onRun(r) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.right").font(.caption2)
                                Text(other.map { "\($0.code) \($0.catalog.title)" } ?? r.code).font(.caption2.weight(.semibold)).lineLimit(1)
                                Text(chipText(r)).font(.caption2).foregroundStyle(.secondary)
                                ConductorDots(conductors: r.conductors)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func chipText(_ r: TradeRoute) -> String {
        let wires = r.conductors.filter { !$0.role.isCable }
        if !wires.isEmpty { return tr("\(wires.count) wires", "\(wires.count) سلك") }
        if !r.conductors.isEmpty { return RouteDrawing.cableText(r.conductors) }
        return "Ø\(r.diameterMM)"
    }
}
