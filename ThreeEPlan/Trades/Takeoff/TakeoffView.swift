import SwiftUI

/// Quantities of every trade, for the whole home or one room, with Excel export.
struct TakeoffView: View {
    let plan: FloorPlanData
    let design: TradeDesign

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var trade: Trade
    @State private var roomId: String?
    @State private var shareFile: SharedFile?
    @State private var errorText: String?

    init(plan: FloorPlanData, design: TradeDesign, initialTrade: Trade = .electrical) {
        self.plan = plan
        self.design = design
        _trade = State(initialValue: initialTrade)
    }

    private var sections: [QuantitySection] {
        Takeoff.sections(for: trade, plan: plan, design: design, settings: settingsStore.settings, roomId: roomId)
            .filter { !$0.rows.isEmpty }
    }

    private var counts: [Trade: Int] {
        Dictionary(uniqueKeysWithValues: Trade.allCases.map { t in
            (t, Takeoff.sections(for: t, plan: plan, design: design, settings: settingsStore.settings).reduce(0) { $0 + $1.rows.count })
        })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TradeBar(selection: $trade, counts: counts, compact: true)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    Picker(tr("Room", "الغرفة"), selection: $roomId) {
                        Text(tr("Whole home", "كل الشقة")).tag(String?.none)
                        ForEach(plan.rooms) { r in Text(r.name).tag(Optional(r.id)) }
                    }
                }
                if sections.isEmpty {
                    Section {
                        ContentUnavailableView(tr("Nothing to count yet", "لا توجد كميات بعد"), systemImage: trade.icon,
                                               description: Text(emptyHint))
                    }
                }
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in QuantityRowView(row: row, color: trade.color) }
                    }
                }
                if !sections.isEmpty {
                    Section {
                        Text(tr("Quantities are calculated from the scan; check critical dimensions on site.",
                                "الكميات محسوبة من المسح؛ راجع المقاسات المهمة في الموقع."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(tr("Quantities", "الحصر"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Close", "إغلاق")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { exportExcel() } label: { Label(tr("Excel", "Excel"), systemImage: "tablecells") }
                }
            }
            .sheet(item: $shareFile) { file in ShareSheet(items: [file.url]) }
            .alert(tr("Export failed", "تعذّر التصدير"), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button(tr("OK", "حسنًا")) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private var emptyHint: String {
        switch trade {
        case .finishes: return tr("Choose finishes for the rooms in the trades editor.", "اختر تشطيبات الغرف من شاشة التخصصات.")
        default: return tr("Add elements on the plan, on a wall or with the camera.", "أضف عناصر على المخطط أو على الحائط أو بالكاميرا.")
        }
    }

    private func exportExcel() {
        do {
            shareFile = SharedFile(url: try TradeExport.workbook(plan: plan, design: design, settings: settingsStore.settings, stamp: ExportStamp(plan: plan)))
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// A file to share, presented with `.sheet(item:)`.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct QuantityRowView: View {
    let row: QuantityRow
    var color: Color = .accentColor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.subheadline)
                if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                if row.existing != nil || row.proposed != nil {
                    HStack(spacing: 8) {
                        if let e = row.existing, e > 0 { TradeBadge(text: tr("existing", "قائم") + " " + Self.format(e, row.unit), color: .green) }
                        if let p = row.proposed, p > 0 { TradeBadge(text: tr("proposed", "مقترح") + " " + Self.format(p, row.unit), color: color) }
                    }
                }
            }
            Spacer(minLength: 6)
            Text(Self.format(row.quantity, row.unit)).font(.headline.monospacedDigit())
            Text(row.unit).font(.caption).foregroundStyle(.secondary)
        }
    }

    static func format(_ value: Double, _ unit: String) -> String {
        unit == QuantityUnit.each ? String(Int(value.rounded())) : Units.meters(value)
    }
}
