import SwiftUI
import HubNative

/// Projects and chats, as they rise from the assistant in the bar. Projects:
/// the ongoing conversation on top, then the projects, then quick chats.
/// Chats: every conversation by day. Archived: what was put away.
@MainActor
struct HubProjectsPanel: View {
    let api: HubConversationAPI?
    @ObservedObject var channels: HubChannelsModel
    @ObservedObject var model = HubThreadsModel.shared
    /// On screen, with nothing over it: only then the list keeps itself current.
    let visible: Bool
    let connected: Bool
    let actions: HubProjectActions
    let addInside: (HubChannelRef) -> Void
    let reload: () async -> Void
    @Binding var query: String
    @Binding var page: HubDrawerPage

    private var archived: Bool { page == .archived }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var shelf: HubThreadShelf {
        HubThreadShelf(threads: model.threads ?? [], projects: channels.snapshot?.projects ?? [], mainID: channels.mainID)
    }

    var body: some View {
        let shelf = self.shelf
        List {
            Group {
                if searching { results(shelf) } else {
                    switch page {
                    case .projects: active(shelf)
                    case .chats: history(shelf)
                    case .archived: putAway(shelf)
                    }
                }
            }
            // Under an open chat VoiceOver would still read the rows: the list
            // itself does not pass on that it is covered.
            .accessibilityHidden(!visible)
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(HubWorkspacePalette.border.opacity(0.1))
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        }
        .listStyle(.plain)
        .accessibilityHidden(!visible)
        .hubClearList()
        .refreshable { await reload() }
        // Rows fade out above the buttons instead of being cut through.
        .hubFadesAtBottom()
        .safeAreaInset(edge: .bottom, spacing: 0) { HubThreadNotices(model: model) }
        .task(id: Watch(api: api.map { ObjectIdentifier($0) }, on: visible && connected)) {
            guard visible, connected, let api else { return }
            await model.follow(api) { channels.snapshot }
        }
        .task(id: query) { await model.search(query) }
    }

    private struct Watch: Equatable {
        let api: ObjectIdentifier?
        let on: Bool
    }

    // MARK: - Active

    @ViewBuilder private func active(_ shelf: HubThreadShelf) -> some View {
        mainRow(shelf.main)
        Section {
            if channels.snapshot == nil {
                missing(channels.error)
            } else if shelf.topProjects.isEmpty {
                Text("Make a project for each part of your life or work. Each one keeps its own threads, files and notes.")
                    .font(.body).foregroundStyle(.secondary)
            }
            ForEach(shelf.topProjects) { top in
                projectRow(top, shelf)
                ForEach(shelf.below(top.id)) { projectRow($0.project, shelf, depth: $0.depth) }
            }
        }
        Section {
            let chats = shelf.quickChats()
            if model.threads == nil {
                if channels.snapshot != nil { missing(model.failed ? String(localized: "Could not load your chats.") : nil) }
            } else if chats.isEmpty {
                Text("Tap the assistant to start one.").font(.body).foregroundStyle(.secondary)
            }
            ForEach(chats.prefix(8)) { threadRow($0, shelf) }
            if chats.count > 8 {
                Button("All chats") { page = .chats }.frame(minHeight: 44).foregroundStyle(HubWorkspacePalette.accent)
            }
        } header: { heading(String(localized: "Quick chats")) }
    }

    // MARK: - Every chat by day

    @ViewBuilder private func history(_ shelf: HubThreadShelf) -> some View {
        let chats = shelf.allChats, pinned = chats.filter(\.pinned)
        if model.threads == nil {
            missing(model.failed ? String(localized: "Could not load your chats.") : channels.error)
        } else if chats.isEmpty {
            Text("Tap the assistant to start one.").font(.body).foregroundStyle(.secondary).listRowSeparator(.hidden)
        }
        if !pinned.isEmpty { Section { ForEach(pinned) { threadRow($0, shelf, names: true) } } header: { heading(String(localized: "Pinned")) } }
        ForEach(HubDayGroup.groups(chats.filter { !$0.pinned }, at: \.updatedAt)) { day in
            Section { ForEach(day.items) { threadRow($0, shelf, names: true, underItsDay: true) } } header: { heading(day.id.title) }
        }
    }

