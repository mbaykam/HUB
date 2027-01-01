import SwiftUI
import HubNative

// Projects with their threads, and quick chats: the drawer that rises from
// the assistant in the bar.
extension HubHomeView {
    /// A finger starts to pull the drawer up: it begins at the projects.
    func prepareDrawer() {
        hideKeyboard()
        channels.query = ""
        channels.drawerPage = .projects
    }

    func openDrawer() {
        prepareDrawer()
        channels.drawerOpen = true
        guard model.connection == .connected else { connect(); return }
        Task { await loadProjects() }
    }

    func closeDrawer() {
        channels.drawerOpen = false
    }

    /// What rows can do, for the drawer and a project's page.
    var projectActions: HubProjectActions {
        HubProjectActions(openThread: { showChat(HubNativeChatRequest(choice: $0), keepingDrawer: channels.drawerOpen) },
                          openMain: { openChannel(.main) },
                          openProject: { openChannel($0) },
                          showProject: { channels.info = $0 },
                          ask: { openChannel($0, start: $1) },
                          newThread: { newChat(projectID: $0) },
                          edit: { projectToEdit = $0 },
                          create: { await createChannel($0, parent: $1) },
                          change: { try await changeProjects($0) },
                          remove: { projectToRemove = $0 })
    }

    var chatsDrawer: some View {
        HubDrawer(isOpen: channels.drawerOpen, motion: channels.drawer, close: closeDrawer) {
            drawerHeader
        } content: {
            HubProjectsPanel(api: chatAPI(), channels: channels, visible: channels.drawerOpen && uncovered, connected: model.connection == .connected,
                             actions: projectActions, addInside: { naming = HubChannelNaming(parent: $0) }, reload: { await loadProjects() },
                             query: $channels.query, page: $channels.drawerPage)
                .alert("Remove project?", isPresented: Binding(get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }),
                       presenting: projectToRemove) { project in
                    Button("Remove", role: .destructive) { Task { _ = try? await changeProjects(.remove(id: project.id)) } }
                    Button("Cancel", role: .cancel) {}
                } message: { project in
                    Text(HubProjectMenu.removalWords(project))
                }
        } actions: {
            // Nothing new is started from old chats or from a search.
            if channels.drawerPage != .archived, channels.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { drawerActions }
        }
    }

    var drawerHeader: some View {
        VStack(spacing: 6) {
            HStack(spacing: 20) {
                ForEach(HubDrawerPage.allCases, id: \.self) { page in
                    HubNameTab(title: page.title, selected: channels.drawerPage == page, font: .title3) {
                        hideKeyboard()
                        channels.query = ""
                        channels.drawerPage = page
                    }
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("hub.projects.page.\(page.rawValue)")
                }
                Spacer(minLength: 0)
                if channels.drawerPage == .projects {
                    Button { naming = HubChannelNaming(parent: nil) } label: { HubRoundIcon(systemName: "plus") }
                        .buttonStyle(.hub)
                        .disabled(model.connection != .connected)
                        .accessibilityLabel("New project")
                        .accessibilityIdentifier("hub.projects.new")
                }
            }
            .frame(minHeight: 44)
            // Three names and a button on one line: beyond this size they no longer fit.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            TextField("Search projects and chats", text: $channels.query, prompt: Text.hint("Search projects and chats"))
                .submitLabel(.search)
                .disableAutocorrection(true)
                .accessibilityIdentifier("hub.projects.search")
                .hubSearchField(clearing: $channels.query)
            connectionRow(for: .chats)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// Ways to start something new, next to the thumb.
    var drawerActions: some View {
        HStack(spacing: 8) {
            Button { closeDrawer(); voice() } label: { HubDrawerAction(title: "Talk", icon: "waveform") }
                .accessibilityIdentifier("hub.drawer.talk")
            Button { closeDrawer(); voiceControl(.camera) } label: { HubDrawerAction(title: "Camera", icon: "camera") }
                .accessibilityIdentifier("hub.drawer.camera")
            Button { newChat() } label: { HubDrawerAction(title: "New chat", icon: "square.and.pencil") }
                .accessibilityIdentifier("hub.drawer.newChat")
            Menu {
                startChatAction("Photos", icon: "photo", action: .photos)
                startChatAction("Files", icon: "paperclip", action: .files)
                startChatAction("Research", icon: "magnifyingglass", action: .research)
            } label: { HubDrawerAction(title: "More", icon: "ellipsis") }
        }
        .buttonStyle(HubTilePress())
        .disabled(model.connection != .connected)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
