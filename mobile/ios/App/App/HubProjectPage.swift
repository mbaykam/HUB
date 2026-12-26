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
    let actions: HubProjectActions
    let pushed: Bool
    let connected: Bool
    @State private var naming: HubChannelNaming?
    @State private var visible = false
    @State private var removing = false
    @State private var allDone = false
    @Environment(\.dismiss) private var dismiss

    private static let doneShown = 4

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
                header.listRowBackground(Color.clear).listRowSeparator(.hidden)
                self.tasks(tasks, shelf)
                results
                rest(shelf)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    HubThreadNotices(model: model)
                    askBar
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await work.load(api, channel.id) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed { Button("Done") { channels.info = nil } }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let project {
                        Menu {
                            HubProjectMenu(project: project, actions: actions, newThread: true, remove: { removing = true },
                                           addInside: depth < 2 ? { naming = HubChannelNaming(parent: channel) } : nil)
                        } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("Project options")
                            .accessibilityIdentifier("hub.project.options")
                    }
                }
            }
        }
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
    }

    private struct Load: Equatable { let on: Bool; let working: Int }

    // MARK: - Top

    private var header: some View {
        VStack(spacing: 10) {
            HubProjectIcon(id: channel.id, size: 72)
            Text(name).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            if let about, !about.isEmpty {
                Text(about).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// The first real line of the note, or of the instructions.
    private var about: String? {
        [project?.note, project?.instructions].compactMap { text in
            text?.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") }
        }.first
    }

    // MARK: - Tasks

    @ViewBuilder private func tasks(_ tasks: [HubThread], _ shelf: HubThreadShelf) -> some View {
        let waiting = tasks.filter { $0.state == .waiting || $0.state == .failed }
        let working = tasks.filter { $0.state == .working }, done = tasks.filter { $0.state == .idle }
        if model.threads == nil {
            Section {
                if model.failed || !connected {
                    Text("Could not load the tasks. They show up when your PC is reachable.").foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Loading tasks")
                }
            }
        } else if tasks.isEmpty {
            Section {
                Text("Nothing here yet. Ask for something in the chat: bigger work gets its own thread, and you follow it here.")
                    .foregroundStyle(.secondary)
            } header: { Text("Tasks") }
        }
        if !waiting.isEmpty { Section { rows(waiting, shelf) } header: { Text("Needs you · \(waiting.count)") } }
        if !working.isEmpty { Section { rows(working, shelf) } header: { Text("Working · \(working.count)") } }
        if !done.isEmpty {
            Section {
                rows(allDone ? done : Array(done.prefix(Self.doneShown)), shelf)
                if done.count > Self.doneShown {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { allDone.toggle() } } label: {
                        Text(allDone ? "Show fewer" : "Show all \(done.count)").font(.subheadline.weight(.medium))
                            .foregroundStyle(HubWorkspacePalette.accent).frame(minHeight: 36)
                    }
                    .accessibilityIdentifier("hub.project.allDone")
                }
            } header: { Text("Done · \(done.count)") }
        }
    }

    private func rows(_ threads: [HubThread], _ shelf: HubThreadShelf) -> some View {
        ForEach(threads) { row($0, shelf) }
    }

    private func row(_ thread: HubThread, _ shelf: HubThreadShelf) -> some View {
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
                HStack {
                    Text("Made here")
                    Spacer()
                    if made.count > 2 {
                        NavigationLink { HubProjectAllPage(api: api, projectID: channel.id, kind: .made) } label: {
                            Text("See all \(made.count)").font(.subheadline.weight(.medium)).foregroundStyle(HubWorkspacePalette.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("hub.project.made.all")
                    }
                }
            }
        }
        if let found = known?.found, !found.isEmpty {
            Section {
                ForEach(found.prefix(3)) { HubFoundRow(found: $0) }
                all(.found, found.count, over: 3)
            } header: { Text("Found online") }
        }
    }

    @ViewBuilder private func all(_ kind: HubProjectAllPage.Kind, _ count: Int, over shown: Int) -> some View {
        if count > shown {
            NavigationLink { HubProjectAllPage(api: api, projectID: channel.id, kind: kind) } label: {
                Text("See all \(count)").font(.subheadline.weight(.medium)).frame(minHeight: 36)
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
        HStack(spacing: 8) {
            Button { actions.ask(channel, .type) } label: {
                Text("Ask about \(name)").foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, 18)
                    .contentShape(Capsule())
            }
            .hubGlass(Capsule(), interactive: true)
            .accessibilityIdentifier("hub.project.ask")
            Button { actions.ask(channel, .talk) } label: {
                Image(systemName: "waveform").font(.body.weight(.semibold)).frame(width: 48, height: 48).contentShape(Circle())
            }
            .hubGlass(Circle(), interactive: true)
            .accessibilityLabel("Talk about \(name)")
            .accessibilityIdentifier("hub.project.talk")
        }
        .buttonStyle(.hub)
        .disabled(!connected)
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 8)
        // The page fades out under the bar, so its words never mix with it.
        .background {
            LinearGradient(colors: [Color(uiColor: HubWorkspacePalette.background).opacity(0),
                                    Color(uiColor: HubWorkspacePalette.background).opacity(0.94)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    private func remove(_ project: HubProject) {
        Task {
            if (try? await actions.change(.remove(id: project.id))) != nil { dismiss() }
            else { model.notice = String(localized: "That did not work. Check the connection and try again.") }
        }
    }
}
