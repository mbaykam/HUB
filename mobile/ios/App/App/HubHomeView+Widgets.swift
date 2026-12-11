import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// Home's cards: notes, day, briefing, work, and the knowledge summary.
extension HubHomeView {
    /// Home's cards, in the order you arrange them by dragging their titles.
    enum HomeWidget: String, CaseIterable { case notes, day, briefing, work }

    var orderedWidgets: [HomeWidget] {
        var seen = Set<HomeWidget>(), list: [HomeWidget] = []
        for key in widgetOrder.split(separator: ",") {
            if let widget = HomeWidget(rawValue: String(key)), seen.insert(widget).inserted { list.append(widget) }
        }
        for widget in HomeWidget.allCases where !seen.contains(widget) { list.append(widget) }
        return list
    }

    func moveWidget(_ widget: HomeWidget, to target: HomeWidget) {
        var list = orderedWidgets
        guard let from = list.firstIndex(of: widget), let to = list.firstIndex(of: target), from != to else { return }
        list.remove(at: from)
        list.insert(widget, at: to)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { widgetOrder = list.map(\.rawValue).joined(separator: ",") }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    struct HomeWidgetDrop: DropDelegate {
        let target: HomeWidget
        @Binding var dragging: HomeWidget?
        let move: (HomeWidget, HomeWidget) -> Void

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

    /// A long press on a card's title lifts the card; dropping it on another card puts it there.
    struct HomeWidgetDragHandle: ViewModifier {
        let widget: HomeWidget?
        @Binding var dragging: HomeWidget?

        @ViewBuilder func body(content: Content) -> some View {
            if let widget {
                content.onDrag {
                    dragging = widget
                    return NSItemProvider(object: widget.rawValue as NSString)
                }
            } else {
                content
            }
        }
    }

    struct HomeCardStyle: ViewModifier {
        let glass: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if glass { content.hubGlassCard() } else { content.hubCard() }
        }
    }

    /// Knowledge fills the whole screen behind Home's glass cards. The Graph
    /// button hides the cards and hands the graph your fingers; tap it again
    /// to bring the cards back.
    var homeContent: some View {
        ZStack {
            homeGraphLayer
            VStack(spacing: 0) {
                homeHeader
                ZStack(alignment: .bottom) {
                    homeWidgets
                        .opacity(graphMode ? 0 : 1)
                        .allowsHitTesting(!graphMode)
                        .accessibilityHidden(graphMode)
                    VStack(spacing: 8) {
                        knowledgeToggle
                        if graphMode, let value = model.knowledge {
                            graphOverlay(value)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, graphMode ? 0 : 6)
                }
                // During a call the call bar is the message box.
                if !graphMode && model.voiceCall == nil {
                    composer.transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.28), value: graphMode)
        .onChange(of: model.connection) { connection in
            if connection != .connected { graphMode = false }
        }
        .task(id: BriefingLoad(api: model.connection == .connected ? chatAPI().map { ObjectIdentifier($0) } : nil, visible: homeVisible)) {
            guard model.connection == .connected, homeVisible, let api = chatAPI() else { return }
            briefing.api = api
            await briefing.load()
        }
    }

    struct BriefingLoad: Equatable {
        let api: ObjectIdentifier?
        let visible: Bool
    }

    /// The graph behind the cards. It stands still while the cards are up (so
    /// scrolling stays smooth) and comes alive in Graph mode.
    @ViewBuilder var homeGraphLayer: some View {
        if let value = model.knowledge, !value.nodes.isEmpty {
            GeometryReader { geometry in
                HubLivingBrainView(graph: value, height: geometry.size.height, interactive: graphMode, active: homeVisible && graphMode,
                                   projects: projects ?? [], allowsPan: graphMode, openRecord: selectKnowledgeNode,
                                   openProject: { id in projectToEdit = projects?.first { $0.id == id } },
                                   openDomain: { id in
                                       showKnowledge()
                                       focusKnowledgeDomain(id)
                                   }, openExplorer: nil)
            }
            .ignoresSafeArea()
            .allowsHitTesting(graphMode)
            .accessibilityHidden(!graphMode)
            .accessibilityIdentifier("hub.home.brain")
        }
    }

    /// The greeting, with the workspace tools on the left and the channel
    /// list on the right (a swipe to the left opens it too).
    var homeHeader: some View {
        HStack(spacing: 8) {
            Menu {
                Button(action: showKnowledge) { Label("Knowledge", systemImage: "brain") }
                Button { tasksOpen = true } label: { Label("Schedule", systemImage: "calendar.badge.clock") }
                Button { knowledgeActivityOpen = true } label: { Label("Activity", systemImage: "clock.arrow.circlepath") }
                Button { usageOpen = true } label: { Label("Usage", systemImage: "chart.bar.xaxis") }
                Button { knowledgeAppsOpen = true } label: { Label("Apps", systemImage: "square.grid.2x2") }
                Divider()
                Button { settingsOpen = true } label: { Label("Settings", systemImage: "gearshape") }
            } label: {
                Image(systemName: "line.3.horizontal").font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .hubGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .disabled(model.connection != .connected)
            .accessibilityLabel("Workspace tools")
            greeting.frame(maxWidth: .infinity)
            Button(action: openChannelList) {
                Image(systemName: "number").font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .hubGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(model.connection != .connected)
            .accessibilityLabel("Channels")
            .accessibilityIdentifier("hub.home.channels")
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    /// Knowledge's way in, down by the thumb: shows the graph, or the cards again.
    @ViewBuilder var knowledgeToggle: some View {
        if model.knowledge?.nodes.isEmpty == false {
            Button {
                hideKeyboard()
                graphMode.toggle()
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Label(graphMode ? "Cards" : "Knowledge", systemImage: graphMode ? "rectangle.stack" : "brain")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .hubGlass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(graphMode ? "Show cards" : "Explore the knowledge graph")
            .accessibilityIdentifier("hub.home.graphToggle")
        }
    }

    /// In Graph mode: one slim bar with what the graph holds and the ways in.
    /// The graph itself carries the domains; tap one to look inside it.
    func graphOverlay(_ value: HubHomeKnowledge) -> some View {
        let notes = value.nodes.filter { $0.kind != "conversation" }.count
        return HStack(spacing: 8) {
            Text("\(notes) notes · \(value.nodes.count - notes) chats")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { notesOpen = HubNotesRequest() } label: {
                Image(systemName: "note.text").font(.footnote.weight(.semibold)).frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My Notes")
            Button(action: showKnowledge) {
                Label("Explore", systemImage: "arrow.up.right").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(HubWorkspacePalette.accent.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityLabel("Explore knowledge")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .hubGlass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    var homeWidgets: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                connectionRow
                if let plan = model.knowledge?.library?.plan { libraryPlanCard(plan) }
                ForEach(orderedWidgets, id: \.self) { widget in
                    homeWidget(widget)
                        .onDrop(of: [UTType.plainText], delegate: HomeWidgetDrop(target: widget, dragging: $draggingWidget, move: moveWidget))
                }
            }
            .padding(.top, 5)
            .padding(.horizontal, 16)
            // Room for the Knowledge button that floats above the message box.
            .padding(.bottom, 56)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: HomeScrollOffset.self, value: geometry.frame(in: .named("homeScroll")).minY)
            })
            .erased()
        }
        .coordinateSpace(name: "homeScroll")
        // Scrolling the page puts the keyboard away, like Messages. The
        // scroll position is the signal: it moves whichever way the page
        // is dragged, and iOS's own scroll as the keyboard appears is
        // ignored for a moment after focus.
        .onPreferenceChange(HomeScrollOffset.self) { offset in
            defer { homeScrollOffset = offset }
            homePulled(offset)
            guard composerFocused || todoFocused, let offset, let last = homeScrollOffset, abs(offset - last) > 4,
                  Date().timeIntervalSince(keyboardShownAt) > 0.7 else { return }
            hideKeyboard()
        }
        .onChange(of: composerFocused || todoFocused) { focused in
            if focused { keyboardShownAt = Date() }
        }
        .hubDismissesKeyboardOnScroll(hideKeyboard)
    }

    @ViewBuilder func homeWidget(_ widget: HomeWidget) -> some View {
        switch widget {
        case .notes:
            // Your own notes, kept apart from Knowledge.
            section("Notes", icon: "note.text", actionLabel: "Open ↗", open: {
                hideKeyboard()
                notesOpen = HubNotesRequest()
            }, collapsed: $notesCollapsed, widget: .notes) {
                homeNotes
            }
        case .day:
            section("Your day", icon: "calendar", actionLabel: "Open ↗", open: {
                hideKeyboard()
                plannerOpen = true
            }, collapsed: $dayCollapsed, widget: .day) {
                if let planner = model.planner {
                    homeDay(planner)
                }
            }
        case .briefing:
            section("Briefing", icon: "newspaper", actionLabel: "Topics", open: {
                hideKeyboard()
                briefingTopicsOpen = true
            }, collapsed: $briefingCollapsed, widget: .briefing) {
                HubBriefingCard(model: briefing) { briefingTopicsOpen = true }
            }
        case .work:
            if let work = model.work {
                section("Your work", icon: "bolt.fill", collapsed: $workCollapsed, widget: .work) {
                    workSummary(work)
                        // Live while Home is on screen: every few seconds when
                        // something runs, slowly otherwise.
                        .task(id: homeVisible) {
                            guard homeVisible else { return }
                            while !Task.isCancelled {
                                let busy = model.work?.byId.values.contains { $0.running } == true
                                try? await Task.sleep(nanoseconds: busy ? 3_000_000_000 : 15_000_000_000)
                                if Task.isCancelled { return }
                                refreshWork()
                            }
                        }
                }
            } else if model.workUnavailable {
                section("Your work", widget: .work) {
                    Button("Retry loading work", action: connect)
                }
            }
        }
    }
    /// "Good evening" with today's date and a small connection dot.
    var greeting: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let hour = Calendar.current.component(.hour, from: context.date)
            let salutation: LocalizedStringKey = hour < 5 ? "Good night" : hour < 12 ? "Good morning"
                : hour < 18 ? "Good afternoon" : "Good evening"
            VStack(spacing: 1) {
                Text(salutation).font(.headline.weight(.semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.connection == .connected ? Color.green
                              : model.connection == .connecting ? Color.orange : HubWorkspacePalette.muted)
                        .frame(width: 6, height: 6)
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(salutation) + Text(model.connection == .connected ? ", connected" : ", not connected"))
        }
    }

    /// Home is on screen with nothing covering it.
    var homeVisible: Bool {
        selectedChat == nil && !channels.listOpen && channels.info == nil && !knowledgeOpen && !plannerOpen && !tasksOpen &&
            !settingsOpen && !usageOpen && !knowledgeActivityOpen && !knowledgeAppsOpen && runningApp == nil &&
            notesOpen == nil && !briefingTopicsOpen
    }

    /// The web apps Knowledge has saved, one tap from running.
    @ViewBuilder var knowledgeAppsRow: some View {
        let apps = knowledgeApps ?? []
        if !apps.isEmpty || !storeApps.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Apps").font(.subheadline.weight(.semibold))
                    Text(apps.count + storeApps.count, format: .number).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("See all") { knowledgeAppsOpen = true }
                        .font(.footnote).buttonStyle(.plain).foregroundStyle(accent).frame(minHeight: 36)
                        .accessibilityIdentifier("hub.home.apps.all")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(storeApps.prefix(12)) { app in
                            Button { Task { await runStoreApp(app) } } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        HubAppTile(app: app, size: 52)
                                        if openingApp == app.id { ProgressView().tint(.white) }
                                    }
                                    Text(app.title).font(.caption2).lineLimit(1).frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(openingApp != nil)
                            .accessibilityLabel("Open \(app.title)")
                        }
                        ForEach(apps.prefix(max(0, 12 - storeApps.count))) { app in
                            Button { Task { await runApp(app) } } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        HubKnowledgeAppIcon(asset: app, size: 52)
                                        if openingApp == app.id { ProgressView().tint(.white) }
                                    }
                                    Text(HubKnowledgeApps.title(app)).font(.caption2).lineLimit(1).frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(openingApp != nil)
                            .accessibilityLabel("Run \(HubKnowledgeApps.title(app))")
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let appOpenError {
                    Label(appOpenError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.top, 4)
        }
    }

    func loadKnowledgeApps() async {
        guard model.connection == .connected, let api = chatAPI() else { return }
        if let assets = try? await api.knowledgeAssets(), !Task.isCancelled, chatAPI() === api {
            knowledgeApps = HubKnowledgeApps.apps(in: assets)
        }
        if let snapshot = try? await api.apps(), !Task.isCancelled, chatAPI() === api { storeApps = snapshot.apps }
    }

    func runStoreApp(_ app: HubApp) async {
        guard openingApp == nil, let api = chatAPI() else { return }
        openingApp = app.id
        appOpenError = nil
        defer { openingApp = nil }
        do { runningStoreApp = HubAppRun(title: app.title, html: try await api.appHTML(app)) }
        catch { appOpenError = "Could not open \(app.title). Check that HUB is online and try again." }
    }

    func runApp(_ app: HubKnowledgeAsset) async {
        guard openingApp == nil, let api = chatAPI() else { return }
        openingApp = app.id
        appOpenError = nil
        defer { openingApp = nil }
        do { runningStoreApp = try await api.runnableKnowledgeApp(app) }
        catch { appOpenError = "Could not open \(HubKnowledgeApps.title(app)). Check that HUB is online and try again." }
    }

    func knowledgeSummary(_ graph: HubHomeKnowledge, notes: Int) -> some View {
        let domains = graph.domains?.filter { $0.status == "active" && $0.parentId == nil }.count ?? 0
        let stats = [(notes, "Brain notes"), (domains, "Domains"), (graph.edges.count, "Connections"),
                     (graph.nodes.count - notes, "Chats"), (graph.myNotes?.count ?? 0, "My Notes")]
        return Group {
            if #available(iOS 16.0, *) {
                ViewThatFits(in: .horizontal) {
                    knowledgeStatsLine(stats)
                    knowledgeStatsRows(stats)
                }
            } else {
                knowledgeStatsRows(stats)
            }
        }
        .font(.caption2)
    }

    func knowledgeStatsLine(_ stats: [(Int, String)]) -> some View {
        HStack(spacing: 7) {
            ForEach(stats.indices, id: \.self) { index in
                knowledgeStat(stats[index].0, label: stats[index].1).fixedSize()
            }
        }
    }

    func knowledgeStatsRows(_ stats: [(Int, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([0, 2], id: \.self) { index in
                HStack(spacing: 12) {
                    knowledgeStat(stats[index].0, label: stats[index].1)
                    knowledgeStat(stats[index + 1].0, label: stats[index + 1].1)
                }
            }
        }
    }

    func knowledgeStat(_ value: Int, label: String) -> some View {
        (Text(value, format: .number).fontWeight(.semibold) + Text(" \(label)").foregroundColor(HubWorkspacePalette.muted))
            .accessibilityElement(children: .combine)
    }

    func refreshWork() {
        guard model.connection == .connected, let api = chatAPI() else { return }
        Task {
            if let value = try? await api.workActivity(), chatAPI() === api {
                model.work = value
                model.workUnavailable = false
            }
        }
    }

    /// Your work, live: what needs you, what is running (helpers under the chat
    /// that started them) and what finished recently, plus a live view of the
    /// PC's screen that opens only when tapped.
    func workSummary(_ work: HubHomeWork) -> some View {
        let now = Date().timeIntervalSince1970 * 1_000
        let all = work.byId.map { (id: $0.key, item: $0.value) }
        let top = all.filter { $0.item.origin != "subagent" }
        let helpers = all.filter { $0.item.origin == "subagent" }
        let needsYou = top.filter { $0.item.failed && now - $0.item.updatedAt < 2 * 3_600_000 }.sorted { $0.item.updatedAt > $1.item.updatedAt }
        let running = all.filter { $0.item.running && ($0.item.origin != "subagent" || $0.item.parentId == nil || work.byId[$0.item.parentId!]?.running != true) }
            .sorted { ($0.item.since ?? $0.item.updatedAt) > ($1.item.since ?? $1.item.updatedAt) }
        let done = top.filter { !$0.item.running && ($0.item.completed || $0.item.stopped) && now - $0.item.updatedAt < 2 * 3_600_000 }
            .sorted { $0.item.updatedAt > $1.item.updatedAt }
        let stale = model.connection != .connected || model.workUnavailable
        return VStack(alignment: .leading, spacing: 10) {
            if stale { Text("Status unavailable. Showing the last known work.").font(.footnote).foregroundStyle(.secondary) }
            if let api = chatAPI(), model.connection == .connected {
                HubScreenLiveCard(api: api, open: $screenLiveOpen, visible: homeVisible)
            }
            if !needsYou.isEmpty {
                workGroup("Needs you", tint: .orange)
                ForEach(needsYou, id: \.id) { entry in workRow(entry.id, entry.item, status: "Failed · open to see why", stop: false) }
            }
            if !running.isEmpty {
                workGroup("Working", tint: HubWorkspacePalette.accent)
                ForEach(running, id: \.id) { entry in
                    workRow(entry.id, entry.item, status: Self.doing(entry.item), stop: true)
                    ForEach(helpers.filter { $0.item.parentId == entry.id && $0.item.running }, id: \.id) { helper in
                        workRow(helper.id, helper.item, status: Self.doing(helper.item), stop: true, nested: true)
                    }
                }
            }
            if needsYou.isEmpty && running.isEmpty {
                Text(done.isEmpty ? "Nothing running right now." : "Nothing running right now.").font(.subheadline).foregroundStyle(.secondary)
            }
            if !done.isEmpty {
                DisclosureGroup(isExpanded: $doneOpen) {
                    ForEach(done.prefix(8), id: \.id) { entry in
                        workRow(entry.id, entry.item, status: entry.item.stopped ? "Stopped" : "Done · " + Self.ago(entry.item.updatedAt), stop: false)
                    }
                } label: {
                    Text("Done · \(done.count)").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("hub.work.done")
            }
        }
    }

    func workGroup(_ title: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    func workRow(_ id: String, _ item: HubHomeWork.Item, status: String, stop: Bool, nested: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if nested { Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
            Button {
                showChat(HubConversationChoice(sessionId: id, title: item.title ?? "Conversation", updatedAt: item.updatedAt))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title?.isEmpty == false ? item.title! : (nested ? "Helper" : "Conversation")).lineLimit(2)
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if stop, item.running, let api = chatAPI() {
                Button {
                    Task { try? await api.cancelChat(sessionID: id); refreshWork() }
                } label: {
                    Image(systemName: "stop.circle").font(.title3).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Stop \(item.title ?? "this work")")
            }
        }
        .padding(.leading, nested ? 14 : 0)
        .disabled(model.connection != .connected)
    }

    /// What a running item is doing, in plain words, and for how long.
    static func doing(_ item: HubHomeWork.Item) -> String {
        let since = item.since.map { " · " + Self.duration(Date().timeIntervalSince1970 * 1_000 - $0) } ?? ""
        guard let tool = item.doing else { return "Working" + since }
        let text: String
        switch true {
        case tool.hasPrefix("camofox_") || tool == "web_fetch": text = "Browsing the web"
        case tool.hasPrefix("hub_desktop") || tool == "hub_capture_desktop": text = "Using the PC screen"
        case tool == "pwsh" || tool.hasPrefix("job_"): text = "Running a command"
        case ["read", "write", "edit", "glob", "grep"].contains(tool): text = "Working on files"
        case tool.hasPrefix("hub_knowledge") || tool == "hub_memory_index": text = "Checking Knowledge"
        case tool.hasPrefix("hub_research"): text = "Researching"
        case tool == "hub_delegate" || tool.hasPrefix("hub_character_"): text = "Starting a helper"
        case tool.hasPrefix("hub_mail"): text = "Reading mail"
        case tool == "hub_present": text = "Building a visual"
        case tool == "hub_send_file": text = "Sending you a file"
        case tool.hasPrefix("hub_skill"): text = "Using a skill"
        case tool.hasPrefix("hub_schedule") || tool == "hub_planner": text = "Planning"
        default: text = "Working"
        }
        return text + since
    }

    static func duration(_ milliseconds: Double) -> String {
        let seconds = max(0, Int(milliseconds / 1_000))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        return "\(seconds / 3_600)h \(seconds % 3_600 / 60)m"
    }

    static func ago(_ milliseconds: Double) -> String {
        duration(Date().timeIntervalSince1970 * 1_000 - milliseconds) + " ago"
    }

    /// The Knowledge graph on Home: about half the screen.
    static var brainHeight: CGFloat { max(300, min(520, UIScreen.main.bounds.height * 0.46)) }

    func knowledgeSectionChip(_ title: LocalizedStringKey, icon: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.caption)
                Text(title).font(.caption).lineLimit(1)
                Text(count, format: .number).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .overlay(Capsule().strokeBorder(HubWorkspacePalette.border.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
        .buttonStyle(.plain)
    }

    /// Knowledge AI's proposal for the whole library, waiting for the user.
    func libraryPlanCard(_ plan: HubHomeKnowledge.Library.Plan) -> some View {
        Button { libraryPlanOpen = plan } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "books.vertical").font(.title3).foregroundStyle(HubWorkspacePalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Knowledge AI has a plan for your library").font(.subheadline.weight(.semibold))
                    Text("\(plan.changes.count) changes · review before anything moves").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(HubWorkspacePalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.knowledge.libraryPlan")
    }

    func decideLibrary(_ plan: HubHomeKnowledge.Library.Plan, approve: Bool) {
        guard let api = chatAPI(), !libraryDeciding else { return }
        libraryDeciding = true
        libraryError = nil
        Task {
            defer { libraryDeciding = false }
            do {
                try await api.decideLibraryPlan(id: plan.id, approve: approve)
                libraryPlanOpen = nil
                await refreshKnowledgeGraph()
            } catch {
                libraryError = "HUB could not save your answer. Check the connection and try again."
            }
        }
    }

    /// Pinned notes first, then the latest, with a button for a new one.
    @ViewBuilder var homeNotes: some View {
        let shown = Array(notesModel.index.notes.prefix(3))
        VStack(alignment: .leading, spacing: 8) {
            ForEach(shown) { note in
                Button {
                    hideKeyboard()
                    notesOpen = HubNotesRequest(noteID: note.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: note.pinned ? "pin.fill" : note.checklist.total > 0 ? "checklist" : "note.text")
                            .font(.caption).foregroundStyle(.secondary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(note.snippet.isEmpty ? HubNotesView.when(note.updatedAt) : note.snippet)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.home.note.\(note.id)")
            }
            Button {
                hideKeyboard()
                notesOpen = HubNotesRequest(startNew: true)
            } label: {
                Label("New Note", systemImage: "square.and.pencil").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(HubWorkspacePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(HubWorkspacePalette.accent)
            .accessibilityIdentifier("hub.home.newNote")
        }
    }

    func section<Content: View>(_ title: LocalizedStringKey, icon: String? = nil, actionLabel: LocalizedStringKey = "Open", open: (() -> Void)? = nil,
                                        collapsed: Binding<Bool>? = nil, widget: HomeWidget? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // A collapsible section folds and unfolds from its title.
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { collapsed?.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(width: 26, height: 26)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)
                        }
                        Text(title)
                            .font(.headline)
                        if let collapsed {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(collapsed.wrappedValue ? -90 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(collapsed != nil)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(collapsed.map { Text($0.wrappedValue ? "Collapsed" : "Expanded") } ?? Text(""))
                if let open {
                    Spacer()
                    Button(action: open) { Text(actionLabel).font(.footnote).foregroundStyle(accent).frame(minHeight: 40) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(actionLabel))
                }
            }
            .modifier(HomeWidgetDragHandle(widget: widget, dragging: $draggingWidget))
            if collapsed?.wrappedValue != true { content() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HomeCardStyle(glass: widget != nil))
    }
}
