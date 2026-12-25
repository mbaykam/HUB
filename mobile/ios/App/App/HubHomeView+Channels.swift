import SwiftUI
import UIKit
import HubNative

// Projects with their threads, and the ongoing conversation (Main).
extension HubHomeView {
    static let channelSpring = Animation.spring(response: 0.42, dampingFraction: 0.9)

    /// Closes a project's page, the projects drawer and the panel over Home.
    /// The drawer can stay under a chat opened from it, so Back leads there.
    func closePanel(keepingDrawer: Bool = false) {
        channels.info = nil
        channels.ordering = false
        if !keepingDrawer { channels.drawerOpen = false }
        homePanel = nil
    }

    /// Opens a project's page, or the ongoing conversation (Main). A known
    /// conversation opens at once; HUB makes it the first time.
    func openChannel(_ channel: HubChannelRef) {
        guard channel.isMain else { channels.info = channel; return }
        guard channels.opening == nil, let api = chatAPI() else { return }
        if let known = channels.mainID {
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: known, title: HubAssistantName.current, updatedAt: 0)),
                     keepingDrawer: channels.drawerOpen)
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
                withAnimation(Self.channelSpring) { showChat(request, keepingDrawer: channels.drawerOpen) }
            } catch {
                guard chatAPI() === api else { return }
                let message = String(localized: "Could not open the conversation. Check the connection, and that HUB on your PC is up to date.")
                if channels.drawerOpen { HubThreadsModel.shared.notice = message } else { model.sendError = message }
            }
        }
    }

    /// Leaves the chat, back to the tab or the drawer it was opened from.
    func goHome() {
        hideKeyboard()
        withAnimation(Self.channelSpring) { selectedChat = nil }
    }

    func threadContext(for sessionID: String) -> HubThreadContext? {
        let channels = self.channels
        guard let channel = channels.channel(for: sessionID) else { return nil }
        var context = HubThreadContext(channelID: channel.id, name: channel.isMain ? HubAssistantName.current : channel.name, isMain: channel.isMain)
        let info: () -> Void = { channels.info = channel }
        context.info = info
        return context
    }

    func createChannel(_ name: String, parent: HubChannelRef?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do { return try await changeProjects(.create(name: trimmed, parentID: parent?.id)) != nil }
        catch { HubThreadsModel.shared.notice = String(localized: "Could not make the project. Check the connection and try again."); return false }
    }

    func channelInfo(_ channel: HubChannelRef, pushed: Bool) -> some View {
        Group {
            if let api = chatAPI() {
                if channel.isMain {
                    HubNavigation(pushed: pushed) { HubProjectFilesPage(channel: channel, api: api, channels: channels) }
                } else {
                    HubProjectPage(channel: channel, api: api, channels: channels, actions: projectActions, pushed: pushed,
                                   connected: model.connection == .connected)
                }
            }
        }
    }

    /// A project's page, the order of projects and the place to come back to.
    func channelPages(_ content: AnyView) -> AnyView {
        AnyView(content
            .hubPage(item: $channels.info) { channel, pushed in channelInfo(channel, pushed: pushed) }
            .hubPage(isPresented: $channels.ordering) { pushed in
                HubProjectOrderPage(channels: channels, pushed: pushed) { try await changeProjects($0) }
            }
            .onChange(of: model.mainThreadID) { id in if let id { channels.mainThreadID = id } }
            // Coming back shows what was open. iOS may end the app meanwhile,
            // so the place is also written down.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in rememberPlace() })
    }

    func returnToHome() {
        hideKeyboard()
        closePanel()
        knowledgeOpen = false
        tasksOpen = false
        usageOpen = false
        settingsOpen = false
        knowledgeActivityOpen = false
        closePlan()
        briefingTopicsOpen = false
        noteOpen = nil
        selectedChat = nil
        tab = .home
    }
}
