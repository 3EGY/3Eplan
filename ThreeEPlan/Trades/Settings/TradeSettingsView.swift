import SwiftUI

/// Default heights and placement rules, one tab per trade. Shared by all projects.
struct TradeSettingsView: View {
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Trade
    @State private var confirmReset = false
    @AppStorage(KeepAwake.key) private var keepAwake: KeepAwake = .camera
    @ObservedObject private var torch = TorchController.shared

    init(initialTrade: Trade = .electrical) {
        _tab = State(initialValue: initialTrade)
    }

    var body: some View {
        NavigationStack {
            Form {
                building
                screenAndCamera
                CoolScanSettingsSection()
                WidgetStatusSection()
                Section {
                    TradeBar(selection: $tab, compact: true)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }
                switch tab {
                case .electrical: electrical
                case .plumbing: plumbing
                case .finishes: finishes
                case .carpentry: carpentry
                case .furniture: furniture
                }
                if tab == .electrical || tab == .plumbing { WiringSettingsSection(trade: tab) }
                if tab.placesItems { TradeLookSection(trade: tab) }
                Section {
                    Button(tr("Restore defaults", "استعادة القيم الافتراضية"), role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle(tr("Settings", "الإعدادات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { dismiss() }.fontWeight(.semibold) } }
            .confirmationDialog(tr("Restore all default heights and rules?", "استعادة كل الارتفاعات والقواعد الافتراضية؟"),
                                isPresented: $confirmReset, titleVisibility: .visible) {
                Button(tr("Restore", "استعادة"), role: .destructive) { store.reset() }
            }
        }
    }

    // MARK: - Screen and camera

    /// Whether the screen stays on, and the torch while scanning
    @ViewBuilder private var screenAndCamera: some View {
        Section {
            Picker(tr("Keep the screen on", "إبقاء الشاشة مضاءة"), selection: $keepAwake) {
                ForEach(KeepAwake.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .onChange(of: keepAwake) { _, _ in ScreenAwake.shared.apply() }
            Picker(tr("Torch while scanning", "الكشاف أثناء المسح"), selection: $torch.mode) {
                ForEach(TorchMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .disabled(!torch.available)
        } header: {
            Text(tr("Screen and camera", "الشاشة والكاميرا"))
        } footer: {
            Text(tr("The torch button on the scan and camera screens switches between off, on and automatic; automatic lights it in the dark.",
                    "زر الكشاف في شاشة المسح والكاميرا يبدّل بين إيقاف وتشغيل وتلقائي؛ التلقائي يشعله في الظلام."))
        }
    }

    // MARK: - Building

    /// Wall sizes that linked walls follow
    @ViewBuilder private var building: some View {
        Section {
            CentimeterStepper(title: tr("Wall thickness", "سُمك الحائط"), value: $store.settings.building.wallThickness,
                              range: 0.05...0.6, step: 0.01)
            CentimeterStepper(title: tr("Wall height", "ارتفاع الحائط"), value: $store.settings.building.wallHeight,
                              range: 2.0...8.0)
        } header: {
            Label(tr("Building", "المباني"), systemImage: "building.2")
        } footer: {
            Text(tr("Walls linked to these values change with them. In a wall's tools, untick the link to give that wall its own thickness or height. Scanned walls keep their measured height until you link them.",
                    "الحوائط المرتبطة بهذه القيم تتغير معها. من أدوات الحائط أزل علامة الارتباط ليأخذ الحائط سُمكه أو ارتفاعه الخاص. الحوائط الممسوحة تحتفظ بارتفاعها المقاس حتى تربطها."))
        }
    }

    // MARK: - Electrical

    @ViewBuilder private var electrical: some View {
        Section {
            CentimeterStepper(title: tr("Switches", "المفاتيح"), value: $store.settings.electrical.switchHeight, range: 0.3...2.0)
            CentimeterStepper(title: tr("Sockets", "البرايز"), value: $store.settings.electrical.socketHeight, range: 0.1...2.0)
            CentimeterStepper(title: tr("Wall lights", "إنارة الحائط (أبليك)"), value: $store.settings.electrical.wallLightHeight, range: 1.0...2.8)
            CentimeterStepper(title: tr("Low current (low)", "تيار خفيف (منخفض)"), value: $store.settings.electrical.lowCurrentLowHeight, range: 0.1...2.0)
            CentimeterStepper(title: tr("Low current (high, TV)", "تيار خفيف (مرتفع/تلفزيون)"), value: $store.settings.electrical.lowCurrentHighHeight, range: 0.5...2.8)
            CentimeterStepper(title: tr("Split AC below ceiling", "تكييف سبليت تحت السقف"), value: $store.settings.electrical.splitACBelowCeiling, range: 0.05...1.0)
            CentimeterStepper(title: tr("Window AC", "تكييف شباك"), value: $store.settings.electrical.windowACHeight, range: 0.5...2.5)
        } header: {
            Text(tr("Standard heights (centre from floor)", "الارتفاعات القياسية (من الأرض لمنتصف العنصر)"))
        } footer: {
            Text(tr("Proposed elements take these heights automatically. Existing elements keep their real height.",
                    "العناصر المقترحة تأخذ هذه الارتفاعات تلقائيًا، والعناصر القائمة تحتفظ بارتفاعها الحقيقي."))
        }
        Section {
            Picker(tr("When a switch is near a door", "عند وضع مفتاح قرب باب"), selection: $store.settings.electrical.doorRule) {
                ForEach(DoorRuleMode.allCases) { Text($0.title).tag($0) }
            }
            CentimeterStepper(title: tr("Distance from the door", "المسافة من الباب"), value: $store.settings.electrical.doorOffset, range: 0.05...0.6)
            CentimeterStepper(title: tr("Rule applies within", "تطبق القاعدة في حدود"), value: $store.settings.electrical.doorRuleRange, range: 0.1...2.0)
        } header: {
            Text(tr("Door rule", "قاعدة الباب"))
        } footer: {
            Text(tr("The switch goes on the handle side of the door when its hinge is known.",
                    "يوضع المفتاح في جهة مقبض الباب عندما تكون جهة المفصلات معروفة."))
        }
        Section {
            Picker(tr("Socket placed at a switch", "بريزة في مكان مفتاح"), selection: $store.settings.electrical.socketNearSwitch) {
                ForEach(SocketNearSwitchAction.allCases) { Text($0.title).tag($0) }
            }
            CentimeterStepper(title: tr("Counts as \"at the switch\" within", "تعتبر في مكان المفتاح في حدود"),
                              value: $store.settings.electrical.socketNearSwitchRange, range: 0.05...1.0)
            CentimeterStepper(title: tr("Shift left / right by", "الإزاحة يمين / يسار"), value: $store.settings.electrical.socketShift, range: 0.05...0.6)
            CentimeterStepper(title: tr("Height when below the switch", "الارتفاع عند وضعها أسفل المفتاح"),
                              value: $store.settings.electrical.socketBelowHeight, range: 0.1...1.2)
        } header: {
            Text(tr("Socket and switch", "البريزة والمفتاح"))
        }
        Section {
            Toggle(tr("Keep proposed elements out of doors and windows", "منع وضع العناصر المقترحة داخل الأبواب والشبابيك"),
                   isOn: $store.settings.electrical.avoidOpenings)
            CentimeterStepper(title: tr("Same plate when closer than", "نفس الوش إذا كانت المسافة أقل من"),
                              value: $store.settings.electrical.mergeDistance, range: 0.0...0.5)
        } header: {
            Text(tr("Checks", "التحقق"))
        }
        routes
    }

    private var routes: some View {
        Section {
            Stepper(value: $store.settings.maxRunMeters, in: 5...100, step: 5) {
                LabeledContent(tr("Longest run before review", "أقصى طول قبل المراجعة"), value: "\(Int(store.settings.maxRunMeters)) " + tr("m", "م"))
            }
            Stepper(value: $store.settings.maxBends, in: 0...10) {
                LabeledContent(tr("Bends before review", "عدد الانحناءات قبل المراجعة"), value: "\(store.settings.maxBends)")
            }
        } header: {
            Text(tr("Routes", "المسارات"))
        } footer: {
            Text(tr("Review preferences, not code requirements.", "تفضيلات للمراجعة وليست اشتراطات كود."))
        }
    }

    // MARK: - Other trades

    @ViewBuilder private var plumbing: some View {
        Section {
            CentimeterStepper(title: tr("Pipe level above floor", "منسوب المواسير فوق الأرض"), value: $store.settings.plumbing.pipeElevation, range: 0...3)
            Stepper(value: $store.settings.plumbing.defaultPipeDiameter, in: 10...160, step: 5) {
                LabeledContent(tr("Default pipe diameter", "قطر الماسورة الافتراضي"), value: "\(store.settings.plumbing.defaultPipeDiameter) " + tr("mm", "مم"))
            }
        } header: {
            Text(tr("Pipes", "المواسير"))
        }
        heightOverrides(for: .plumbing)
        routes
    }

    @ViewBuilder private var finishes: some View {
        Section {
            Stepper(value: $store.settings.finishes.coats, in: 1...5) {
                LabeledContent(tr("Paint coats", "عدد أوجه الدهان"), value: "\(store.settings.finishes.coats)")
            }
            Stepper(value: $store.settings.finishes.coverage, in: 4...20, step: 0.5) {
                LabeledContent(tr("Coverage per litre", "تغطية اللتر"), value: Units.meters(store.settings.finishes.coverage, digits: 1) + " " + tr("m²", "م²"))
            }
            Stepper(value: $store.settings.finishes.wastePercent, in: 0...30, step: 1) {
                LabeledContent(tr("Waste allowance", "نسبة الهالك"), value: "\(Int(store.settings.finishes.wastePercent))%")
            }
            Toggle(tr("Deduct doors and windows", "خصم الأبواب والشبابيك"), isOn: $store.settings.finishes.deductOpenings)
            Toggle(tr("Include ceilings in paint", "إضافة الأسقف للدهان"), isOn: $store.settings.finishes.includeCeilingInPaint)
        } header: {
            Text(tr("Quantities", "حساب الكميات"))
        }
    }

    @ViewBuilder private var carpentry: some View {
        Section {
            CentimeterStepper(title: tr("Skirting height", "ارتفاع الوزرة"), value: $store.settings.carpentry.skirtingHeight, range: 0.03...0.3)
            Toggle(tr("Deduct door widths from skirting", "خصم عرض الأبواب من الوزرة"), isOn: $store.settings.carpentry.deductDoorsFromSkirting)
        } header: {
            Text(tr("Skirting", "الوزرة"))
        }
        heightOverrides(for: .carpentry)
    }

    @ViewBuilder private var furniture: some View {
        Section {
            Text(tr("Furniture sizes come from the catalogue or the scan, and can be edited per element.",
                    "مقاسات الأثاث من الكتالوج أو من المسح، ويمكن تعديلها لكل عنصر."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        heightOverrides(for: .furniture)
    }

    /// Fixed-height wall elements of a trade, each with its own editable height.
    @ViewBuilder private func heightOverrides(for trade: Trade) -> some View {
        let items = Catalog.items(for: trade).filter { $0.mount == .wall && $0.rule == .fixed }
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    CentimeterStepper(title: item.title, value: Binding(
                        get: { store.settings.heightOverrides[item.id] ?? item.height },
                        set: { store.settings.heightOverrides[item.id] = abs($0 - item.height) < 0.001 ? nil : $0 }
                    ), range: 0.05...2.8)
                }
            } header: {
                Text(tr("Wall element heights", "ارتفاعات عناصر الحائط"))
            }
        }
    }
}

/// A height in metres edited in centimetres: −/+ by 5 cm, or type the value.
struct CentimeterStepper: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// What one press of − or + adds, in metres
    var step: Double = 0.05
    @State private var text = ""
    @FocusState private var focused: Bool

    init(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double = 0.05) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        HStack {
            Text(title).lineLimit(2)
            Spacer(minLength: 6)
            Button { set(value - step) } label: { Image(systemName: "minus") }.buttonStyle(.bordered).buttonBorderShape(.circle)
            TextField("0", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 52)
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, f in if !f { commit() } }
            Text(tr("cm", "سم")).font(.caption).foregroundStyle(.secondary)
            Button { set(value + step) } label: { Image(systemName: "plus") }.buttonStyle(.bordered).buttonBorderShape(.circle)
        }
        .onAppear { text = Units.cm(value) }
        .onChange(of: value) { _, v in if !focused { text = Units.cm(v) } }
    }

    private func set(_ v: Double) {
        value = min(max((v * 100).rounded() / 100, range.lowerBound), range.upperBound)
        text = Units.cm(value)
    }

    private func commit() {
        if let m = parseCentimeters(text) { set(m) } else { text = Units.cm(value) }
    }
}
