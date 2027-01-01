import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// The tiles the app draws itself. Their order, and tiles the assistant made,
/// come from `HubHomeTilesModel`.
enum HomeTile: String, CaseIterable, Hashable {
    case stocks, coming, todo, schedule, usage, work, pc, steps, notes

    /// Until another size is chosen.
    var size: HubHomeTiles.Size { self == .todo || self == .schedule || self == .usage || self == .work || self == .notes ? .wide : .small }
    /// The sizes that show something different.
    var sizes: [HubHomeTiles.Size] {
        switch self {
        case .work: return [.wide, .large]
        case .pc, .steps: return [.small, .wide]
        default: return HubHomeTiles.Size.allCases
        }
    }

    var name: String {
        switch self {
        case .stocks: return String(localized: "Stocks")
        case .usage: return String(localized: "Usage")
        case .work: return String(localized: "Work")
        case .coming: return String(localized: "Coming up")
        case .todo: return String(localized: "To do")
        case .schedule: return String(localized: "Schedule")
        case .pc: return String(localized: "Mini PC")
        case .steps: return String(localized: "Steps")
        case .notes: return String(localized: "Notes")
        }
    }
}

struct HomeTileDrop: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let move: (String, String) -> Void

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
                connectionRow(for: homeNeeds)
                HubNeedsYouCard(open: openNeed) { channels.needsOpen = true }
                homeNotice
                tileNotice
                if let plan = model.knowledge?.library?.plan { libraryPlanCard(plan) }
                tileGrid
            }
            .padding(.horizontal, 16)
            // Room for the call bar, so it never lies over the last tile.
            .padding(.bottom, model.voiceCall == nil ? 12 : 28)
            .erased()
        }
        .refreshable {
            connect()
            await markets.load()
        }
        .accessibilityIdentifier("hub.home")
        .fullScreenCover(item: $runningTileApp) { HubAppRunner(run: $0) }
        .task(id: HomeLoad(api: connectedAPI, visible: homeVisible)) {
            guard homeVisible, connectedAPI != nil, let api = chatAPI() else { return }
            homeTiles.api = api
            schedule.use(api)
            async let plans: Void = schedule.follow()
            async let needs: Void = HubNeedsYouModel.shared.follow(api)
            await homeTiles.follow()
            await plans
            await needs
        }
    }

    /// Where a waiting thing is answered: its chat, or the schedule for a job.
    func openNeed(_ item: HubNeedsYou) {
        channels.needsOpen = false
        if let job = item.jobId { reminderOpen = job }
        else if let id = item.sessionId { showChat(HubConversationChoice(sessionId: id, title: item.title, updatedAt: item.at)) }
        else { tasksOpen = true }
    }

    /// Home shows the calendar only in two of its tiles.
    private var homeNeeds: HubHomeData? {
        shownTiles.contains(HomeTile.coming.rawValue) || shownTiles.contains(HomeTile.todo.rawValue) ? .planner : nil
    }

    var homeTitle: some View {
        TimelineView(.everyMinute) { context in
            HubTabTitle(title: Text(context.date.formatted(.dateTime.weekday(.wide))),
                        subtitle: Text(context.date.formatted(.dateTime.day().month(.wide)))) {
                Menu {
                    Button { planOpen = true } label: { Label("Calendar and to-dos", systemImage: "calendar") }
                    Button { tasksOpen = true } label: { Label("Schedule", systemImage: "calendar.badge.clock") }
                    Button { homePanel = .work } label: { Label("Work", systemImage: "bolt") }
                    Button { knowledgeActivityOpen = true } label: { Label("Activity", systemImage: "clock.arrow.circlepath") }
                    Button { usageOpen = true } label: { Label("Usage", systemImage: "chart.bar.xaxis") }
                    Menu { tilesMenu } label: { Label("Tiles on Home", systemImage: "rectangle.grid.2x2") }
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
            .hubTile()
        }
    }

    @ViewBuilder var tileNotice: some View {
        if let error = homeTiles.error {
            HStack(spacing: 12) {
                Text(error).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                Button("Dismiss") { homeTiles.error = nil }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .hubTile()
        }
    }

    // MARK: - The grid

    var shownTiles: [String] {
        // Work takes a place only while there is some.
        homeTiles.value.shown.filter {
            switch HomeTile(rawValue: $0) {
            case .steps: return steps.state != .unavailable
            case .work: return workLine.id != nil
            default: return true
            }
        }
    }

    /// With very large text each tile gets the whole row, so words stay whole.
    func isWide(_ id: String) -> Bool {
        textSize.isAccessibilitySize || tileSize(id) != .small
    }

    func moveTile(_ tile: String, to target: String) {
        let moved = withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { homeTiles.move(tile, to: target) }
        if moved { UISelectionFeedbackGenerator().selectionChanged() }
    }

    var tileGrid: some View {
        VStack(spacing: 0) {
            ForEach(HubHomeTiles.rows(shownTiles, wide: isWide), id: \.self) { row in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(row, id: \.self) { id in
                        homeTile(id)
                            .contextMenu { tileMenu(id) }
                            .onDrag {
                                draggingTile = id
                                return NSItemProvider(object: id as NSString)
                            }
                            .onDrop(of: [UTType.plainText], delegate: HomeTileDrop(target: id, dragging: $draggingTile, move: moveTile))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        // A change the assistant made slides into place as well.
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: homeTiles.value)
    }

    @ViewBuilder func tileMenu(_ id: String) -> some View {
        switch HomeTile(rawValue: id) {
        case .stocks:
            Button { homePanel = .stocks } label: { Label("Add or remove prices", systemImage: "plus") }
        case .usage:
            Button { homePanel = .limits } label: { Label("Choose limits", systemImage: "checklist") }
            Button { usageOpen = true } label: { Label("All limits and costs", systemImage: "list.bullet") }
        case .work:
            Button { tasksOpen = true } label: { Label("Schedule", systemImage: "calendar.badge.clock") }
        case .coming:
            Button { plannerEditor = PlannerEdit(item: nil, kind: .event) } label: { Label("Add an event", systemImage: "plus") }
        case .todo:
            Button { plannerEditor = PlannerEdit(item: nil, kind: .todo) } label: { Label("Add a to-do", systemImage: "plus") }
        case .schedule:
            Button { schedule.wantsNew = true; tasksOpen = true } label: { Label("Add a reminder or job", systemImage: "plus") }
        case .pc:
            Button { HubLiveScreen.watchPC() } label: { Label("Watch the screen", systemImage: "display") }
        case .steps:
            Button { steps.load() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        case .notes:
            Button { noteOpen = .new() } label: { Label("New note", systemImage: "square.and.pencil") }
            Button { noteOpen = .new(speak: true) } label: { Label("Speak a new note", systemImage: "mic") }
        case nil: EmptyView()
        }
        sizeMenu(id)
        Button { askToChange(id) } label: { Label("Ask \(HubAssistantName.current) to change it", systemImage: "wand.and.stars") }
            .disabled(model.connection != .connected)
        Divider()
        if HomeTile(rawValue: id) == nil {
            HubDeleteAction(title: "Remove") {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { homeTiles.remove(id) }
            }
        } else {
            Button { showTile(id, false) } label: { Label("Hide from Home", systemImage: "eye.slash") }
        }
    }

    func homeTile(_ id: String) -> AnyView {
        switch HomeTile(rawValue: id) {
        case .stocks: return AnyView(stocksTile)
        case .usage: return AnyView(usageTile)
        case .work: return AnyView(workTile)
        case .coming: return AnyView(comingTile)
        case .todo: return AnyView(todoTile)
        case .schedule: return AnyView(scheduleTile)
        case .pc: return AnyView(pcTile)
        case .steps: return AnyView(stepsTile)
        case .notes: return AnyView(notesTile)
        case nil:
            guard let tile = homeTiles.value.tile(id) else { return AnyView(EmptyView()) }
            return AnyView(customTile(tile))
        }
    }

    /// A tile that opens something when tapped.
    func tile<Content: View>(_ tile: HomeTile, height: CGFloat, action: @escaping () -> Void,
                             @ViewBuilder content: () -> Content) -> some View {
        self.tile(tile.rawValue, height: height, action: action, content: content)
    }

    func tile<Content: View>(_ id: String, height: CGFloat, action: @escaping () -> Void,
                             @ViewBuilder content: () -> Content) -> some View {
        Button { HubTilePress.tapped(action) } label: {
            content()
                .frame(maxWidth: .infinity, minHeight: height - 32, maxHeight: .infinity, alignment: .topLeading)
                .hubTile()
        }
        .buttonStyle(HubTilePress())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.tile.\(id)")
    }

    // MARK: - Tiles

    var stocksTile: some View {
        let size = shownSize(.stocks)
        return tile(.stocks, height: size == .small ? 162 : 104, action: { homePanel = .stocks }) {
            if size != .small, let entries = markets.value?.entries, !entries.isEmpty {
                stocksRows(entries, count: size == .large ? 7 : 3)
            } else if let entry = markets.value?.entries.first {
                VStack(alignment: .leading, spacing: 4) {
                    HubTileLabel(title: "Stocks")
                    if let quote = entry.quote {
                        HubSparklineView(points: quote.points, tint: quote.tint).frame(maxHeight: .infinity).padding(.vertical, 4)
                        Text(quote.changeText() ?? quote.text(quote.price))
                            .font(.largeTitle.weight(.semibold).monospacedDigit()).foregroundStyle(quote.tint).lineLimit(1).minimumScaleFactor(0.7)
                    } else {
                        Spacer(minLength: 0)
                        Text("No price right now").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(entry.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                emptyTile("Stocks", text: markets.value != nil ? "Follow a share, a currency or a coin"
                              : markets.failed ? "Could not load prices" : nil)
            }
        }
    }

    var usageTile: some View {
        tile(.usage, height: 112, action: { usageOpen = true }) {
            HubUsageSummary(api: model.connection == .connected ? chatAPI() : nil, saved: saved.usage, visible: homeVisible, size: tileSize(.usage))
        }
    }

    /// Something running first, then something that failed, then what has just finished.
    var workLine: (id: String?, title: String, detail: String, state: HubHomeWork.Helper.State?) {
        guard let work = model.work else {
            return (nil, String(localized: "Work"), model.workUnavailable ? String(localized: "Could not load it") : "", nil)
        }
        let now = Date().timeIntervalSince1970 * 1_000
        let items = work.shown.filter { $0.value.origin != "subagent" }.sorted { $0.value.updatedAt > $1.value.updatedAt }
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
        if let first = recent.first(where: { $0.value.completed }), now - first.value.updatedAt < 3_600_000 {
            return (first.key, name(first.value), String(localized: "Done \(Self.ago(first.value.updatedAt))"), .done)
        }
        return (nil, String(localized: "Nothing running"), String(localized: "Work you hand over shows up here"), nil)
    }

    var workTile: some View {
        let line = workLine, more = tileSize(.work) == .large ? moreWork(than: line.id) : []
        return tile(.work, height: 88, action: { homePanel = .work }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: line.state == .running ? "Working on" : "Work")
                HStack(spacing: 10) {
                    Text(line.title).font(.title3).lineLimit(1)
                    Spacer(minLength: 0)
                    if line.state == .running { ProgressView() }
                }
                if !line.detail.isEmpty {
                    Text(line.detail).font(.subheadline).foregroundStyle(line.state == .failed ? HubTint.down : Color.secondary).lineLimit(1)
                }
                ForEach(more, id: \.id) { HubTileRow(title: $0.title, value: $0.detail) }
            }
        }
    }

    var comingTile: some View {
        let events = model.planner?.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" } ?? []
        let size = shownSize(.coming), all = HubSpecialDays.upcoming(events, within: size == .small ? 90 : 365), next = all.first
        return tile(.coming, height: size == .small ? 162 : 104, action: {
            if let next { agendaDate = next.date }
            planOpen = true
        }) {
            if size != .small, next != nil {
                comingRows(all, count: size == .large ? 7 : 3)
            } else if let next {
                let calendar = Calendar.current
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: next.date)).day ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    HubTileLabel(title: "Coming up")
                    Spacer(minLength: 0)
                    if days > 1 {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(days, format: .number).font(.largeTitle.weight(.semibold))
                            Text("days").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(HubSpecialDays.countdown(to: next.date)).font(.largeTitle.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Text(next.title).font(.body).lineLimit(2).multilineTextAlignment(.leading)
                }
            } else {
                emptyTile("Coming up", text: model.planner == nil ? nil : "Nothing in the next months")
            }
        }
    }

    /// The nearest to-dos, ticked off right here. Not one big button: each
    /// circle is its own.
    var todoTile: some View {
        let todos = (model.planner?.items ?? []).filter {
            !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near"
        }.sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
        let size = tileSize(.todo), count = size == .large ? 8 : size == .wide ? 3 : 2
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button { planOpen = true } label: { HubTileLabel(title: "To do").frame(minHeight: 36) }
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
                if model.planner != nil { Text("All clear").font(.subheadline).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
            ForEach(todos.prefix(count)) { compactTodo($0) }
            if todos.count > count {
                Button { planOpen = true } label: {
                    Text("\(todos.count - count) more").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 24)
                }
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.hub)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 8).padding(.bottom, 10)
        .hubTile(padding: 0)
    }

    func compactTodo(_ item: HubHomePlanner.Item) -> some View {
        let done = completingTodos.contains(item.id)
        return HStack(spacing: 8) {
            Button { finishTodo(item) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(done ? HubTint.up : Color.secondary)
                    .frame(minWidth: 26, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Complete \(item.title)")
            Button { plannerEditor = PlannerEdit(item: item, kind: .todo) } label: {
                Text(item.title).font(.body).lineLimit(textSize.isAccessibilitySize ? 4 : 2).multilineTextAlignment(.leading)
                    .hubStrikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.home.todo.\(item.id)")
        }
        .disabled(!canEditPlanner || item.version == nil)
    }

    var pcTile: some View {
        let connected = model.connection == .connected
        return tile(.pc, height: 104, action: { if connected { tab = .pc } else { connect() } }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: "Mini PC")
                Spacer(minLength: 0)
                Text(connected ? "Connected" : model.connection == .connecting ? "Connecting" : "Not connected").font(.title3.weight(.semibold)).lineLimit(1)
            }
        }
    }

    var stepsTile: some View {
        tile(.steps, height: 104, action: {
            switch steps.state {
            case .ask: steps.load(asking: true)
            case .denied: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            case .ready, .unavailable: steps.load()
            }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: "Steps")
                Spacer(minLength: 0)
                switch steps.state {
                case .ready(let count): Text(count, format: .number).font(.title.weight(.semibold).monospacedDigit())
                case .denied: Text("Off in iPhone Settings").font(.subheadline).foregroundStyle(.secondary)
                case .ask, .unavailable: Text("Show today's steps").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    var notesTile: some View {
        let note = notesModel.index.notes.first
        return tile(.notes, height: 88, action: { noteOpen = note.map { HubOpenNote(id: $0.id, isNew: false) } ?? .new() }) {
            VStack(alignment: .leading, spacing: 4) {
                HubTileLabel(title: "Notes", icon: note?.pinned == true ? "pin.fill" : nil)
                if tileSize(.notes) == .large {
                    ForEach(notesModel.index.notes.prefix(6)) { HubTileRow(title: $0.title, value: HubNotesView.when($0.updatedAt)) }
                } else {
                    Text(note?.title ?? String(localized: "Write a note")).font(.title3).lineLimit(1)
                    Text(note.map { $0.snippet.isEmpty ? HubNotesView.when($0.updatedAt) : $0.snippet } ?? String(localized: "Your notes are kept here"))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    /// A tile with nothing in it yet: what it is for, or a spinner while it loads.
    func emptyTile(_ title: LocalizedStringKey, text: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HubTileLabel(title: title)
            Spacer(minLength: 0)
            if let text { Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
            else if model.connection == .connected { ProgressView() }
        }
    }
}
