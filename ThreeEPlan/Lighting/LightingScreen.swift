import SwiftUI

/// The project's lighting: lamps at their places, worked by their switches and lighting only when their runs are laid,
/// the time of day, and how much light each room gets.
struct LightingScreen: View {
    private enum Panel: Identifiable, Equatable {
        case switches, view, report, library, lamp(UUID), links(UUID, Int)

        var id: String {
            switch self {
            case .switches: return "switches"
            case .view: return "view"
            case .report: return "report"
            case .library: return "library"
            case .lamp(let id): return id.uuidString
            case .links(let id, let gang): return id.uuidString + "/\(gang)"
            }
        }
    }

    let plan: FloorPlanData
    let projectName: String
    /// Opens the electrical trade
    let onTrades: () -> Void

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: LightingModel
    @State private var panel: Panel?
    @State private var picture: LightPicture?
    /// What one can do inside a room, shown for a moment
    @State private var showsHelp = false

    init(project: Project, folder: URL, onSave: @escaping (TradeDesign) -> Void, onTrades: @escaping () -> Void) {
        plan = project.plan
        projectName = project.name
        self.onTrades = onTrades
        _model = StateObject(wrappedValue: LightingModel(project: project, folder: folder, save: onSave))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                scene
                LightTimeBar(model: model)
                tools
            }
            .navigationTitle(tr("Realistic lighting", "الإضاءة الواقعية"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toast($model.toast)
        }
        .sheet(item: $panel) { panel in sheet(panel) }
        .sheet(item: $picture) { p in
            NavigationStack { LightPictureView(picture: p, name: projectName) }
        }
        .onAppear {
            model.onLamp = { id in panel = .lamp(id) }
            model.onEmptyButton = { id, gang in panel = .links(id, gang) }
            model.open()
            if DemoMode.screen == "lightlinks", let s = model.design.items.first(where: { $0.gangCount > 1 }) { panel = .links(s.id, 0) }
            if DemoMode.screen == "lightfrom", let lamp = model.design.items.first(where: \.isLamp) { panel = .links(lamp.id, 0) }
            if DemoMode.screen == "lightlamp", let lamp = model.design.items.first(where: \.isLamp) { panel = .lamp(lamp.id) }
            if DemoMode.screen == "lightswitches" { panel = .switches }
            if DemoMode.screen == "lightmap" { panel = .report }
        }
        .onDisappear { model.stop() }
        .task(id: model.inside) {
            showsHelp = model.inside
            guard model.inside else { return }
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { withAnimation { showsHelp = false } }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button(tr("Close", "إغلاق")) { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
            Button {
                if let image = model.stage.picture() { picture = LightPicture(image: image) }
            } label: {
                Image(systemName: "camera").accessibilityLabel(tr("Save a picture", "حفظ صورة"))
            }
        }
    }

    // MARK: - Scene

    private var scene: some View {
        LightSceneView(stage: model.stage)
            .ignoresSafeArea(edges: .horizontal)
            .overlay(alignment: .topTrailing) { sceneButtons }
            .overlay(alignment: .topLeading) { if model.map { LuxLegend().padding(10) } }
            .overlay(alignment: .top) { if model.progress < 1 { progressBar } }
            .overlay(alignment: .bottom) { hint }
    }

    private var progressBar: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(.white)
            Text(verbatim: tr("Working out the light…", "جارٍ حساب الإضاءة…") + " " + LightText.share(model.progress)).font(.footnote)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.6), in: Capsule())
        .foregroundStyle(.white)
        .padding(.top, 10)
        .allowsHitTesting(false)
    }

    private var sceneButtons: some View {
        VStack(spacing: 10) {
            let on = model.anyOn
            SceneButton(icon: "power", isOn: on, label: on ? tr("Turn all lamps off", "إطفاء كل اللمبات") : tr("Turn all lamps on", "تشغيل كل اللمبات")) {
                model.turnAll(on: !on)
            }
            if model.inside {
                SceneButton(icon: "cube", isOn: true, label: tr("Look from above", "العرض من أعلى")) { model.overview() }
            }
            Menu {
                ForEach(plan.rooms) { room in
                    Button(room.name, systemImage: "figure.walk") { model.enter(room.id) }
                }
            } label: {
                Image(systemName: "figure.stand").font(.title3).frame(width: 44, height: 44)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityLabel(tr("Stand inside a room", "الوقوف داخل غرفة"))
        }
        .padding(10)
    }

    @ViewBuilder
    private var hint: some View {
        let dark = model.circuits.lamps.filter { $0.problem != nil }.count
        if model.progress >= 1 {
            if model.circuits.lamps.isEmpty {
                LightHint(icon: "lightbulb", text: tr("There are no lamps in this project yet.", "لا توجد لمبات في هذا المشروع بعد."), button: tr("Add lamps", "إضافة لمبات"), action: leaveForTrades)
            } else if dark > 0, model.state.needsRuns {
                LightHint(icon: "exclamationmark.triangle", text: tr("\(dark) lamps do not work: their runs are not laid properly.", "\(dark) لمبة لا تعمل: خطوطها غير ممدودة بطريقة صحيحة."),
                          button: tr("Show", "عرض")) { panel = .switches }
            } else if showsHelp {
                LightHint(icon: "hand.draw", text: tr("Drag to look around; tap the floor to walk; tap a switch to work it", "اسحب للنظر حولك، واضغط على الأرضية للتحرك، وعلى المفتاح لتشغيله"))
            }
        }
    }

    private func leaveForTrades() {
        panel = nil
        dismiss()
        onTrades()
    }

    // MARK: - Tools

    private var tools: some View {
        HStack(alignment: .top) {
            tool(tr("Switches", "المفاتيح"), "switch.2", panel == .switches) { panel = .switches }
            tool(tr("View", "العرض"), "eye", panel == .view) { panel = .view }
            tool(tr("Light levels", "شدة الإضاءة"), "gauge.with.dots.needle.50percent", panel == .report) { panel = .report }
            tool(tr("Lux map", "خريطة اللوكس"), "square.grid.3x3.fill", model.map) { model.map.toggle() }
            tool(tr("IES library", "مكتبة IES"), "books.vertical", panel == .library) { panel = .library }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    private func tool(_ title: String, _ icon: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.title3).frame(height: 24)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func sheet(_ panel: Panel) -> some View {
        NavigationStack {
            content(panel)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { self.panel = nil }.fontWeight(.semibold) } }
        }
        .presentationDetents(detents(panel))
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        .presentationContentInteraction(.scrolls)
    }

    private func detents(_ panel: Panel) -> Set<PresentationDetent> {
        switch panel {
        case .library: return [.large]
        case .links: return DemoMode.isActive ? [.large] : [.fraction(0.42), .large]
        default: return [.fraction(0.42), .large]
        }
    }

    @ViewBuilder
    private func content(_ panel: Panel) -> some View {
        switch panel {
        case .switches:
            LightSwitchesPanel(model: model, onLamp: { self.panel = .lamp($0) }, onRuns: { model.layRuns(settingsStore.settings.wiring) }, onTrades: leaveForTrades)
        case .view: LightViewPanel(model: model)
        case .report: LightReportPanel(model: model)
        case .library: IESLibraryList()
        case .lamp(let id): LampPanel(model: model, id: id)
        case .links(let id, let gang):
            LampLinkEditor(itemId: id, plan: plan, wiring: settingsStore.settings.wiring, design: model.editable, gang: gang)
        }
    }
}

