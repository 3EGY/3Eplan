import SwiftUI

/// The light of a lamp: watts, lumens, colour, how it spreads and the switch that works it
struct LampLightForm: View {
    let item: PlanItem
    let plan: FloorPlanData
    let design: TradeDesign
    @Binding var spec: LightSpec
    /// Gives this light to the other lamps of the type: in the room (true) or in the whole project
    var onShare: ((Bool) -> Void)?
    var onReset: (() -> Void)?

    @ObservedObject var library = IESLibrary.shared
    @State private var choosing = false

    var body: some View {
        Form {
            powerSection
            colorSection
            spreadSection
            pictureSection
            directionSection
            switchSection
            moreSection
        }
        .navigationTitle(tr("Light settings", "إعدادات الإضاءة"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosing) { fileSheet }
    }

    // MARK: - Power

    private var powerSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: item.catalog.icon).font(.title2).foregroundStyle(item.color)
                    .frame(width: 44, height: 44)
                    .background(RadialGradient(colors: [swatch.opacity(0.7), swatch.opacity(0.05)], center: .center, startRadius: 2, endRadius: 26),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading) {
                    Text(item.catalog.title).font(.headline)
                    Text(verbatim: place).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(tr("Ready-made lamp", "لمبة جاهزة"), selection: bulb) {
                Text(tr("Custom", "مخصّص")).tag("")
                ForEach(LightPreset.bulbs) { Text($0.title).tag($0.id) }
            }
            LightNumberField(title: tr("Power", "القدرة"), unit: tr("W", "واط"), value: $spec.watts, digits: 1, most: 2000)
            LightNumberField(title: tr("Light", "شدة الإضاءة"), unit: tr("lm", "لومن"), value: $spec.lumens)
            LabeledContent(tr("Efficacy", "الكفاءة"), value: "\(Int(spec.efficacy.rounded())) " + tr("lm/W", "لومن/واط"))
            LightSliderRow(title: tr("Dimming", "خفض الإضاءة"), text: LightText.share(spec.level), value: $spec.level, range: 0...1, step: 0.05)
        } header: {
            Text(tr("Power and light", "القدرة وشدة الإضاءة"))
        }
    }

    private var place: String {
        let room = item.roomId.flatMap { plan.room($0)?.name } ?? ""
        return room.isEmpty ? item.code : item.code + " · " + room
    }

    private var swatch: Color { Color(uiColor: (DrawingColor(hex: spec.swatch) ?? DrawingColor(1, 1, 1)).ui) }

    private var bulb: Binding<String> {
        Binding(get: { LightPreset.bulbs.first { $0.value == spec.watts && $0.second == spec.lumens }?.id ?? "" }, set: { id in
            guard let b = LightPreset.bulbs.first(where: { $0.id == id }) else { return }
            spec.watts = b.value
            spec.lumens = b.second
        })
    }

    // MARK: - Colour

    private var colorSection: some View {
        Section(tr("Colour of light", "لون الضوء")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LightPreset.tones) { t in
                        LightChip(title: t.title, isOn: spec.color == nil && spec.kelvin == t.value, dot: tone(t.value)) {
                            spec.color = nil
                            spec.kelvin = t.value
                        }
                    }
                }
            }
            LightSliderRow(title: tr("Colour temperature", "حرارة اللون (كلفن)"), text: "\(Int(spec.kelvin)) K", value: kelvin, range: 1800...8000, step: 100)
                .disabled(spec.color != nil)
            Toggle(tr("Coloured light (RGB)", "ضوء ملوّن (RGB)"), isOn: Binding(get: { spec.color != nil }, set: { spec.color = $0 ? "#4D7DFF" : nil }))
            if spec.color != nil {
                ColorPicker(tr("Colour", "اللون"), selection: color, supportsOpacity: false)
            }
            LightSliderRow(title: tr("True colours (CRI)", "أمانة الألوان (CRI)"), text: String(spec.cri), value: cri, range: 60...100)
        }
    }

    private func tone(_ k: Double) -> Color {
        var s = LightSpec()
        s.kelvin = k
        return Color(uiColor: (DrawingColor(hex: s.swatch) ?? DrawingColor(1, 1, 1)).ui)
    }

    private var kelvin: Binding<Double> {
        Binding(get: { min(max(spec.kelvin, 1800), 8000) }, set: { spec.kelvin = $0 })
    }

    private var cri: Binding<Double> {
        Binding(get: { min(max(Double(spec.cri), 60), 100) }, set: { spec.cri = Int($0.rounded()) })
    }

    private var color: Binding<Color> {
        Binding(get: { swatch }, set: { new in
            var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
            UIColor(new).getRed(&r, green: &g, blue: &b, alpha: &a)
            spec.color = DrawingColor(Double(r), Double(g), Double(b)).hex
        })
    }

    // MARK: - Spread

    private var spreadSection: some View {
        Section {
            Picker(tr("Source", "المصدر"), selection: source) {
                Text(tr("By angles", "بالزوايا")).tag(false)
                Text(tr("From a file (IES)", "من ملف IES")).tag(true)
            }
            .pickerStyle(.segmented)
            if let id = spec.ies {
                Button { choosing = true } label: {
                    LabeledContent(library.file(id)?.title ?? id) { Text(tr("Change the file", "تغيير الملف")) }
                }
                if library.file(id) == nil {
                    Label(tr("This file is not in the library; the angles of the lamp are used instead.", "هذا الملف غير موجود في المكتبة؛ تُستخدم زوايا اللمبة بدلًا منه."),
                          systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            } else {
                angles
            }
        } header: {
            Text(tr("How the light spreads", "توزيع الضوء"))
        }
    }

    @ViewBuilder
    private var angles: some View {
        Picker(tr("Shape", "الشكل"), selection: shape) {
            ForEach(LightShape.allCases) { Text($0.title).tag($0) }
        }
        if spec.shape != .round {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LightPreset.beams) { b in
                        LightChip(title: b.title, isOn: spec.beam == b.value && spec.field == b.second) {
                            spec.beam = b.value
                            spec.field = b.second
                        }
                    }
                }
            }
            LightSliderRow(title: tr("Beam angle", "زاوية الضوء"), text: "\(Int(spec.beam.rounded()))°", value: beam, range: 5...160)
            LightSliderRow(title: tr("Spread (edge softness)", "انتشار الضوء (نعومة الحواف)"), text: "\(Int(spec.field.rounded()))°", value: field, range: 6...175)
        }
    }

    private var source: Binding<Bool> {
        Binding(get: { spec.ies != nil }, set: { wantsFile in
            if wantsFile { choosing = true } else { spec.ies = nil }
        })
    }

    private var shape: Binding<LightShape> {
        Binding(get: { spec.shape }, set: { new in
            spec.shape = new
            if new == .round {
                spec.beam = 360
                spec.field = 360
            } else if spec.beam > 170 {
                spec.beam = 90
                spec.field = 135
            }
        })
    }

    private var beam: Binding<Double> {
        Binding(get: { min(max(spec.beam, 5), 160) }, set: { new in
            let ratio = spec.field / max(spec.beam, 1)
            spec.beam = new
            spec.field = min(175, max(new * 1.05, new * ratio)).rounded()
        })
    }

    private var field: Binding<Double> {
        Binding(get: { min(max(spec.field, 6), 175) }, set: { spec.field = max($0, (spec.beam * 1.05).rounded()) })
    }

    private var fileSheet: some View {
        NavigationStack {
            IESLibraryList(chosen: spec.ies, pick: { file in
                spec.follow(file.photometry, file: file.id)
                choosing = false
            })
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { choosing = false } } }
        }
    }

    // MARK: - What it gives

    private var pictureSection: some View {
        let p = LightBaker.photometry(spec, library.photometry)
        let scale = spec.lumens * spec.maintenance / max(p.lumens, 1e-9)
        let ahead = p.mean(gamma: 0) * scale
        let angle = p.beam
        return Section {
            HStack(spacing: 16) {
                LightCurveView(curve: p.curve, color: spec.color == nil ? .orange : swatch).frame(width: 130, height: 130)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    GridRow {
                        Text(tr("Distance", "المسافة"))
                        Text(tr("Lux", "لوكس"))
                        Text(tr("Circle", "القطر"))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach([1.0, 1.5, 2.0, 2.5, 3.0], id: \.self) { h in
                        GridRow {
                            Text(verbatim: LightText.number(h, 1) + " " + tr("m", "م"))
                            Text(verbatim: String(Int((ahead / (h * h)).rounded())))
                            Text(verbatim: circle(angle, h))
                        }
                        .font(.footnote.monospacedDigit())
                    }
                }
            }
        }
    }

    private func circle(_ angle: Double, _ h: Double) -> String {
        guard angle < 150 else { return "—" }
        let width = 2 * h * tan(angle / 2 * Double.pi / 180)
        return String(format: "%.2f ", width) + tr("m", "م")
    }

    // MARK: - Direction, switch and the rest

    private var directionSection: some View {
        Section(tr("Direction", "اتجاه الضوء")) {
            LightSliderRow(title: tr("Tilt", "الميل"), text: "\(Int(spec.tilt))°", value: $spec.tilt, range: 0...90, step: 5)
            LightSliderRow(title: tr("Turn", "الدوران"), text: "\(Int(spec.turn))°", value: $spec.turn, range: 0...355, step: 5)
                .disabled(spec.tilt == 0)
        }
    }

    private var switches: [PlanItem] { design.items.filter(\.isLightSwitch) }

    private var chosenSwitch: PlanItem? { spec.switchId.flatMap { id in switches.first { $0.id == id } } }

    private func name(_ s: PlanItem) -> String {
        let room = s.roomId.flatMap { plan.room($0)?.name } ?? s.catalog.title
        return s.code + " · " + room
    }

    private var switchSection: some View {
        Section {
            Picker(tr("Worked by", "تعمل من"), selection: switchId) {
                Text(tr("Automatic", "تلقائي")).tag(UUID?.none)
                ForEach(switches) { s in Text(verbatim: name(s)).tag(UUID?.some(s.id)) }
            }
            if let s = chosenSwitch, s.gangCount > 1 {
                Picker(tr("Button", "الزر"), selection: $spec.gang) {
                    Text(tr("Automatic", "تلقائي")).tag(Int?.none)
                    ForEach(0..<s.gangCount, id: \.self) { g in Text(tr("Button \(g + 1)", "الزر \(g + 1)")).tag(Int?.some(g)) }
                }
            }
        } header: {
            Text(tr("Switch", "المفتاح"))
        } footer: {
            Text(chosenSwitch == nil ? tr("Automatic: the switch its wires come from.", "تلقائي: المفتاح الذي يصل منه السلك.")
                                     : tr("Lay the runs again so that the wires follow.", "أعد مدّ الخطوط لتصل الأسلاك إلى المفتاح المختار."))
        }
    }

    private var switchId: Binding<UUID?> {
        Binding(get: { chosenSwitch?.id }, set: { id in
            spec.switchId = id
            spec.gang = nil
        })
    }

    private var moreSection: some View {
        Section(tr("More", "إعدادات أخرى")) {
            LightSliderRow(title: tr("Upkeep (dust and age)", "معامل الصيانة (الأتربة والعمر)"), text: LightText.share(spec.maintenance),
                           value: $spec.maintenance, range: 0.5...1, step: 0.05)
            if let onShare {
                let same = design.items.filter { $0.id != item.id && $0.typeId == item.typeId }
                let near = same.filter { $0.roomId == item.roomId }.count
                Button(tr("Apply to the same lamps in the room (\(near))", "تطبيق على نفس النوع في الغرفة (\(near))")) { onShare(true) }.disabled(near == 0)
                Button(tr("Apply to the same lamps in the project (\(same.count))", "تطبيق على نفس النوع في المشروع (\(same.count))")) { onShare(false) }.disabled(same.isEmpty)
            }
            if let onReset {
                Button(tr("Back to the usual settings", "الرجوع للإعدادات المعتادة")) { onReset() }.disabled(item.light == nil)
            }
        }
    }
}

