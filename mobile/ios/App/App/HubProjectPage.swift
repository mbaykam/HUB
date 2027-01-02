import SwiftUI
import HubNative

/// Everything about a project, behind its name in the main chat: its tasks by
/// how they stand, what was made and found, its files and instructions.
@MainActor
struct HubProjectPage: View {
    let channel: HubChannelRef
    let api: HubConversationAPI
    @ObservedObject var channels: HubChannelsModel
    @ObservedObject var model = HubThreadsModel.shared
    @ObservedObject private var work = HubProjectWorkModel.shared
    @ObservedObject private var schedule = HubScheduleModel.shared
    let actions: HubProjectActions
    let pushed: Bool
    let connected: Bool
    @State private var naming: HubChannelNaming?
    @State private var visible = false
    @State private var removing = false
    @State private var query = ""
    @State private var starting = false
    @Environment(\.dismiss) private var dismiss

    private var project: HubProject? { channels.snapshot?.projects.first { $0.id == channel.id } }
    private var shelf: HubThreadShelf {
        HubThreadShelf(threads: model.threads ?? [], projects: channels.snapshot?.projects ?? [], mainID: channels.mainID)
    }
    private var depth: Int { channels.snapshot?.channelTree.first { $0.channel.id == channel.id }?.depth ?? 0 }
    private var name: String { project?.name ?? channel.name }