// MARK: - Pieces of the scene

private struct SceneButton: View {
    let icon: String
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(width: 44, height: 44)
                .foregroundStyle(isOn ? Color.white : Color.accentColor)
                .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial), in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel(label)
    }
}

private struct LightHint: View {
    let icon: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.footnote)
            if let button { Button(button, action: action).font(.footnote.weight(.semibold)) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(10)
    }
}

private struct LuxLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(LightPainter.legend.indices, id: \.self) { k in
                let step = LightPainter.legend[k]
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(uiColor: step.color.ui)).frame(width: 16, height: 12)
                    Text(verbatim: String(step.lux)).font(.caption2.monospacedDigit())
                }
            }
            Text(tr("lux", "لوكس")).font(.caption2).opacity(0.7)
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }
}

/// The time of day, and how much of its light comes in
private struct LightTimeBar: View {
    @ObservedObject var model: LightingModel

    private var share: Double { DayLight.at(hour: model.state.hour, amount: model.state.daylight).share }

    private var clock: String {
        let minutes = Int((model.state.hour * 60).rounded()) % 1440
        let hour = minutes / 60
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d ", twelve, minutes % 60) + (hour < 12 ? tr("AM", "ص") : tr("PM", "م"))
    }

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DayLight.moments) { m in
                        LightChip(title: m.title, isOn: abs(model.state.hour - m.hour) < 0.01) { model.state.hour = m.hour }
                    }
                }
                .padding(.horizontal)
            }
            HStack(spacing: 10) {
                Image(systemName: share > 0 ? "sun.max" : "moon.stars").frame(width: 24)
                Slider(value: $model.state.hour, in: 0...24, step: 0.25).tint(.orange)
                Text(verbatim: clock).font(.footnote.monospacedDigit()).frame(width: 70)
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal)
            HStack(spacing: 10) {
                Text(tr("Daylight", "إضاءة البيئة")).font(.footnote).foregroundStyle(.secondary)
                Slider(value: $model.state.daylight, in: 0...1, step: 0.05).environment(\.layoutDirection, .leftToRight)
                Text(verbatim: LightText.share(share)).font(.footnote.monospacedDigit()).frame(width: 46)
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }
}

