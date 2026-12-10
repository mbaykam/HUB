import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// The side panels: workspace tools, chat history, projects and workspaces.
extension HubHomeView {
    func showPanel(_ destination: Panel) {
        hideKeyboard()
        withAnimation(Self.panelSpring) { panelDrag = 0; panel = destination }
    }

    func closePanel() {
        historyQuery = ""
        historyResults = nil
        historyFailed = false
        withAnimation(Self.panelSpring) { panel = nil; panelDrag = 0; draggingPanel = nil }
    }

    func dismissKeyboard(then action: () -> Void) {
        hideKeyboard()
        action()
    }

    func hideKeyboard() {
        composerFocused = false
        todoFocused = false
    }

    func panelContent(_ destination: Panel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if destination == .history {
                    Text("Chats").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                } else {
                    Button {
                        closePanel()
                        settingsOpen = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    }
                    .hubGlassButton()
                }
                Spacer()
                Button(action: closePanel) {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .hubGlassCircle()
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close panel")
            }
            if destination == .history {
                historyPanel
            } else {
                workspaceTools
                .disabled(model.connection != .connected)
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        // A floating glass sheet, inset from the screen edges like the
        // system's own sidebars, darkened enough to read long lists on.
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(HubWorkspacePalette.panel.opacity(0.62)))
        .hubGlass(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
    }

    var workspaceTools: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    section("Knowledge", actionLabel: "Explore", open: showKnowledge) {
                        if let graph = model.knowledge {
                            HubLivingBrainView(graph: graph, height: 130, active: panel == .tools, openRecord: selectKnowledgeNode,
                                               openExplorer: showKnowledge)
                            let chats = graph.nodes.filter { $0.kind == "conversation" }.count
                            HStack(spacing: 6) {
                                Text("\(graph.nodes.count - chats) brain notes · \(chats) chats")
                                if model.refreshing { ProgressView().controlSize(.mini).accessibilityLabel("Updating") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        } else if model.incomplete || model.connection != .connected {
                            Button("Retry", action: connect)
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 130)
                                .disabled(model.connection == .connecting)
                        } else {
                            RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.08))
                                .frame(height: 130)
                                .overlay(ProgressView())
                                .accessibilityLabel("Loading Knowledge")
                        }
                    }
                    VStack(spacing: 8) {
                        toolTile("Activity", icon: "clock.arrow.circlepath") {
                            closePanel()
                            knowledgeActivityOpen = true
                        }
                        toolTile("Usage", icon: "chart.bar.xaxis") {
                            closePanel()
                            usageOpen = true
                        }
                        toolTile("Apps", icon: "square.grid.2x2") {
                            closePanel()
                            knowledgeAppsOpen = true
                        }
                    }
                    .frame(width: 78)
                    .disabled(model.connection != .connected)
                }
                Button {
                    closePanel()
                    tasksOpen = true
                } label: {
                    section("Schedule") {
                        Text("Reminders, scheduled jobs and the heartbeat").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.connection != .connected)
            }
        }
    }

    func toolTile(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HubWorkspacePalette.border.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    var historyPanel: some View {
        let query = String(historyQuery.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search chats", text: $historyQuery)
                .hubSearchField()
                .submitLabel(.search)
                .disabled(model.connection != .connected)
            Button { Task { await newChat() } } label: {
                Label("New chat", systemImage: "square.and.pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .hubGlassButton(prominent: true)
            .disabled(creatingChat || model.connection != .connected)
            .opacity(creatingChat || model.connection != .connected ? 0.5 : 1)
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        projectsSection
                        pinnedHistory
                    }
                    if let results = query.isEmpty ? model.conversations : historyResults?.conversations {
                        let pinnedIDs = query.isEmpty ? Set(bookmarks?.sessionIds ?? []) : []
                        // Chats in a project are listed under it, not twice.
                        let projectIDs = query.isEmpty ? Set((projects ?? []).flatMap(\.sessionIds)) : []
                        let conversations = results.filter {
                            !archivedSessions.contains($0.sessionId) && !pinnedIDs.contains($0.sessionId) && !projectIDs.contains($0.sessionId)
                        }
                        if conversations.isEmpty && pinnedIDs.isEmpty {
                            Text(query.isEmpty ? "No conversations yet" : "No matching conversations")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 12)
                        }
                        if query.isEmpty {
                            ForEach(historyGroups(conversations)) { group in
                                historySectionLabel(group.title)
                                ForEach(group.chats, id: \.sessionId) { chat in historyRow(chat) }
                            }
                        } else {
                            ForEach(conversations, id: \.sessionId) { chat in
                                historyRow(chat)
                            }
                        }
                        if !query.isEmpty, historyResults?.hasMore == true {
                            Text("Narrow your search to see more matches.").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if model.connection != .connected || (query.isEmpty && model.incomplete) {
                        connectionRow
                    } else if historyFailed {
                        Button("Retry search") { historyAttempt += 1 }.frame(minHeight: 44)
                    } else {
                        ProgressView(query.isEmpty ? "Loading conversations…" : "Searching…").padding(.vertical, 8)
                    }
                }
            }
            // Voice chats are ordinary chats: they are in this list, not in a
            // separate Voice History.
        }
        .task(id: model.connection == .connected) { await loadBookmarks() }
        .task(id: WorkspaceRequest(connected: model.connection == .connected, attempt: workspaceAttempt)) {
            if model.connection == .connected { await loadWorkspaces() }
        }
        .task(id: WorkspaceRequest(connected: model.connection == .connected, attempt: projectsAttempt)) {
            if model.connection == .connected { await loadProjects() }
        }
        .task(id: HistoryRequest(query: query, attempt: historyAttempt, connected: model.connection == .connected)) {
            historyResults = nil
            historyFailed = false
            guard !query.isEmpty, let api = chatAPI() else { return }
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                let result = try await api.list(search: query)
                if !Task.isCancelled { historyResults = result }
            } catch {
                if !Task.isCancelled { historyFailed = true }
            }
        }
    }

    struct KnowledgeAppsRequest: Equatable {
        let connected: Bool
        let notes: Int
    }

    struct WorkspaceRequest: Equatable {
        let connected: Bool
        let attempt: Int
    }

    /// Projects sit at the top of the panel: a collapsible list, each project
    /// opening to its chats. Creating one only asks for a name.
    var projectsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { projectsExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Projects").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(projectsExpanded ? 90 : 0))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.projects.toggle")
                .accessibilityLabel(projectsExpanded ? "Projects, expanded" : "Projects, collapsed")
                Button {
                    newProjectName = ""
                    newProjectOpen = true
                } label: {
                    Image(systemName: "plus").font(.footnote.weight(.semibold)).frame(width: 44, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.projects.new")
                .accessibilityLabel("New project")
                .disabled(projectBusy || model.connection != .connected)
            }
            .padding(.top, 8)
            if projectsExpanded {
                if let projectError {
                    Text(projectError).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 10)
                    Button("Retry") { projectsAttempt += 1 }.font(.footnote).frame(minHeight: 44).padding(.horizontal, 10)
                }
                if let projects {
                    if projects.isEmpty {
                        Button {
                            newProjectName = ""
                            newProjectOpen = true
                        } label: {
                            Label("New project", systemImage: "folder.badge.plus")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(projects) { project in projectRow(project) }
                } else if projectError == nil && model.connection == .connected {
                    ProgressView().padding(.horizontal, 10).frame(minHeight: 44)
                }
            }
        }
    }

    func projectRow(_ project: HubProject) -> some View {
        let open = expandedProjects.contains(project.id)
        let chats = project.sessionIds.filter { !archivedSessions.contains($0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if open { expandedProjects.remove(project.id) } else { expandedProjects.insert(project.id) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: open ? "folder.fill" : "folder")
                            .font(.caption)
                            .foregroundStyle(accent)
                            .frame(width: 18)
                        Text(project.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer()
                        if !chats.isEmpty {
                            Text("\(chats.count)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.project.\(project.id)")
                .accessibilityLabel("\(project.name), \(chats.count) chats")
                Menu {
                    Button { Task { await newChat(projectID: project.id) } } label: {
                        Label("New chat in project", systemImage: "square.and.pencil")
                    }
                    Button { closePanel(); projectToEdit = project } label: {
                        Label("Instructions and note", systemImage: "doc.text")
                    }
                    Button(role: .destructive) { projectToRemove = project } label: {
                        Label("Remove project", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .disabled(projectBusy)
                .accessibilityLabel("Options for \(project.name)")
            }
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(chats, id: \.self) { id in
                        historyRow(workspaceChats[id] ?? HubConversationChoice(sessionId: id, title: "Untitled conversation", updatedAt: 0))
                    }
                    Button { Task { await newChat(projectID: project.id) } } label: {
                        Label("New chat in project", systemImage: "plus")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(creatingChat || projectBusy)
                }
                .padding(.leading, 14)
            }
        }
    }

    func loadProjects() async {
        guard let api = chatAPI() else { if projects == nil { projects = [] }; return }
        do {
            let snapshot = try await api.projects()
            guard !Task.isCancelled, chatAPI() === api else { return }
            projects = snapshot.projects
            projectError = nil
            // Chats only listed under a project still need their titles.
            let missing = snapshot.projects.flatMap(\.sessionIds).filter { workspaceChats[$0] == nil }
            if !missing.isEmpty, let titles = try? await api.workspaceChatTitles(), chatAPI() === api {
                workspaceChats.merge(titles) { cached, _ in cached }
            }
        } catch {
            if !Task.isCancelled && chatAPI() === api {
                projectError = "Projects need HUB 1.10.18 or newer on your PC."
            }
        }
    }

    @discardableResult
    func changeProjects(_ change: HubProjectChange) async throws -> HubProjectsSnapshot? {
        guard !projectBusy, let api = chatAPI() else { return nil }
        projectBusy = true
        defer { projectBusy = false }
        do {
            let snapshot = try await api.changeProject(change)
            guard chatAPI() === api else { return nil }
            projects = snapshot.projects
            projectError = nil
            return snapshot
        } catch {
            if chatAPI() === api { projectError = "Could not update projects. Check the connection and try again." }
            throw error
        }
    }

    func createProject(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let snapshot = try? await changeProjects(.create(name: trimmed)),
              let created = snapshot.projects.first else { return }
        projectsExpanded = true
        expandedProjects.insert(created.id)
    }

    func loadWorkspaces() async {
        guard let api = chatAPI() else { return }
        workspaceError = nil
        do {
            let snapshot = try await api.workspaces()
            let items = snapshot.items
            guard !Task.isCancelled, chatAPI() === api, !workspaceBusy else { return }
            workspaces = items
            archivedSessions = Set(snapshot.archivedSessionIds)
            // Titles are a nicety: the workspaces stay listed if they fail.
            var known = Dictionary(model.conversations?.map { ($0.sessionId, $0) } ?? [], uniquingKeysWith: { a, _ in a })
            known.merge(workspaceChats) { _, cached in cached }
            workspaceChats = known
            if items.contains(where: { $0.sessionIds.contains { known[$0] == nil } }),
               let titles = try? await api.workspaceChatTitles() {
                guard !Task.isCancelled, chatAPI() === api else { return }
                workspaceChats = titles
            }
        } catch {
            if !Task.isCancelled && chatAPI() === api { workspaceError = "Could not refresh workspaces." }
        }
    }

    func archiveSession(_ id: String) async {
        guard !workspaceBusy, let api = chatAPI() else { return }
        workspaceBusy = true
        defer { workspaceBusy = false }
        do {
            let archived = try await api.archiveWorkspaceSession(id)
            guard chatAPI() === api else { return }
            archivedSessions = archived
            workspaceAttempt += 1
        } catch {
            if chatAPI() === api { workspaceError = "Could not confirm the archive. Refresh workspaces to check." }
        }
    }

    /// Pinned chats sit on top only when there are some; pin and unpin from a row's long-press menu.
    @ViewBuilder var pinnedHistory: some View {
        if let bookmarks {
            let byID = Dictionary((model.conversations ?? []).map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            let visible = bookmarks.sessionIds.filter { !archivedSessions.contains($0) }
            if !visible.isEmpty {
                historySectionLabel("Pinned")
                ForEach(visible, id: \.self) { id in
                    historyRow(byID[id] ?? HubConversationChoice(sessionId: id, title: "Pinned conversation", updatedAt: 0))
                }
            }
        }
        if bookmarksError {
            Button("Retry loading pinned chats") { Task { await loadBookmarks() } }
                .font(.footnote)
                .frame(minHeight: 44)
        }
    }

    struct HistoryGroup: Identifiable {
        let title: String
        let chats: [HubConversationChoice]
        var id: String { title }
    }

    func historyGroups(_ chats: [HubConversationChoice]) -> [HistoryGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        var buckets: [[HubConversationChoice]] = [[], [], [], []]
        for chat in chats {
            let date = Date(timeIntervalSince1970: chat.updatedAt / 1_000)
            let index = chat.updatedAt <= 0 ? 3 : date >= today ? 0 : date >= yesterday ? 1 : date >= week ? 2 : 3
            buckets[index].append(chat)
        }
        let titles = ["Today", "Yesterday", "Previous 7 days", "Earlier"]
        return titles.indices.compactMap { index in
            buckets[index].isEmpty ? nil : HistoryGroup(title: titles[index], chats: buckets[index])
        }
    }

    func historySectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    func historyTime(_ updatedAt: Double) -> String? {
        guard updatedAt > 0 else { return nil }
        let date = Date(timeIntervalSince1970: updatedAt / 1_000)
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    func historyRow(_ chat: HubConversationChoice) -> some View {
        let pinned = bookmarks?.sessionIds.contains(chat.sessionId) == true
        return HStack(spacing: 6) {
            Button { showChat(chat) } label: {
                HStack(spacing: 10) {
                    Image(systemName: pinned ? "pin.fill" : "bubble.left")
                        .font(.caption)
                        .foregroundStyle(pinned ? accent : HubWorkspacePalette.muted)
                        .frame(width: 18)
                    Text(chat.title)
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let time = historyTime(chat.updatedAt) {
                        Text(time).font(.caption2).foregroundStyle(.secondary).fixedSize()
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.history.\(chat.sessionId)")
            .accessibilityLabel(pinned ? "\(chat.title), pinned" : chat.title)
            .accessibilityAction(named: pinned ? "Unpin" : "Pin") {
                Task { await setPinned(chat.sessionId, pinned: !pinned) }
            }
            .contextMenu {
                if bookmarks != nil {
                    Button { Task { await setPinned(chat.sessionId, pinned: !pinned) } } label: {
                        Label(pinned ? "Unpin" : "Pin to top", systemImage: pinned ? "pin.slash" : "pin")
                    }
                    .disabled(bookmarksBusy)
                }
                if let projects, !projects.isEmpty {
                    let current = projects.first { $0.sessionIds.contains(chat.sessionId) }
                    Menu {
                        ForEach(projects.filter { $0.id != current?.id }) { project in
                            Button(project.name) { Task { try? await changeProjects(.add(id: project.id, sessionID: chat.sessionId)) } }
                        }
                    } label: {
                        Label(current == nil ? "Add to project" : "Move to project", systemImage: "folder")
                    }
                    .disabled(projectBusy)
                    if current != nil {
                        Button { Task { try? await changeProjects(.detach(sessionID: chat.sessionId)) } } label: {
                            Label("Remove from project", systemImage: "folder.badge.minus")
                        }
                        .disabled(projectBusy)
                    }
                }
                Button(role: .destructive) { sessionToArchive = chat } label: {
                    Label("Archive conversation", systemImage: "archivebox")
                }
                .disabled(workspaceBusy)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.connection != .connected)
    }

    func loadBookmarks() async {
        guard !bookmarksBusy, let api = chatAPI() else { return }
        bookmarksBusy = true
        defer { bookmarksBusy = false }
        do {
            let value = try await api.chatBookmarks()
            if !Task.isCancelled { bookmarks = value; bookmarksError = false }
        } catch {
            if !Task.isCancelled { bookmarksError = true }
        }
    }

    func setPinned(_ id: String, pinned: Bool) async {
        guard !bookmarksBusy, let api = chatAPI() else { return }
        bookmarksBusy = true
        defer { bookmarksBusy = false }
        do {
            let value = try await api.setChatPinned(sessionID: id, pinned: pinned)
            guard chatAPI() === api else { return }
            bookmarks = value
            bookmarksError = false
        } catch {
            if chatAPI() === api { bookmarksError = true }
        }
    }

    func newChat(projectID: String? = nil, action: HubNativeChatRequest.ComposerAction? = nil) async {
        guard !model.sending, !creatingChat, let api = chatAPI() else { return }
        // Started from Home or from the drawer over a chat; give up if the user opens another chat meanwhile.
        let startedIn = selectedChat?.request.id
        creatingChat = true
        let initialDraft = action == nil ? "" : model.draft
        defer { creatingChat = false }
        do {
            let id = try await api.createChat()
            guard chatAPI() === api else { return }
            if let projectID {
                // The chat joins the project before its first message, so its
                // first reply already sees the project's instructions and note.
                let snapshot = try await api.changeProject(.add(id: projectID, sessionID: id))
                guard chatAPI() === api else { return }
                projects = snapshot.projects
                workspaceChats[id] = HubConversationChoice(sessionId: id, title: "New chat", updatedAt: Date().timeIntervalSince1970 * 1_000)
            }
            guard selectedChat?.request.id == startedIn else { return }
            if action != nil, model.draft == initialDraft { model.draft = "" }
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: id, title: "New chat", updatedAt: 0),
                                          initialDraft: initialDraft, composerAction: action))
        } catch {
            if chatAPI() === api {
                if projectID != nil { projectError = "Could not open a chat in this project." }
                else { model.sendError = "Could not open a new conversation. Try again when connected." }
            }
        }
    }

    func updateChatTitle(_ id: String, name: String) {
        let choice = HubConversationChoice(sessionId: id, title: name, updatedAt: Date().timeIntervalSince1970 * 1_000)
        if let recent = model.conversations, recent.contains(where: { $0.sessionId == id }) {
            model.conversations = recent.map { $0.sessionId == id ? choice : $0 }
        }
        workspaceChats[id] = choice
    }

    struct HistoryRequest: Equatable {
        let query: String
        let attempt: Int
        let connected: Bool
    }

    func showKnowledge() {
        dismissKeyboard {
            closePanel()
            knowledgeOpen = true
        }
    }

    enum ActivityDestination {
        case record(String)
        case conversation(String)
    }

    func openActivityDestination() {
        let destination = activityDestination
        activityDestination = nil
        switch destination {
        case .record(let id): selectKnowledgeNode(id)
        case .conversation(let id): openChat(id)
        case nil: break
        }
    }

    func showChat(_ chat: HubConversationChoice) {
        showChat(HubNativeChatRequest(choice: chat))
    }

    func showChat(_ request: HubNativeChatRequest) {
        guard let api = chatAPI() else { return }
        dismissKeyboard {
            closePanel()
            knowledgeOpen = false
            tasksOpen = false
            usageOpen = false
            settingsOpen = false
            plannerOpen = false
            plannerEditor = nil
            knowledgeActivityOpen = false
            selectedChat = (request, api)
        }
    }

    func clearKnowledgeSelection() {
        selectedNoteID = nil
        selectedNote = nil
        selectedKnowledgeSource = nil
        knowledgeForgetOpen = false
        noteLoadFailed = false
        noteEditing = false
        noteDraft = ""
        noteSaveFailed = false
    }

    func selectKnowledgeNode(_ id: String) {
        showKnowledge()
        selectedNoteID = id
        selectedNote = nil
        noteLoadFailed = false
        noteAttempt += 1
    }
}
