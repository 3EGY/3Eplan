import SwiftUI

/// Compact palette: the groups of a trade as tabs and their items as tiles. Used above the wall elevation.
struct ItemPalette: View {
    let trade: Trade
    @Binding var selection: String
    /// Only show items with these mounts (nil = all)
    var mounts: Set<MountKind>? = nil

    @State private var group: String = ""

    private var groups: [CatalogGroup] {
        Catalog.groups(for: trade).filter { !items(in: $0.id).isEmpty }
    }

    private func items(in group: String) -> [CatalogItem] {
        Catalog.items(in: group).filter { mounts == nil || mounts!.contains($0.mount) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(groups) { g in
                        Button { group = g.id } label: {
                            Text(g.title).font(.subheadline.weight(group == g.id ? .semibold : .regular))
                                .foregroundStyle(group == g.id ? Color.primary : Color.secondary)
                                .padding(.bottom, 4)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(group == g.id ? trade.color : .clear).frame(height: 2)
                                }
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items(in: group)) { item in
                        Button { selection = item.id } label: {
                            VStack(spacing: 2) {
                                // The CAD symbol it will have on the plan
                                SymbolThumbnail(typeId: item.id, color: selection == item.id ? trade.color : Color.primary)
                                    .frame(width: 30, height: 30)
                                Text(item.title).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 78, height: 62)
                            .foregroundStyle(selection == item.id ? trade.color : Color.primary)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selection == item.id ? trade.color : .clear, lineWidth: 2))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
        .onAppear { syncGroup() }
        .onChange(of: trade) { _, _ in syncGroup(force: true) }
        .onChange(of: selection) { _, _ in syncGroup() }
    }

    private func syncGroup(force: Bool = false) {
        let current = Catalog.item(selection)
        if current.trade == trade, groups.contains(where: { $0.id == current.group }) {
            group = current.group
        } else if force || !groups.contains(where: { $0.id == group }) {
            group = groups.first?.id ?? ""
            if let first = items(in: group).first, Catalog.item(selection).trade != trade || force { selection = first.id }
        }
    }
}

/// Full picker in a sheet: trade, status and every group with its items.
struct ItemPickerSheet: View {
    @Binding var trade: Trade
    @Binding var status: ItemStatus
    var mounts: Set<MountKind>? = nil
    var title: String = tr("Choose an element", "اختر العنصر")
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trades: [Trade] {
        Trade.allCases.filter { t in t.placesItems && Catalog.items(for: t).contains { mounts == nil || mounts!.contains($0.mount) } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TradeBarFiltered(selection: $trade, trades: trades)
                    StatusPicker(status: $status).padding(.horizontal)
                    ForEach(Catalog.groups(for: trade)) { group in
                        let items = Catalog.items(in: group.id).filter { mounts == nil || mounts!.contains($0.mount) }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(group.title, systemImage: group.icon).font(.headline).foregroundStyle(trade.color)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                                    ForEach(items) { item in
                                        Button { onPick(item.id) } label: {
                                            VStack(spacing: 6) {
                                                Image(systemName: item.icon).font(.title2)
                                                Text(item.title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            .frame(maxWidth: .infinity, minHeight: 78)
                                            .padding(6)
                                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }.padding(.horizontal)
                        }
                    }
                }.padding(.vertical)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel", "إلغاء")) { dismiss() } } }
            .onAppear { if !trades.contains(trade), let first = trades.first { trade = first } }
        }
    }
}

/// Trade bar limited to some trades.
struct TradeBarFiltered: View {
    @Binding var selection: Trade
    let trades: [Trade]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(trades) { t in
                    Button { selection = t } label: {
                        Label(t.title, systemImage: t.icon).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .foregroundStyle(selection == t ? Color.white : t.color)
                            .background(selection == t ? t.color : t.color.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal)
        }
    }
}