    private func mainRow(_ main: HubThread?) -> some View {
        Button(action: actions.openMain) {
            HStack(spacing: 12) {
                HubAssistantMark(busy: channels.opening == HubChannelRef.main.id, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(HubAssistantName.current).font(.body.weight(main?.unread == true ? .semibold : .medium)).lineLimit(1)
                    if let state = main.flatMap({ HubThreadWords.state($0.state) }) {
                        Text(state.text).font(.subheadline).foregroundStyle(state.color)
                    } else {
                        Text(main?.line ?? String(localized: "Your ongoing conversation")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if main?.unread == true { Circle().fill(HubWorkspacePalette.accent).frame(width: 8, height: 8).accessibilityLabel("Unread") }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.chat.main")
        .listRowSeparator(.hidden)
        .contextMenu {
            Button { actions.showProject(.main) } label: { Label("Files", systemImage: "folder") }
            if let main, model.complete {
                Button { Task { await model.change(.unread(main.sessionId, !main.unread)) } } label: {
                    Label(main.unread ? "Mark as read" : "Mark as unread", systemImage: main.unread ? "envelope.open" : "envelope.badge")
                }
            }
            if let main, main.state == .working {
                Button { Task { await model.change(.stop(main.sessionId), projects: channels.snapshot) } } label: { Label("Stop", systemImage: "stop.circle") }
            }
        }
    }

    // MARK: - Archived and found

    @ViewBuilder private func putAway(_ shelf: HubThreadShelf) -> some View {
        let projects = shelf.archivedProjects, chats = shelf.archivedThreads
        if projects.isEmpty && chats.isEmpty {
            Text("Nothing is archived. Swipe a chat or a project to put it away; it stays here.")
                .font(.body).foregroundStyle(.secondary).listRowSeparator(.hidden)
        }
        if !projects.isEmpty { Section { ForEach(projects) { projectRow($0, shelf) } } header: { heading(String(localized: "Projects")) } }
        if !chats.isEmpty { Section { ForEach(chats) { threadRow($0, shelf, names: true) } } header: { heading(String(localized: "Chats")) } }
    }

    @ViewBuilder private func results(_ shelf: HubThreadShelf) -> some View {
        let hits = shelf.search(query, found: model.found)
        let projects = hits.projects.filter { ($0.archived == true) == archived || !archived }
        let chats = hits.threads.filter { $0.archived || !archived }
        if projects.isEmpty && chats.isEmpty {
            Text("Nothing found for “\(query)”.").font(.body).foregroundStyle(.secondary).listRowSeparator(.hidden)
        }
        if !projects.isEmpty { Section { ForEach(projects) { projectRow($0, shelf) } } header: { heading(String(localized: "Projects")) } }
        if !chats.isEmpty { Section { ForEach(chats) { threadRow($0, shelf, names: true) } } header: { heading(String(localized: "Chats")) } }
    }

    // MARK: - Pieces

    private func heading(_ title: String) -> some View { heading(Text(verbatim: title)) }
    private func heading(_ title: Text) -> some View {
        title.font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).textCase(nil)
            .accessibilityAddTraits(.isHeader).accessibilityHidden(!visible)
    }

    @ViewBuilder private func missing(_ error: String?) -> some View {
        if let error {
            VStack(alignment: .leading, spacing: 4) {
                Text(error).font(.body).foregroundStyle(.secondary)
                HubActionButton("Try again") { Task { await reload() } }.frame(minHeight: 44)
            }
        } else if connected {
            ProgressView().frame(maxWidth: .infinity, minHeight: 60).accessibilityLabel("Loading")
        }
    }

    private func projectRow(_ project: HubProject, _ shelf: HubThreadShelf, depth: Int = 0) -> some View {
        Button { actions.openProject(HubChannelRef(project)) } label: {
            HubProjectRow(project: project, shelf: shelf, namesParent: depth == 0, depth: depth)
        }
        .buttonStyle(.hub)
        .modifier(HubProjectOptions(project: project, actions: actions,
                                    order: shelf.topProjects.count > 1 && shelf.parent(of: project) == nil ? { channels.ordering = true } : nil,
                                    addInside: { addInside(HubChannelRef(project)) }))
    }

    private func threadRow(_ thread: HubThread, _ shelf: HubThreadShelf, names: Bool = false, underItsDay: Bool = false) -> some View {
        HubThreadRow(thread: thread, shelf: shelf, namesProject: names, underItsDay: underItsDay, match: searching ? query : "", model: model, snapshot: channels.snapshot, open: actions.openThread)
    }
}

/// Drag the projects into another order.
@MainActor
struct HubProjectOrderPage: View {
    @ObservedObject var channels: HubChannelsModel
    let pushed: Bool
    let change: (HubProjectChange) async throws -> HubProjectsSnapshot?
    @State private var order: [HubProject] = []
    @State private var failed = false
    @State private var saving = false

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if failed { Text("Could not keep this order. Check the connection and try again.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(order) { Text($0.name).lineLimit(1).frame(minHeight: 44) }
                    .onMove { from, to in
                        order.move(fromOffsets: from, toOffset: to)
                        save()
                    }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Order of projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { if !pushed { Button("Done") { channels.ordering = false } } }
            }
        }
        .onAppear { order = known }
    }

    private var known: [HubProject] {
        HubThreadShelf(threads: [], projects: channels.snapshot?.projects ?? [], mainID: nil).topProjects
    }

    /// One save at a time; the last order of quick moves is the one kept.
    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            var kept: [String] = []
            while kept != order.map(\.id) {
                let ids = order.map(\.id)
                let answer = try? await change(.order(ids))
                guard answer != nil else {
                    failed = true
                    order = known
                    break
                }
                failed = false
                kept = ids
            }
            saving = false
        }
    }
}