    var body: some View {
        let shelf = self.shelf, tasks = project.map { shelf.work(in: $0) } ?? shelf.threads(in: channel.id)
        HubNavigation(pushed: pushed) {
            HubList {
                // While searching, the keyboard leaves room for the results only without it.
                if !searching { header.listRowBackground(Color.clear).listRowSeparator(.hidden) }
                top
                HubProjectTaskList(api: api, projectID: channel.id, tasks: HubProjectTasks(tasks).matching(query), loaded: model.threads != nil,
                                   reachable: connected && !model.failed, searching: searching) { row($0, shelf) }
                if !searching {
                    results
                    rest(shelf)
                }
            }
            // The page fades out above the bar, so its words never mix with it.
            .hubFadesAtBottom(under: true)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    HubThreadNotices(model: model)
                    askBar
                }
            }
            // The light at the bottom stays, also behind the bar.
            .hubBackdrop()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await work.load(api, channel.id) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed { Button("Done") { channels.info = nil } }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let project {
                        NavigationLink { HubProjectSettingsView(project: project, pushed: true, save: actions.change) } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edit name, instructions and note")
                            .accessibilityIdentifier("hub.project.edit")
                        Menu {
                            HubProjectMenu(project: project, actions: actions, remove: { removing = true },
                                           addInside: depth < 2 ? { naming = HubChannelNaming(parent: channel) } : nil)
                        } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("Project options")
                            .accessibilityIdentifier("hub.project.options")
                    }
                }
            }
        }
        .sheet(isPresented: $starting) { HubNewThreadSheet(api: api, projectID: channel.id, projectName: name) }
        .hubChannelNaming($naming, create: actions.create)
        .alert("Remove project?", isPresented: $removing, presenting: project) { project in
            Button("Remove", role: .destructive) { remove(project) }
            Button("Cancel", role: .cancel) {}
        } message: { project in Text(HubProjectMenu.removalWords(project)) }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: visible && connected) {
            guard visible, connected else { return }
            await model.follow(api) { channels.snapshot }
        }
        // Read again when a thread finishes: that is when something new is there.
        .task(id: Load(on: visible && connected, working: tasks.filter { $0.state == .working }.count)) {
            guard visible, connected else { return }
            await work.load(api, channel.id)
        }
        .task(id: visible && connected) {
            guard visible, connected else { return }
            schedule.use(api)
            await schedule.load()
        }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private struct Load: Equatable { let on: Bool; let working: Int }

    // MARK: - Top

    private var header: some View {
        VStack(spacing: 10) {
            HubProjectIcon(id: channel.id, name: name, size: 72)
            Text(name).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            if let about, !about.isEmpty {
                Text(about).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// Search and the two things done here most.
    @ViewBuilder private var top: some View {
        Section {
            VStack(spacing: 12) {
                TextField("Search threads", text: $query, prompt: Text.hint("Search threads"))
                    .submitLabel(.search)
                    .disableAutocorrection(true)
                    .accessibilityIdentifier("hub.project.search")
                    .hubSearchField(clearing: $query)
                if !searching {
                    Button { starting = true } label: {
                        Label("New thread", systemImage: "plus").font(.body.weight(.medium)).foregroundStyle(HubWorkspacePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(HubWorkspacePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.hub)
                    .disabled(!connected)
                    .accessibilityIdentifier("hub.project.newThread")
                }
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
    }

    /// The first real line of the note, or of the instructions.
    private var about: String? {
        [project?.note, project?.instructions].compactMap { text in
            text?.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") }
        }.first
    }

    // MARK: - Tasks

    private func row(_ thread: HubThread, _ shelf: HubThreadShelf) -> HubThreadRow {
        HubThreadRow(thread: thread, shelf: shelf, status: true, model: model, snapshot: channels.snapshot, open: actions.openThread)
    }

    // MARK: - Made and found

    @ViewBuilder private var results: some View {
        let known = work.work[channel.id]
        if let made = known?.made, !made.isEmpty {
            Section {
                HubMadeStrip(api: api, projectID: channel.id, made: made)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            } header: {
                heading("Made here", all: .made, made.count, over: 2)
            }
        }
        if let found = known?.found, !found.isEmpty {
            Section {
                ForEach(found.prefix(3)) { HubFoundRow(found: $0) }
            } header: { heading("Found online", all: .found, found.count, over: 3) }
        }
    }

    private func heading(_ title: LocalizedStringKey, all kind: HubProjectAllPage.Kind, _ count: Int, over shown: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            if count > shown {
                NavigationLink { HubProjectAllPage(api: api, projectID: channel.id, kind: kind) } label: {
                    Text("See all \(count)").font(.subheadline.weight(.medium)).foregroundStyle(HubWorkspacePalette.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier(kind == .made ? "hub.project.made.all" : "hub.project.found.all")
            }
        }
    }

    // MARK: - The rest

    @ViewBuilder private func rest(_ shelf: HubThreadShelf) -> some View {
        let inner = shelf.inner(of: channel.id)
        if !inner.isEmpty {
            Section("Projects inside") {
                ForEach(inner) { sub in
                    Button { actions.openProject(HubChannelRef(sub)) } label: { HubProjectRow(project: sub, shelf: shelf) }
                        .buttonStyle(.hub)
                        .modifier(HubProjectOptions(project: sub, actions: actions, full: false))
                }
            }
        }
        Section {
            NavigationLink { HubProjectFilesPage(channel: channel, api: api, channels: channels) } label: {
                HStack {
                    Label("Files", systemImage: "folder")
                    Spacer()
                    if let count = work.work[channel.id]?.files, count > 0 { Text("\(count)").foregroundStyle(.secondary) }
                }
                .frame(minHeight: 44)
            }
            if let project {
                NavigationLink {
                    HubProjectSettingsView(project: project, pushed: true, save: actions.change)
                } label: {
                    Label("Instructions and note", systemImage: "text.alignleft").frame(minHeight: 44)
                }
            }
            NavigationLink { HubSkillsView(api: api, pushed: true) } label: { Label("Skills", systemImage: "wand.and.stars").frame(minHeight: 44) }
            let jobs = HubProjectJobsPage.jobs(schedule.value, in: Set((model.threads ?? []).filter { $0.projectId == channel.id }.map(\.sessionId)))
            if !jobs.isEmpty {
                NavigationLink { HubProjectJobsPage(jobs: jobs, openChat: actions.openThread) } label: {
                    HStack {
                        Label("Scheduled jobs", systemImage: "clock")
                        Spacer()
                        Text("\(jobs.count)").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("hub.project.jobs")
            }
            if !shelf.threads(in: channel.id, archived: true).isEmpty {
                NavigationLink {
                    HubList { ForEach(self.shelf.threads(in: channel.id, archived: true)) { row($0, self.shelf) } }
                        .navigationTitle("Archived")
                        .navigationBarTitleDisplayMode(.inline)
                } label: { Label("Archived", systemImage: "archivebox").frame(minHeight: 44) }
            }
        }
    }

    /// Back to the main chat, ready to type or to talk.
    private var askBar: some View {
        HStack(spacing: 0) {
            Button { actions.ask(channel, .type) } label: {
                Text("Ask about \(name)").foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.leading, 18)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.project.ask")
            Button { actions.ask(channel, .talk) } label: { HubRoundFace(systemName: "waveform").padding(.trailing, 3) }
            .accessibilityLabel("Talk about \(name)")
            .accessibilityIdentifier("hub.project.talk")
        }
        .buttonStyle(.hub)
        .hubGlass(Capsule())
        .disabled(!connected)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func remove(_ project: HubProject) {
        Task {
            if (try? await actions.change(.remove(id: project.id))) != nil { dismiss() }
            else { model.notice = String(localized: "That did not work. Check the connection and try again.") }
        }
    }
}