// MARK: - Pieces

struct LightSliderRow: View {
    let title: String
    let text: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: text).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step).environment(\.layoutDirection, .leftToRight)
        }
    }
}

struct LightNumberField: View {
    let title: String
    let unit: String
    @Binding var value: Double
    var digits = 0
    var most = 100_000.0

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($focused).frame(maxWidth: 120)
                Text(unit)
            }
        }
        .onAppear { text = LightText.number(value, digits) }
        .onChange(of: value) { _, new in if !focused { text = LightText.number(new, digits) } }
        .onChange(of: focused) { _, now in if !now { text = LightText.number(value, digits) } }
        .onChange(of: text) { _, new in
            if focused, let v = Self.number(new) { value = min(max(v, 0), most) }
        }
    }

    /// Typed with Latin, Arabic-Indic or Persian digits
    static func number(_ text: String) -> Double? {
        var plain = ""
        for ch in text {
            if let d = ch.wholeNumberValue, (0...9).contains(d) {
                plain += String(d)
            } else if ch == "." || ch == "," || ch == "٫" {
                plain += "."
            }
        }
        return Double(plain)
    }
}

struct LightChip: View {
    let title: String
    let isOn: Bool
    var dot: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 11, height: 11).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5)) }
                Text(verbatim: title).font(.subheadline)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(isOn ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
            .foregroundStyle(isOn ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}
