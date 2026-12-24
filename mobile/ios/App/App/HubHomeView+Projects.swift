import SwiftUI
import HubNative

// Projects with their ongoing threads, and one-off chats: the drawer that
// rises from the assistant in the bar.
extension HubHomeView {
    /// A chat being renamed from its long-press menu.
    struct ChatRename: Identifiable {
        let chat: HubConversationChoice
        var id: String { chat.sessionId }
    }

    func openDrawer() {
        hideKeyboard()
        withAnimation(Self.channelSpring) { channels.drawerOpen = true }
        guard model.connection == .connected else { return }
        connect()
        Task { await loadProjects() }
    }

    func closeDrawer() {
        withAnimation(Self.channelSpring) { channels.drawerOpen = false }
    }

    var chatsDrawer: some View {
        HubDrawer(isOpen: channels.drawerOpen, close: closeDrawer) {
            HStack {
                Text("Projects").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { naming = HubChannelNaming(parent: nil) } label: { HubRoundIcon(systemName: "plus") }
                    .buttonStyle(.plain)
                    .disabled(model.connection != .connected)
                    .accessibilityLabel("New project")
                    .accessibilityIdentifier("hub.projects.new")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        } content: {
            projectsAndChats
        } actions: {
            drawerActions
        }
    }

    /// Ways to start something new, next to the thumb.
    var drawerActions: some View {
        HStack(spacing: 8) {
            Button { closeDrawer(); voice() } label: { HubDrawerAction(title: "Talk", icon: "waveform") }
                .accessibilityIdentifier("hub.drawer.talk")
            Button { closeDrawer(); voiceControl(.camera) } label: { HubDrawerAction(title: "Camera", icon: "camera") }
                .accessibilityIdentifier("hub.drawer.camera")
            Button { Task { await newChat() } } label: { HubDrawerAction(title: "New chat", icon: "square.and.pencil") }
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

    var projectsAndChats: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                connectionRow
                projectGrid
                chatList
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .erased()
        }
        .refreshable { await loadProjects() }
        .alert("Remove project?", isPresented: Binding(get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }),
               presenting: projectToRemove) { project in
            Button("Remove", role: .destructive) { Task { _ = try? await changeProjects(.remove(id: project.id)) } }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("\(project.name) leaves the list. Projects inside it move up a level, and its folder, files and note stay on your PC.")
        }
        .alert("Rename chat", isPresented: Binding(get: { chatToRename != nil }, set: { if !$0 { chatToRename = nil } }),
               presenting: chatToRename) { rename in
            TextField("Name", text: $chatName)
            Button("Save") { Task { await renameChat(rename.chat, to: chatName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder var projectGrid: some View {
        if let tree = channels.snapshot?.channelTree {
            if tree.isEmpty {
                Text("Make a project for each part of your life or work. Each one keeps its own conversation, files and notes.")
                    .font(.body).foregroundStyle(.secondary)
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: textSize.isAccessibilitySize ? 1 : 2)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(tree) { node in projectTile(node.channel) }
            }
        } else if channels.error == nil, model.connection == .connected {
            ProgressView().frame(maxWidth: .infinity, minHeight: 80).accessibilityLabel("Loading projects")
        }
        if let error = channels.error {
            VStack(alignment: .leading, spacing: 4) {
                Text(error).font(.subheadline).foregroundStyle(.secondary)
                Button("Try again") { channels.error = nil; Task { await loadProjects() } }.frame(minHeight: 44)
            }
        }
    }

    /// Where a project sits, or what its note is about.
    func projectDetail(_ project: HubProject) -> String {
        let all = channels.snapshot?.projects ?? []
        if let parent = project.parentId, let name = all.first(where: { $0.id == parent })?.name { return String(localized: "In \(name)") }
        let inside = all.filter { $0.parentId == project.id }.map(\.name)
        if !inside.isEmpty { return inside.joined(separator: ", ") }
        let line = project.note.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") }
        return line ?? ""
    }

    func projectTile(_ project: HubProject) -> some View {
        let channel = HubChannelRef(project)
        let tints = [HubTint.teal, HubTint.lilac, HubTint.blue, HubTint.warm]
        // The same project always keeps its colour.
        let tint = tints[project.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % tints.count]
        return Button { openChannel(channel) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(project.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if channels.opening == project.id { ProgressView() }
                }
                Spacer(minLength: 0)
                let detail = projectDetail(project)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .hubTile(tint)
        }
        .buttonStyle(HubTilePress())
        .disabled(channels.opening != nil || !canOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.channel.\(project.id)")
        .contextMenu {
            Button { Task { await newChat(projectID: project.id) } } label: { Label("New chat here", systemImage: "square.and.pencil") }
            Button { channels.info = channel } label: { Label("Files and chats", systemImage: "folder") }
            Button { projectToEdit = project } label: { Label("Name, instructions and note", systemImage: "pencil") }
            Button { naming = HubChannelNaming(parent: channel) } label: { Label("New project inside", systemImage: "plus") }
            Divider()
            HubDeleteAction(title: "Remove project") { projectToRemove = project }
        }
    }

    // MARK: - Chats

    /// Chats that are not a project's (or the assistant's) ongoing conversation, pinned ones first.
    var looseChats: [HubConversationChoice] {
        let threads = channels.snapshot?.threadSessionIDs ?? []
        let recent = model.conversations ?? [], known = Set(recent.map(\.sessionId))
        let all = (recent + olderPinned.filter { !known.contains($0.sessionId) && pinnedChats.contains($0.sessionId) })
            .filter { !threads.contains($0.sessionId) && $0.sessionId != channels.mainID && !archivedChats.contains($0.sessionId) }
        return HubConversationAPI.pinnedFirst(all, pinned: pinnedChats)
    }

    @ViewBuilder var chatList: some View {
        let chats = looseChats
        VStack(alignment: .leading, spacing: 4) {
            Text("Chats").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.top, 4)
            if let chatNotice { Text(chatNotice).font(.footnote).foregroundStyle(.secondary) }
            if chats.isEmpty, model.conversations != nil {
                Text("One-off chats show up here.").font(.body).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(chats.enumerated()), id: \.element.sessionId) { index, chat in
                    if index > 0 { Divider() }
                    chatRow(chat)
                }
            }
            Button { channels.info = .main } label: {
                Text("Older chats and files").font(.body).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(accent)
            .disabled(model.connection != .connected)
            .accessibilityIdentifier("hub.projects.older")
        }
    }

    func chatRow(_ chat: HubConversationChoice) -> some View {
        Button { showChat(chat) } label: {
            HStack(spacing: 10) {
                if pinnedChats.contains(chat.sessionId) {
                    Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Pinned")
                }
                Text(chat.title.isEmpty ? String(localized: "New chat") : chat.title).font(.body).lineLimit(1)
                Spacer(minLength: 8)
                if chat.updatedAt > 0 { Text(HubChannelInfoView.time(chat.updatedAt)).font(.subheadline).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
        .accessibilityIdentifier("hub.chat.\(chat.sessionId)")
        .contextMenu {
            pinAction(chat)
            Button { chatName = chat.title; chatToRename = ChatRename(chat: chat) } label: { Label("Rename", systemImage: "pencil") }
            if let projects = channels.snapshot?.projects, !projects.isEmpty {
                Menu {
                    ForEach(projects) { project in
                        Button(project.name) { Task { await fileChat(chat, in: project) } }
                    }
                } label: { Label("Put in a project", systemImage: "folder") }
            }
            Divider()
            Button { Task { await archiveChat(chat) } } label: { Label("Archive", systemImage: "archivebox") }
        }
    }

    func renameChat(_ chat: HubConversationChoice, to name: String) async {
        guard let api = chatAPI(), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            updateChatTitle(chat.sessionId, name: try await api.renameChat(sessionID: chat.sessionId, title: name))
            chatNotice = nil
        } catch { chatNotice = String(localized: "Could not rename the chat. Try again when connected.") }
    }

    func fileChat(_ chat: HubConversationChoice, in project: HubProject) async {
        do {
            _ = try await changeProjects(.add(id: project.id, sessionID: chat.sessionId))
            chatNotice = String(localized: "“\(chat.title)” is now in \(project.name).")
        } catch { chatNotice = String(localized: "Could not move the chat. Try again when connected.") }
    }

    func archiveChat(_ chat: HubConversationChoice) async {
        guard let api = chatAPI() else { return }
        do {
            _ = try await api.archiveWorkspaceSession(chat.sessionId)
            withAnimation { _ = archivedChats.insert(chat.sessionId) }
            chatNotice = nil
        } catch { chatNotice = String(localized: "Could not archive the chat. Try again when connected.") }
    }
}
