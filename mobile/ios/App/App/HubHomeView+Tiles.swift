import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// Home's tiles. Drag to arrange them; hide one from its long-press menu.
enum HomeTile: String, CaseIterable, Hashable {
    case stocks, news, work, coming, todo, pc, steps, notes

    var wide: Bool { self == .work || self == .notes }

    var title: LocalizedStringKey {
        switch self {
        case .stocks: return "Stocks"
        case .news: return "News"
        case .work: return "Work"
        case .coming: return "Coming up"
        case .todo: return "To do"
        case .pc: return "Mini PC"
        case .steps: return "Steps"
        case .notes: return "Notes"
        }
    }

    static func list(_ saved: String) -> [HomeTile] { saved.split(separator: ",").compactMap { HomeTile(rawValue: String($0)) } }
    static func text(_ tiles: [HomeTile]) -> String { tiles.map(\.rawValue).joined(separator: ",") }

    /// The saved order, with tiles it does not know yet at the end.
    static func ordered(_ saved: String) -> [HomeTile] {
        var seen = Set<HomeTile>()
        return (list(saved) + allCases).filter { seen.insert($0).inserted }
    }

    /// Two to a row; a wide tile, or one left alone, takes the whole row.
    static func rows(_ tiles: [HomeTile]) -> [[HomeTile]] {
        var rows: [[HomeTile]] = [], waiting: HomeTile?
        for tile in tiles {
            if tile.wide {
                if let first = waiting { rows.append([first]); waiting = nil }
                rows.append([tile])
            } else if let first = waiting {
                rows.append([first, tile])
                waiting = nil
            } else {
                waiting = tile
            }
        }
        if let waiting { rows.append([waiting]) }
        return rows
    }
}

struct HomeTileDrop: DropDelegate {
    let target: HomeTile
    @Binding var dragging: HomeTile?
    let move: (HomeTile, HomeTile) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }
    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging, target)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

