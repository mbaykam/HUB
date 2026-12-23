import SwiftUI
import UIKit
import HubNative

// Projects and threads: each project, and the assistant itself (Main), is one
// ongoing conversation.
extension HubHomeView {
    static let channelSpring = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static let edgeWidth: CGFloat = 30

    /// Closes a project's info page and the panel over Home.
    func closePanel() {
        channels.info = nil
        homePanel = nil
    }

    /// From a chat, a swipe from the left edge goes back Home; on Home, a
    /// swipe to the left opens the channel list.
    func homeSwipe(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                channels.lastTouch = Date()
                let dx = value.translation.width, dy = value.translation.height
                if leavingChat { chatSwipe = max(0, dx); return }
                guard !pageOpen, abs(dx) > abs(dy) * 1.2 else { return }
                if value.startLocation.x < Self.edgeWidth && dx > 0 && selectedChat != nil {
                    hideKeyboard()
                    leavingChat = true
                    chatSwipe = dx
                }
            }
            .onEnded { value in
                let dx = value.translation.width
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
            }
    }

    /// Opens a project's conversation, or the assistant's own (Main). A known
    /// one opens at once; HUB makes it the first time.
    func openChannel(_ channel: HubChannelRef) {
        guard channels.opening == nil, let api = chatAPI() else { return }
        let known = channel.isMain ? channels.mainID : channels.snapshot?.projects.first { $0.id == channel.id }?.threadSessionId
        if let known {
            let name = channel.isMain ? HubAssistantName.current : channel.name
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: known, title: name, updatedAt: 0)))
            return
        }
        channels.opening = channel.id
        Task {
            defer { channels.opening = nil }
            do {
                let (sessionID, snapshot) = try await api.openChannelThread(channel.id)
                guard chatAPI() === api else { return }
                channels.snapshot = snapshot
                projects = snapshot.projects
                let request = HubNativeChatRequest(choice: HubConversationChoice(sessionId: sessionID, title: channel.name, updatedAt: 0))
                closePanel()
                withAnimation(Self.channelSpring) { showChat(request) }
            } catch {
                guard chatAPI() === api else { return }
                let message = String(localized: "Could not open \(channel.isMain ? HubAssistantName.current : channel.name). Check the connection, and that HUB on your PC is up to date.")
                if tab == .projects { channels.error = message } else { model.sendError = message }
            }
        }
    }

    func openOldChat(_ chat: HubConversationChoice) {
        channels.oldChats.insert(chat.sessionId)
        closePanel()
        showChat(chat)
    }

    /// Leaves the chat, back to the tab it was opened from.
    func goHome() {
        hideKeyboard()
        withAnimation(Self.channelSpring) { selectedChat = nil }
    }

    func threadContext(for sessionID: String) -> HubThreadContext? {
        let channels = self.channels
        if let channel = channels.channel(forThread: sessionID) {
            var context = HubThreadContext(channelID: channel.id, name: channel.isMain ? HubAssistantName.current : channel.name, isMain: channel.isMain)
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

    func createChannel(_ name: String, parent: HubChannelRef?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do { return try await changeProjects(.create(name: trimmed, parentID: parent?.id)) != nil }
        catch { channels.error = String(localized: "Could not make the project. Check the connection and try again."); return false }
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

    /// A project's info page, Main's quiet timer and opening on Home.
    func channelPages(_ content: AnyView) -> AnyView {
        AnyView(content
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
        knowledgeActivityOpen = false
        knowledgeAppsOpen = false
        briefingTopicsOpen = false
        notesOpen = nil
        selectedChat = nil
        tab = .home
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