// MARK: - Panels

private struct LampPanel: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject var model: LightingModel
    let id: UUID

    var body: some View {
        if let item = model.design.item(id) {
            LampLightForm(item: item, plan: model.plan, design: model.editable, wiring: settingsStore.settings.wiring, spec: spec,
                          onShare: { model.share(id, inRoom: $0) }, onReset: { model.resetLight(id) })
                .onAppear { model.stage.choose(id.uuidString) }
                .onDisappear { model.stage.choose(nil) }
        } else {
            Text(tr("This lamp no longer exists", "هذه اللمبة لم تعد موجودة"))
        }
    }

    private var spec: Binding<LightSpec> {
        Binding(get: { model.design.item(id)?.lightSpec ?? LightSpec() }, set: { new in model.setLight([id]) { $0 = new } })
    }
}

private struct LightViewPanel: View {
    @ObservedObject var model: LightingModel

    var body: some View {
        Form {
            Section {
                LightSliderRow(title: tr("Exposure", "سطوع الصورة"), text: LightText.share(model.show.gain), value: $model.show.gain, range: 0.3...2.5, step: 0.05)
                Toggle(tr("Ceilings", "السقف"), isOn: $model.show.ceiling)
                Toggle(tr("Glow around lamps", "وهج حول اللمبات"), isOn: $model.show.halo)
                Toggle(tr("Beams of light", "مخاريط الضوء"), isOn: $model.show.cones)
                Toggle(tr("Lux map", "خريطة شدة الإضاءة (لوكس)"), isOn: $model.map)
            }
            Section {
                Toggle(tr("Lamps need their runs laid", "اللمبات تعمل فقط مع تمديدات صحيحة"), isOn: $model.state.needsRuns)
            } footer: {
                Text(tr("When off, every lamp lights even with no runs, to try the design first.", "عند إيقافه تضيء كل اللمبات حتى بدون تمديدات، لتجربة التصميم أولًا."))
            }
        }
        .navigationTitle(tr("View", "العرض"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LightReportPanel: View {
    @ObservedObject var model: LightingModel

    var body: some View {
        List {
            if model.rooms.isEmpty || model.progress < 1 {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(tr("Working out the light…", "جارٍ حساب الإضاءة…")).foregroundStyle(.secondary)
                }
            }
            ForEach(model.rooms) { room in
                Section { RoomLightRows(room: room) }
            }
            Section {
            } footer: {
                Text(tr("With every working lamp on, 80 cm above the floor, with no daylight.", "عند تشغيل كل اللمبات العاملة، على ارتفاع 80 سم من الأرض، وبدون ضوء النهار."))
            }
        }
        .navigationTitle(tr("Light in each room", "شدة الإضاءة في كل غرفة"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RoomLightRows: View {
    let room: LightBaker.RoomLight

    private var color: Color {
        switch room.verdict {
        case "low": return .orange
        case "high": return .blue
        default: return .green
        }
    }

    private func lux(_ v: Double) -> String { "\(Int(v.rounded())) " + tr("lux", "لوكس") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: room.name).font(.headline)
                Spacer()
                Text(room.lamps == 0 ? tr("No lamps", "بدون لمبات") : room.verdictTitle).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            }
            ProgressView(value: min(room.average / max(room.wanted * 1.6, 1), 1)).tint(color)
        }
        LabeledContent(tr("Average", "المتوسط"), value: lux(room.average))
        LabeledContent(tr("Wanted", "المطلوب"), value: lux(room.wanted))
        LabeledContent(tr("Lowest – highest", "الأقل – الأعلى"), value: "\(Int(room.lowest.rounded())) – \(Int(room.highest.rounded()))")
        LabeledContent(tr("Now", "الآن"), value: lux(room.now))
        LabeledContent(tr("Lamps working", "لمبات تعمل"), value: tr("\(room.working) of \(room.lamps)", "\(room.working) من \(room.lamps)"))
        LabeledContent(tr("Load", "الحمل"), value: "\(Int(room.watts.rounded())) " + tr("W", "واط") + " · " + LightText.number(room.wattsPerMetre, 1) + " " + tr("W/m²", "واط/م²"))
    }
}

private struct LightSwitchesPanel: View {
    @ObservedObject var model: LightingModel
    let onLamp: (UUID) -> Void
    let onRuns: () -> Void
    let onTrades: () -> Void

    private var dark: [LightingCircuits.Lamp] { model.circuits.lamps.filter { $0.problem != nil } }

    /// Lamps that no switch works
    private var loose: [LightingCircuits.Lamp] {
        var worked = Set<UUID>()
        for s in model.circuits.switches { worked.formUnion(s.allLamps) }
        return model.circuits.lamps.filter { !worked.contains($0.id) }
    }

    /// Rooms, then whatever is in none
    private struct Place: Identifiable {
        var id: String
        var name: String
    }

    private var places: [Place] {
        var out: [Place] = []
        for room in model.plan.rooms { out.append(Place(id: room.id, name: room.name)) }
        out.append(Place(id: "", name: tr("Elsewhere", "أماكن أخرى")))
        return out
    }

    private func isIn(_ id: UUID, _ place: String) -> Bool {
        let room = model.design.item(id)?.roomId ?? ""
        let known = model.plan.room(room) != nil
        return place.isEmpty ? !known : room == place
    }

    var body: some View {
        List {
            summary
            if !dark.isEmpty, model.state.needsRuns { alert }
            ForEach(places) { place in
                let here = model.circuits.switches.filter { isIn($0.id, place.id) }
                let without = loose.filter { isIn($0.id, place.id) }
                if !here.isEmpty || !without.isEmpty {
                    Section(place.name) {
                        ForEach(here, id: \.id) { s in SwitchRows(model: model, info: s, onLamp: onLamp) }
                        if !without.isEmpty {
                            LampChips(title: tr("Lamps with no switch", "لمبات بدون مفتاح"), lamps: without.map(\.id), model: model, onLamp: onLamp)
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("Switches and lamps", "المفاتيح واللمبات"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summary: some View {
        let levels = model.levels
        let on = levels.values.filter { $0 > 0 }.count
        var watts = 0.0
        for (id, level) in levels { watts += (model.design.item(id)?.lightSpec.watts ?? 0) * level }
        return Section {
            HStack {
                Button(tr("All on", "تشغيل الكل"), systemImage: "lightbulb.fill") { model.turnAll(on: true) }
                Spacer()
                Button(tr("All off", "إطفاء الكل"), systemImage: "lightbulb.slash") { model.turnAll(on: false) }
            }
            .buttonStyle(.bordered)
        } footer: {
            Text(tr("\(on) of \(model.circuits.lamps.count) lamps on · \(Int(watts.rounded())) W", "\(on) من \(model.circuits.lamps.count) لمبة مضاءة · \(Int(watts.rounded())) واط"))
        }
    }

    private var alert: some View {
        var titles: [String] = []
        for l in dark {
            if let t = l.problem?.title, !titles.contains(t) { titles.append(t) }
        }
        return Section {
            Label(tr("\(dark.count) lamps do not work", "\(dark.count) لمبة لا تعمل"), systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.orange)
            ForEach(titles, id: \.self) { t in
                Text(verbatim: t + " (" + codes(t) + ")").font(.footnote)
            }
            if let fix = dark.first?.problem?.fix { Text(fix).font(.footnote).foregroundStyle(.secondary) }
            HStack {
                Button(tr("Lay the runs", "مدّ الخطوط تلقائيًا"), systemImage: "point.topleft.down.to.point.bottomright.curvepath") { onRuns() }
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button(tr("Electrical", "الكهرباء")) { onTrades() }.buttonStyle(.bordered)
            }
        }
    }

    private func codes(_ title: String) -> String {
        dark.filter { $0.problem?.title == title }.compactMap { model.design.item($0.id)?.code }.joined(separator: "، ")
    }
}

/// One switch: its buttons, the lamps of each, and its dimmer
private struct SwitchRows: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject var model: LightingModel
    let info: LightingCircuits.Switch
    let onLamp: (UUID) -> Void

    private var blocked: Bool { info.problem != nil && model.state.needsRuns }

    var body: some View {
        if let item = model.design.item(info.id) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: item.catalog.icon).foregroundStyle(item.color)
                    Text(verbatim: item.catalog.title + " · " + item.code).font(.subheadline.weight(.semibold))
                }
                if !info.partners.isEmpty {
                    let names = info.partners.compactMap { model.design.item($0)?.code }.joined(separator: "، ")
                    Text(verbatim: tr("with", "مع") + " " + names).font(.caption).foregroundStyle(.secondary)
                }
                if blocked, let problem = info.problem {
                    Label(problem.title, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            ForEach(info.gangs.indices, id: \.self) { g in
                gang(g, item)
            }
            NavigationLink {
                LampLinkEditor(itemId: info.id, plan: model.plan, wiring: settingsStore.settings.wiring, design: model.editable)
            } label: {
                Label(tr("Choose its lamps", "اختيار لمبات المفتاح"), systemImage: "checklist").font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func gang(_ g: Int, _ item: PlanItem) -> some View {
        let lamps = info.lamps(g)
        Toggle(isOn: isOn(g)) {
            LampChips(title: info.gangs.count > 1 ? tr("Button \(g + 1)", "الزر \(g + 1)") : tr("Lamps", "اللمبات"), lamps: lamps, model: model, onLamp: onLamp)
        }
        if item.typeId == "el.swdim" {
            let key = LightingCircuits.key(info.id, g)
            LightSliderRow(title: tr("Dimmer", "الديمر"), text: LightText.share(model.state.levels[key] ?? 1),
                           value: Binding(get: { model.state.levels[key] ?? 1 }, set: { model.state.levels[key] = $0 }), range: 0.05...1, step: 0.05)
        }
    }

    /// With two-way switches, what matters is whether the lamps are on
    private func isOn(_ g: Int) -> Binding<Bool> {
        Binding(get: {
            if !info.partners.isEmpty, !blocked {
                let levels = model.levels
                return info.gangs[g].contains { (levels[$0] ?? 0) > 0 }
            }
            return model.isOn(info.id, g)
        }, set: { _ in model.flip(info.id, g) })
    }
}

private struct LampChips: View {
    let title: String
    let lamps: [UUID]
    @ObservedObject var model: LightingModel
    let onLamp: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline)
            if lamps.isEmpty {
                Text(tr("no lamps", "بدون لمبات")).font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(lamps, id: \.self) { id in chip(id) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chip(_ id: UUID) -> some View {
        if let item = model.design.item(id) {
            let lit = (model.levels[id] ?? 0) > 0
            let color = Color(uiColor: (DrawingColor(hex: item.lightSpec.swatch) ?? DrawingColor(1, 1, 1)).ui)
            Button { onLamp(id) } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.circuits.lamp(id)?.problem != nil ? "lightbulb.slash" : lit ? "lightbulb.fill" : "lightbulb")
                    Text(verbatim: item.code)
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(lit ? color.opacity(0.85) : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(lit ? Color.black : Color.secondary)
            }
            .buttonStyle(.borderless)
        }
    }
}

// MARK: - Picture

struct LightPicture: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct LightPictureView: View {
    let picture: LightPicture
    let name: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let image = Image(uiImage: picture.image)
        image.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle(Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Close", "إغلاق")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: image, preview: SharePreview(name, image: image))
                }
            }
    }
}
