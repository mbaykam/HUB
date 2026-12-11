import SwiftUI
import UIKit
import HubNative

// Channels and threads: a swipe to the left from Home opens the channel list;
// each channel (Main included) is one ongoing thread. Pulling down past
// Home's top shows Main's conversation, and Home folds into one line above it.
extension HubHomeView {
    static let channelSpring = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static let edgeWidth: CGFloat = 30

    /// Closes the channel pages (the list and a channel's info).
    func closePanel() {
        channels.listInfo = nil
        channels.info = nil
        channels.listOpen = false
    }

    func openChannelList() {
        hideKeyboard()
        Task { await loadProjects() }
        channels.listOpen = true
    }

    /// From a chat, a swipe from the left edge goes back Home; on Home, a
    /// swipe to the left opens the channel list.
    func homeSwipe(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                channels.lastTouch = Date()
                let dx = value.translation.width, dy = value.translation.height
                if leavingChat { chatSwipe = max(0, dx); return }
                guard !pageOpen, !graphMode, abs(dx) > abs(dy) * 1.2 else { return }
                if value.startLocation.x < Self.edgeWidth && dx > 0 && selectedChat != nil {
                    hideKeyboard()
                    leavingChat = true
                    chatSwipe = dx
                }
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                let predicted = value.predictedEndTranslation.width
                if leavingChat {
                    leavingChat = false
                    if max(dx, predicted) > size.width * 0.35 {
                        withAnimation(.easeOut(duration: 0.2)) { chatSwipe = size.width }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            selectedChat = nil
                            chatSwipe = 0
                        }
                    } else {
                        withAnimation(Self.channelSpring) { chatSwipe = 0 }
                    }
                    return
                }
                // Home only, and a clearly sideways swipe that started on the
                // right half (the week strip scrolls sideways on its own).
                guard selectedChat == nil, !pageOpen, !graphMode, value.startLocation.x > size.width * 0.45,
                      min(dx, predicted) < -70, abs(dx) > abs(dy) * 1.5 else { return }
                // Open once the swipe has fully ended, so the touch that made it
                // is not still held by Home when the list slides in.
                DispatchQueue.main.async { openChannelList() }
            }
    }

    /// Opens a channel's thread; HUB makes it the first time.
    func openChannel(_ channel: HubChannelRef, fromTop: Bool = false) {
        guard channels.opening == nil, let api = chatAPI() else { return }
        channels.opening = channel.id
        Task {
            defer { channels.opening = nil }
            do {
                let (sessionID, snapshot) = try await api.openChannelThread(channel.id)
                guard chatAPI() === api else { return }
                channels.snapshot = snapshot
                projects = snapshot.projects
                channels.mainFromTop = fromTop && channel.isMain
                let request = HubNativeChatRequest(choice: HubConversationChoice(sessionId: sessionID, title: channel.name, updatedAt: 0))
                closePanel()
                withAnimation(Self.channelSpring) { showChat(request) }
            } catch {
                guard chatAPI() === api else { return }
                let message = String(localized: "Could not open \(channel.name). Check the connection, and that HUB on your PC is up to date.")
                if channels.listOpen { channels.error = message } else { model.sendError = message }
            }
        }
    }

    func openOldChat(_ chat: HubConversationChoice) {
        channels.oldChats.insert(chat.sessionId)
        closePanel()
        showChat(chat)
    }

    /// Back to Home from Main's thread: Home opens up again below it.
    func goHome() {
        hideKeyboard()
        withAnimation(Self.channelSpring) { selectedChat = nil }
    }

    func threadContext(for sessionID: String) -> HubThreadContext? {
        let channels = self.channels
        if let channel = channels.channel(forThread: sessionID) {
            var context = HubThreadContext(channelID: channel.id, name: channel.name, isMain: channel.isMain)
            if channel.isMain {
                context.strip = homeStrip
                let home: () -> Void = { self.goHome() }
                context.home = home
            }
            let info: () -> Void = { channels.info = channel }
            context.info = info
            return context
        }
        guard channels.oldChats.contains(sessionID) else { return nil }
        let channel = channels.channel(forOldChat: sessionID)
        var context = HubThreadContext(channelID: channel.id, name: channel.name, isMain: false)
        context.readOnly = true
        let info: () -> Void = { channels.info = channel }
        let openThread: () -> Void = { self.openChannel(channel) }
        context.info = info
        context.openThread = openThread
        return context
    }

    /// Home folded into one line: the next event today and the to-dos left.
    var homeStrip: String {
        guard let planner = model.planner else { return String(localized: "Home") }
        let now = Date()
        let next = planner.items
            .filter { !$0.deleted && $0.state == "open" && $0.kind == "event" && $0.occurs(on: now) }
            .compactMap { item in HubPlannerDraft.parseInstant(item.start).map { (item, $0) } }
            .filter { $0.1 > now }
            .min { $0.1 < $1.1 }
        let todos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near" }.count
        let event = next.map { "\($0.1.formatted(date: .omitted, time: .shortened)) \($0.0.title)" } ?? String(localized: "Nothing else today")
        return todos == 0 ? event : event + " · " + String(localized: "\(todos) to-dos")
    }

    /// Pulling down past Home's top shows Main's conversation above it.
    func homePulled(_ offset: CGFloat?) {
        guard let offset, offset > HubChannelsModel.pullToThread, selectedChat == nil, !pageOpen, !graphMode,
              channels.opening == nil, model.connection == .connected else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        openChannel(.main, fromTop: true)
    }

    func createChannel(_ name: String, parent: HubChannelRef?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do { return try await changeProjects(.create(name: trimmed, parentID: parent?.id)) != nil }
        catch { channels.error = String(localized: "Could not make the channel. Check the connection and try again."); return false }
    }

    func channelInfo(_ channel: HubChannelRef, pushed: Bool) -> some View {
        Group {
            if let api = chatAPI() {
                HubChannelInfoView(channel: channel, api: api, channels: channels, pushed: pushed,
                                   open: { openChannel($0) }, openOldChat: openOldChat,
                                   save: { try await changeProjects($0) },
                                   create: { await createChannel($0, parent: $1) })
            }
        }
    }

    /// The channel pages, Main's quiet timer and opening on Home.
    func channelPages(_ content: AnyView) -> AnyView {
        AnyView(content
            .hubPage(isPresented: $channels.listOpen) { pushed in
                HubChannelsView(channels: channels, pushed: pushed, open: { openChannel($0) }, reload: loadProjects,
                                create: { await createChannel($0, parent: $1) },
                                remove: { project in _ = try? await changeProjects(.remove(id: project.id)) },
                                info: { channelInfo($0, pushed: true) })
            }
            .hubPage(item: $channels.info) { channel, pushed in channelInfo(channel, pushed: pushed) }
            .onChange(of: model.mainThreadID) { id in if let id { channels.mainThreadID = id } }
            .task(id: selectedChat?.request.choice.sessionId) { await waitForQuietMain() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                channels.backgroundedAt = Date()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Coming back to the app always lands on Home. Unsent text
                // stays in its channel's message box.
                guard channels.backgroundedAt != nil, model.voiceCall == nil else { return }
                channels.backgroundedAt = nil
                returnToHome()
            })
    }

    struct KnowledgeAppsRequest: Equatable {
        let connected: Bool
        let notes: Int
    }

    func returnToHome() {
        hideKeyboard()
        closePanel()
        knowledgeOpen = false
        tasksOpen = false
        usageOpen = false
        settingsOpen = false
        plannerOpen = false
        knowledgeActivityOpen = false
        knowledgeAppsOpen = false
        briefingTopicsOpen = false
        notesOpen = nil
        selectedChat = nil
        graphMode = false
    }

    /// After a chat in Main, Home opens up again once nothing has happened
    /// for a while: no touch, no reply running and nothing left unsent.
    func waitForQuietMain() async {
        guard let id = selectedChat?.request.choice.sessionId, id == channels.mainID else { return }
        channels.lastTouch = Date()
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            guard selectedChat?.request.choice.sessionId == id else { return }
            if model.work?.byId[id]?.running == true || pageOpen || !HubChatDrafts.load(id).isEmpty {
                channels.lastTouch = Date()
                continue
            }
            if Date().timeIntervalSince(channels.lastTouch) >= HubChannelsModel.quietBeforeHome {
                goHome()
                return
            }
        }
    }
}
