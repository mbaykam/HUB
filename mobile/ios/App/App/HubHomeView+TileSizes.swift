import SwiftUI
import HubNative

/// One line of a larger tile: what it is on the left, the rest on the right.
struct HubTileRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: title).font(.body).lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
        }
        .frame(minHeight: 32)
    }
}

// Tiles come in three sizes. Small is a glance, wide shows the next few
// things, large a whole list.
extension HubHomeView {
    func tileSize(_ tile: HomeTile) -> HubHomeTiles.Size { tileSize(tile.rawValue) }

    /// A small tile with nothing beside it has the whole row, so it shows what
    /// a wide one shows instead of an empty stretch.
    func shownSize(_ tile: HomeTile) -> HubHomeTiles.Size {
        let size = tileSize(tile)
        guard size == .small, !textSize.isAccessibilitySize else { return size }
        let alone = HubHomeTiles.rows(shownTiles, wide: isWide).contains { $0 == [tile.rawValue] }
        return alone ? .wide : .small
    }

    func tileSize(_ id: String) -> HubHomeTiles.Size {
        if let chosen = homeTiles.value.size(id) { return chosen }
        return HomeTile(rawValue: id)?.size ?? (homeTiles.value.tile(id)?.wide == true ? .wide : .small)
    }

    func sizeMenu(_ id: String) -> some View {
        Menu {
            Picker("Size", selection: Binding(get: { tileSize(id) }, set: { size in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { homeTiles.resize(id, size) }
            })) {
                ForEach(HomeTile(rawValue: id)?.sizes ?? HubHomeTiles.Size.allCases, id: \.self) { size in
                    Text(size == .small ? "Small" : size == .wide ? "Wide" : "Large").tag(size)
                }
            }
        } label: { Label("Size", systemImage: "arrow.up.left.and.arrow.down.right") }
    }

    func stocksRows(_ entries: [HubMarkets.Entry], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                HubTileLabel(title: "Stocks")
                Spacer(minLength: 8)
                if let total = markets.value?.totals?.first {
                    Text(HubMarkets.money(total.value, total.currency)).font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1)
                }
            }
            ForEach(entries.prefix(count)) { entry in
                HStack(spacing: 12) {
                    Text(entry.name).font(.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if let quote = entry.quote {
                        HubSparklineView(points: quote.points, tint: quote.tint).frame(width: 52, height: 20)
                        Text(quote.text(quote.price)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                        Text(quote.changeText() ?? "–").font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(quote.tint)
                            .lineLimit(1).frame(minWidth: 58, alignment: .trailing)
                    } else {
                        Text("No price right now").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 34)
            }
            more(entries.count - count)
        }
    }

    func comingRows(_ events: [(date: Date, title: String, symbol: String)], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HubTileLabel(title: "Coming up")
            ForEach(Array(events.prefix(count).enumerated()), id: \.offset) { item in
                HubTileRow(title: item.element.title, value: HubSpecialDays.countdown(to: item.element.date))
            }
        }
    }

    /// What else runs or has just ended, for the large Work tile.
    func moreWork(than first: String?) -> [(id: String, title: String, detail: String)] {
        guard let work = model.work else { return [] }
        let others = work.shown.filter { $0.key != first && $0.value.origin != "subagent" }.sorted { a, b in
            a.value.running != b.value.running ? a.value.running : a.value.updatedAt > b.value.updatedAt
        }
        var rows: [(id: String, title: String, detail: String)] = []
        for (id, item) in others.prefix(5) {
            let title = item.title ?? ""
            let state = item.running ? String(localized: "Working") : item.failed ? String(localized: "Did not finish") : Self.ago(item.updatedAt)
            rows.append((id: id, title: title.isEmpty ? String(localized: "Conversation") : title, detail: state))
        }
        return rows
    }

    @ViewBuilder private func more(_ count: Int) -> some View {
        if count > 0 { Text("\(count) more").font(.footnote).foregroundStyle(.secondary) }
    }
}
