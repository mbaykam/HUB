import SwiftUI
import UIKit
import HubNative

/// What a tile the assistant made shows. It picks one of a few shapes and
/// fills it in; the look is always the app's own.
struct HubCustomTile: View {
    let tile: HubHomeTiles.Tile
    var size = HubHomeTiles.Size.small

    static func tint(_ name: String) -> Color {
        switch name {
        case "warm": return HubTint.warm
        case "lilac": return HubTint.lilac
        case "teal": return HubTint.teal
        case "green": return HubTint.up
        case "red": return HubTint.down
        default: return HubTint.blue
        }
    }

    private static let icons = [
        "star": "star", "heart": "heart", "bell": "bell", "calendar": "calendar", "clock": "clock", "flag": "flag", "book": "book",
        "cart": "cart", "box": "shippingbox", "hammer": "hammer", "car": "car", "plane": "airplane", "house": "house", "person": "person",
        "money": "banknote", "chart": "chart.line.uptrend.xyaxis", "bolt": "bolt", "leaf": "leaf", "music": "music.note",
        "game": "gamecontroller", "link": "link", "app": "square.grid.2x2", "folder": "folder", "note": "note.text",
    ]

    static func height(_ kind: String, _ size: HubHomeTiles.Size) -> CGFloat {
        if size == .large { return kind == "chart" ? 280 : 200 }
        switch kind {
        case "countdown", "list", "chart": return 162
        default: return 104
        }
    }

    private var color: Color { Self.tint(tile.tint) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HubTileLabel(title: "\(tile.title)", icon: Self.icons[tile.icon] ?? "star")
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch tile.kind {
        case "countdown":
            Spacer(minLength: 0)
            countdown
            detail
        case "list":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array((tile.items ?? []).prefix(4).enumerated()), id: \.offset) { item in
                    Text(item.element).font(size == .large ? .title3 : size == .wide ? .body : .subheadline).lineLimit(size == .large ? 2 : 1)
                }
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
            detail
        case "progress":
            Spacer(minLength: 0)
            let progress = min(1, max(0, tile.progress ?? 0))
            Text(tile.value ?? progress.formatted(.percent.precision(.fractionLength(0))))
                .font(.title.weight(.semibold).monospacedDigit()).lineLimit(1)
            ProgressView(value: progress).tint(color).accessibilityHidden(true)
            detail
        case "chart":
            HubSparklineView(points: tile.points ?? [], tint: color).frame(maxHeight: .infinity).padding(.vertical, 6)
            value
            detail
        default:
            Spacer(minLength: 0)
            value
            detail
        }
    }

    @ViewBuilder private var value: some View {
        if let value = tile.value {
            Text(value).font(.title.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    @ViewBuilder private var detail: some View {
        if let detail = tile.detail {
            Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder private var countdown: some View {
        // Read again each minute, so the count is right after midnight.
        TimelineView(.everyMinute) { context in
            let days = tile.days(from: context.date) ?? 0
            if days > 1 {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(days, format: .number).font(.largeTitle.weight(.semibold))
                    Text("days").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                }
            } else {
                Text(days == 1 ? "Tomorrow" : days == 0 ? "Today" : days == -1 ? "Yesterday" : "\(-days) days ago")
                    .font(.title.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

extension HubHomeView {
    func customTile(_ tile: HubHomeTiles.Tile) -> some View {
        self.tile(tile.id, height: HubCustomTile.height(tile.kind, tileSize(tile.id)), action: { openTile(tile) }) {
            HubCustomTile(tile: tile, size: tileSize(tile.id))
        }
        .overlay { if openingTile == tile.id { ProgressView() } }
    }

    /// Where a tile leads; one that leads nowhere opens the assistant.
    func openTile(_ tile: HubHomeTiles.Tile) {
        switch tile.open?.type {
        case "calendar":
            if let days = tile.days() { agendaDate = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date() }
            planOpen = true
        case "notes": openNotes()
        case "link":
            if let link = tile.link { UIApplication.shared.open(link) }
        case "project":
            guard let project = channels.snapshot?.projects.first(where: { $0.id == tile.open?.id }) else {
                homeTiles.error = String(localized: "That project is not in your list any more.")
                return
            }
            openChannel(HubChannelRef(project))
        case "app": Task { await openTileApp(tile) }
        default: openAssistant()
        }
    }

    private func openTileApp(_ tile: HubHomeTiles.Tile) async {
        guard openingTile == nil, let api = chatAPI() else { return }
        openingTile = tile.id
        homeTiles.error = nil
        defer { openingTile = nil }
        do {
            guard let app = try await api.apps().apps.first(where: { $0.id == tile.open?.id }) else {
                homeTiles.error = String(localized: "That app was removed.")
                return
            }
            runningTileApp = HubAppRun(title: app.title, html: try await api.appHTML(app))
        } catch {
            homeTiles.error = String(localized: "Could not open that app. Check that HUB is online, then try again.")
        }
    }

    /// Hides or shows any tile, and brings back what was taken away.
    @ViewBuilder var tilesMenu: some View {
        let layout = homeTiles.value
        ForEach(layout.known, id: \.self) { id in
            Toggle(isOn: Binding(get: { !homeTiles.value.hidden.contains(id) }, set: { showTile(id, $0) })) { tileName(id) }
        }
        if !layout.removed.isEmpty {
            Menu("Bring back") {
                ForEach(layout.removed) { tile in
                    Button { homeTiles.restore(tile.id) } label: { Text(verbatim: tile.title) }
                }
            }
        }
        if layout.canUndo {
            Button { homeTiles.undo() } label: { Label("Undo last change", systemImage: "arrow.uturn.backward") }
        }
    }

    func tileName(_ id: String) -> Text {
        if let tile = HomeTile(rawValue: id) { return Text(verbatim: tile.name) }
        return Text(verbatim: homeTiles.value.tile(id)?.title ?? "")
    }

    func showTile(_ id: String, _ shown: Bool) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { homeTiles.show(id, shown) }
    }

    /// Opens a chat with the request started, to be finished in your words.
    func askToChange(_ id: String) {
        let name = HomeTile(rawValue: id)?.name ?? homeTiles.value.tile(id)?.title ?? ""
        newChat(draft: String(localized: "Change the “\(name)” tile on Home to "))
    }
}