extension HubHomeView {
    var homeTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                homeTitle
                connectionRow
                homeNotice
                if let plan = model.knowledge?.library?.plan { libraryPlanCard(plan) }
                tileGrid
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .erased()
        }
        .refreshable {
            connect()
            await markets.load()
        }
        .accessibilityIdentifier("hub.home")
    }

    var homeTitle: some View {
        TimelineView(.everyMinute) { context in
            HubTabTitle(title: Text(context.date.formatted(.dateTime.weekday(.wide))),
                        subtitle: Text(context.date.formatted(.dateTime.day().month(.wide)))) {
                Menu {
                    Button { planOpen = true } label: { Label("Calendar and to-dos", systemImage: "calendar") }
                    Button { notesOpen = HubNotesRequest() } label: { Label("Notes", systemImage: "note.text") }
                    Button { tasksOpen = true } label: { Label("Schedule", systemImage: "calendar.badge.clock") }
                    Button { knowledgeActivityOpen = true } label: { Label("Activity", systemImage: "clock.arrow.circlepath") }
                    Button { usageOpen = true } label: { Label("Usage", systemImage: "chart.bar.xaxis") }
                    Menu {
                        ForEach(HomeTile.allCases, id: \.self) { tile in
                            Toggle(isOn: Binding(get: { !hiddenTiles.contains(tile) }, set: { showTile(tile, $0) })) { Text(tile.title) }
                        }
                    } label: { Label("Tiles on Home", systemImage: "rectangle.grid.2x2") }
                    Divider()
                    Button { settingsOpen = true } label: { Label("Settings", systemImage: "gearshape") }
                } label: { HubRoundIcon(systemName: "ellipsis") }
                    .accessibilityLabel("Workspace tools")
            }
        }
    }

    /// A message to the assistant that did not go through (from Siri or a chat
    /// that would not open).
    @ViewBuilder var homeNotice: some View {
        if let error = model.sendError {
            VStack(alignment: .leading, spacing: 6) {
                Text(error).font(.subheadline)
                HStack(spacing: 16) {
                    if let id = model.uncertainChat {
                        Button("Open conversation") { openChat(id) }
                    } else if !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Send again", action: send).disabled(model.sending || model.connection != .connected)
                    }
                    if model.uncertainChat == nil { Button("Dismiss") { model.sendError = nil }.foregroundStyle(.secondary) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubTile(HubTint.down)
        }
    }

    // MARK: - The grid

    var hiddenTiles: Set<HomeTile> { Set(HomeTile.list(tilesHidden)) }

    var shownTiles: [HomeTile] {
        let hidden = hiddenTiles
        return HomeTile.ordered(tileOrder).filter { !hidden.contains($0) && ($0 != .steps || steps.state != .unavailable) }
    }

    func showTile(_ tile: HomeTile, _ shown: Bool) {
        var hidden = hiddenTiles
        if shown { hidden.remove(tile) } else { hidden.insert(tile) }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tilesHidden = HomeTile.text(HomeTile.allCases.filter(hidden.contains)) }
    }

    func moveTile(_ tile: HomeTile, to target: HomeTile) {
        var list = HomeTile.ordered(tileOrder)
        guard let from = list.firstIndex(of: tile), let to = list.firstIndex(of: target), from != to else { return }
        list.remove(at: from)
        list.insert(tile, at: to)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { tileOrder = HomeTile.text(list) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    var tileGrid: some View {
        VStack(spacing: 10) {
            ForEach(HomeTile.rows(shownTiles), id: \.self) { row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(row, id: \.self) { tile in
                        homeTile(tile)
                            .contextMenu { tileMenu(tile) }
                            .onDrag {
                                draggingTile = tile
                                return NSItemProvider(object: tile.rawValue as NSString)
                            }
                            .onDrop(of: [UTType.plainText], delegate: HomeTileDrop(target: tile, dragging: $draggingTile, move: moveTile))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder func tileMenu(_ tile: HomeTile) -> some View {
        switch tile {
        case .stocks:
            Button { homePanel = .stocks } label: { Label("Add or remove prices", systemImage: "plus") }
        case .news:
            Button { briefingTopicsOpen = true } label: { Label("Choose topics", systemImage: "slider.horizontal.3") }
            Button { Task { await briefing.write() } } label: { Label("Write a new briefing", systemImage: "arrow.clockwise") }
        case .work:
            Button { tasksOpen = true } label: { Label("Schedule", systemImage: "calendar.badge.clock") }
        case .coming:
            Button { plannerEditor = PlannerEdit(item: nil, kind: .event) } label: { Label("Add an event", systemImage: "plus") }
        case .todo:
            Button { plannerEditor = PlannerEdit(item: nil, kind: .todo) } label: { Label("Add a to-do", systemImage: "plus") }
        case .pc:
            Button { homePanel = .pc } label: { Label("Watch the screen", systemImage: "display") }
            Button { usageOpen = true } label: { Label("Usage", systemImage: "chart.bar.xaxis") }
        case .steps:
            Button { steps.load() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        case .notes:
            Button { notesOpen = HubNotesRequest(startNew: true) } label: { Label("New note", systemImage: "square.and.pencil") }
        }
        Divider()
        Button { showTile(tile, false) } label: { Label("Hide from Home", systemImage: "eye.slash") }
    }

    func homeTile(_ tile: HomeTile) -> AnyView {
        switch tile {
        case .stocks: return AnyView(stocksTile)
        case .news: return AnyView(newsTile)
        case .work: return AnyView(workTile)
        case .coming: return AnyView(comingTile)
        case .todo: return AnyView(todoTile)
        case .pc: return AnyView(pcTile)
        case .steps: return AnyView(stepsTile)
        case .notes: return AnyView(notesTile)
        }
    }

    /// A tile that opens something when tapped.
    func tile<Content: View>(_ tile: HomeTile, height: CGFloat, tint: Color, action: @escaping () -> Void,
                             @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, minHeight: height - 32, maxHeight: .infinity, alignment: .topLeading)
                .hubTile(tint)
        }
        .buttonStyle(HubTilePress())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.tile.\(tile.rawValue)")
    }

    // MARK: - Tiles

    var stocksTile: some View {
        tile(.stocks, height: 162, tint: HubTint.teal, action: { homePanel = .stocks }) {
            if let entry = markets.value?.entries.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                    if let quote = entry.quote {
                        HubSparklineView(points: quote.points, tint: quote.tint).frame(maxHeight: .infinity).padding(.vertical, 6)
                        Text(quote.changeText() ?? quote.text(quote.price))
                            .font(.title.weight(.semibold).monospacedDigit()).foregroundStyle(quote.tint).lineLimit(1).minimumScaleFactor(0.7)
                    } else {
                        Spacer(minLength: 0)
                        Text("No price right now").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } else {
                emptyTile("Stocks", icon: "chart.line.uptrend.xyaxis", tint: HubTint.teal,
                          text: markets.value != nil ? "Follow a share, a currency or a coin"
                              : markets.failed ? "Could not load prices" : nil)
            }
        }
    }

    /// Headlines for the News tile: the written briefing's stories, or else the
    /// top headline of each topic.
    var newsLines: [(title: String, source: String)] {
        if let written = briefing.value?.written {
            return written.sections.flatMap(\.stories).prefix(8).map { ($0.title, $0.source) }
        }
        let sections = briefing.value?.briefing?.sections ?? []
        return sections.compactMap(\.items.first).prefix(8).map { ($0.title, $0.source) }
    }

    var newsTile: some View {
        tile(.news, height: 162, tint: HubTint.lilac, action: { homePanel = .news }) {
            let lines = newsLines
            if lines.isEmpty {
                emptyTile("News", icon: "newspaper", tint: HubTint.lilac,
                          text: briefing.value?.topics.isEmpty == true ? "Pick what you want to hear about"
                              : briefing.failed ? "Could not load the news" : briefing.value == nil ? nil : "Gathering today's news")
            } else {
                // One headline at a time, changing every few seconds.
                TimelineView(.periodic(from: Self.newsStart, by: 8)) { context in
                    let line = lines[max(0, Int(context.date.timeIntervalSince(Self.newsStart) / 8)) % lines.count]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.title).font(.headline).lineLimit(5).minimumScaleFactor(0.9).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(line.source).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(line.title)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.4), value: line.title)
                }
            }
        }
    }

    static let newsStart = Date()

    /// Something running first, then something that failed, then the last thing finished.
    var workLine: (id: String?, title: String, detail: String, state: HubHomeWork.Helper.State?) {
        guard let work = model.work else {
            return (nil, String(localized: "Work"), model.workUnavailable ? String(localized: "Could not load it") : String(localized: "Loading"), nil)
        }
        let now = Date().timeIntervalSince1970 * 1_000
        let items = work.byId.filter { $0.value.origin != "subagent" }.sorted { $0.value.updatedAt > $1.value.updatedAt }
        func name(_ item: HubHomeWork.Item) -> String { item.title?.isEmpty == false ? item.title! : String(localized: "Conversation") }
        let running = items.filter { $0.value.running }
        if let first = running.first {
            let more = running.count > 1 ? String(localized: " · \(running.count - 1) more") : ""
            return (first.key, name(first.value), Self.doing(first.value) + more, .running)
        }
        let recent = items.filter { now - $0.value.updatedAt < 12 * 3_600_000 }
        if let first = recent.first(where: { $0.value.failed }), now - first.value.updatedAt < 2 * 3_600_000 {
            return (first.key, name(first.value), String(localized: "Did not finish"), .failed)
        }
        if let first = recent.first(where: { $0.value.completed }) {
            return (first.key, name(first.value), String(localized: "Done \(Self.ago(first.value.updatedAt))"), .done)
        }
        return (nil, String(localized: "Nothing running"), String(localized: "Work you hand over shows up here"), nil)
    }

    var workTile: some View {
        let line = workLine
        let tint = line.state == .failed ? HubTint.down : HubTint.warm
        return tile(.work, height: 88, tint: tint, action: { homePanel = .work }) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(tint.opacity(0.14))
                    if line.state == .running { ProgressView().tint(tint) }
                    else {
                        Image(systemName: line.state == .failed ? "exclamationmark" : line.state == .done ? "checkmark" : "bolt")
                            .font(.body.weight(.semibold)).foregroundStyle(tint)
                    }
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).font(.headline).lineLimit(1)
                    Text(line.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
    }

    var comingTile: some View {
        let events = model.planner?.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" } ?? []
        let next = HubSpecialDays.upcoming(events, within: 90).first
        return tile(.coming, height: 162, tint: HubTint.warm, action: {
            if let next { agendaDate = next.date }
            planOpen = true
        }) {
            if let next {
                let calendar = Calendar.current
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: next.date)).day ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    HubTileLabel(title: "Coming up", icon: next.symbol, tint: HubTint.warm)
                    Spacer(minLength: 0)
                    if days > 1 {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(days, format: .number).font(.system(size: 40, weight: .semibold))
                            Text("days").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(HubSpecialDays.countdown(to: next.date)).font(.title.weight(.semibold)).minimumScaleFactor(0.7)
                    }
                    Text(next.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                }
            } else {
                emptyTile("Coming up", icon: "calendar", tint: HubTint.warm, text: model.planner == nil ? nil : "Nothing in the next months")
            }
        }
    }

    /// The nearest to-dos, ticked off right here. Not one big button: each
    /// circle is its own.
    var todoTile: some View {
        let todos = (model.planner?.items ?? []).filter {
            !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near"
        }.sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button { planOpen = true } label: { HubTileLabel(title: "To do", icon: "checklist", tint: HubTint.blue).frame(minHeight: 36) }
                    .accessibilityIdentifier("hub.tile.todo")
                Spacer(minLength: 0)
                Button { plannerEditor = PlannerEdit(item: nil, kind: .todo) } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .padding(.trailing, -12)
                .disabled(!canEditPlanner)
                .accessibilityLabel("Add a to-do")
            }
            if todos.isEmpty {
                Spacer(minLength: 0)
                Text(model.planner == nil ? "Loading" : "All clear").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            ForEach(todos.prefix(2)) { compactTodo($0) }
            if todos.count > 2 {
                Button { planOpen = true } label: {
                    Text("\(todos.count - 2) more").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 24)
                }
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, minHeight: 142, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
        .hubTile(HubTint.blue, padding: 0)
    }

    func compactTodo(_ item: HubHomePlanner.Item) -> some View {
        let done = completingTodos.contains(item.id)
        return HStack(spacing: 8) {
            Button { finishTodo(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(done ? HubTint.up : Color.secondary)
                    .frame(width: 26, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Complete \(item.title)")
            Button { plannerEditor = PlannerEdit(item: item, kind: .todo) } label: {
                Text(item.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                    .hubStrikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.home.todo.\(item.id)")
        }
        .disabled(!canEditPlanner || item.version == nil)
    }

    var pcTile: some View {
        let connected = model.connection == .connected
        return tile(.pc, height: 104, tint: HubTint.teal, action: { if connected { homePanel = .pc } else { connect() } }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: "Mini PC", icon: "display", tint: HubTint.teal)
                Spacer(minLength: 0)
                Text(connected ? "Connected" : model.connection == .connecting ? "Connecting" : "Not connected").font(.title3.weight(.semibold)).lineLimit(1)
            }
        }
    }

    var stepsTile: some View {
        tile(.steps, height: 104, tint: HubTint.up, action: {
            switch steps.state {
            case .ask: steps.load(asking: true)
            case .denied: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            case .ready, .unavailable: steps.load()
            }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: "Steps", icon: "figure.walk", tint: HubTint.up)
                Spacer(minLength: 0)
                switch steps.state {
                case .ready(let count): Text(count, format: .number).font(.title3.weight(.semibold).monospacedDigit())
                case .denied: Text("Off in iPhone Settings").font(.subheadline).foregroundStyle(.secondary)
                case .ask, .unavailable: Text("Show today's steps").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    var notesTile: some View {
        let note = notesModel.index.notes.first
        return tile(.notes, height: 88, tint: HubTint.lilac, action: { notesOpen = note.map { HubNotesRequest(noteID: $0.id) } ?? HubNotesRequest(startNew: true) }) {
            HStack(spacing: 14) {
                Image(systemName: note?.pinned == true ? "pin" : "note.text").font(.body.weight(.semibold)).foregroundStyle(HubTint.lilac)
                    .frame(width: 48, height: 48).background(Circle().fill(HubTint.lilac.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(note?.title ?? String(localized: "Write a note")).font(.headline).lineLimit(1)
                    Text(note.map { $0.snippet.isEmpty ? HubNotesView.when($0.updatedAt) : $0.snippet } ?? String(localized: "Your notes are kept here"))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// A tile with nothing in it yet: what it is for, or a spinner while it loads.
    func emptyTile(_ title: LocalizedStringKey, icon: String, tint: Color, text: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HubTileLabel(title: title, icon: icon, tint: tint)
            Spacer(minLength: 0)
            if let text { Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
            else if model.connection == .connected { ProgressView() }
        }
    }
}
