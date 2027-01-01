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
        channels.needsOpen = false
        if !keepingDrawer { channels.drawerOpen = false }
        homePanel = nil
    }

    /// Opens the main chat of a project, or the ongoing conversation (Main).
    /// A known one opens at once; HUB makes it the first time.
    func openChannel(_ channel: HubChannelRef, start: HubLeadStart? = nil) {
        guard channels.opening == nil, let api = chatAPI() else { return }
        func show(_ id: String) {
            let name = channel.isMain ? HubAssistantName.current : channel.name
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: id, title: name, updatedAt: 0),
                                          composerAction: start == .type ? .type : nil), keepingDrawer: channels.drawerOpen)
            if start == .talk { voiceInChat(id, nil) }
        }
        if let known = channel.isMain ? channels.mainID : channels.leadID(of: channel.id) { show(known); return }
        channels.opening = channel.id
        Task {
            defer { channels.opening = nil }
            do {
                let (sessionID, snapshot) = try await api.openChannelThread(channel.id)
                guard chatAPI() === api else { return }
                channels.snapshot = snapshot
                projects = snapshot.projects
                withAnimation(Self.channelSpring) { show(sessionID) }
            } catch {
                guard chatAPI() === api else { return }
                let message = String(localized: "Could not open the conversation. Check the connection, and that HUB on your PC is up to date.")
                if channels.drawerOpen { HubThreadsModel.shared.notice = message } else { model.sendError = message }
            }
        }
    }

    /// Leaves the chat: from a thread to the main chat of its project, else to
    /// the tab or the drawer it was opened from.
    func goHome() {
        hideKeyboard()
        if let lead = channels.behind {
            channels.behind = nil
            showChat(HubNativeChatRequest(choice: lead), keepingDrawer: channels.drawerOpen)
            return
        }
        withAnimation(Self.channelSpring) { selectedChat = nil }
    }

    func threadContext(for sessionID: String) -> HubThreadContext? {
        let channels = self.channels
        guard let channel = channels.channel(for: sessionID) else { return nil }
        var context = HubThreadContext(channelID: channel.id, name: channel.isMain ? HubAssistantName.current : channel.name, isMain: channel.isMain,
                                       isLead: !channel.isMain && channels.leadID(of: channel.id) == sessionID)
        let info: () -> Void = { channels.info = channel }
        context.info = info
        context.list = info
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
            .hubPage(isPresented: $channels.needsOpen) { pushed in
                if let api = chatAPI() { HubNeedsYouPage(api: api, pushed: pushed, open: openNeed) }
            }
            .hubPage(isPresented: $channels.ordering) { pushed in
                HubProjectOrderPage(channels: channels, pushed: pushed) { try await changeProjects($0) }
            }
            .onChange(of: model.mainThreadID) { id in if let id { channels.mainThreadID = id } }
            // Coming back shows what was open. iOS may end the app meanwhile,
            // so the place is also written down.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in rememberPlace() }
            .overlay(alignment: .topLeading) { placeNotes })
    }

    /// Read by the walkthrough about coming back; never in the real app.
    @ViewBuilder private var placeNotes: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--hub-keep-place") {
            TimelineView(.periodic(from: Date(), by: 1)) { _ in
                Text((HubPlaceStore.notes + ["now \(selectedChat?.request.choice.sessionId ?? "none")"]).joined(separator: "; "))
                    .font(.system(size: 4)).opacity(0.02).allowsHitTesting(false)
                    .accessibilityIdentifier("hub.place.notes")
            }
        }
        #endif
    }

    func returnToHome() {
        hideKeyboard()
        closePanel()
        knowledgeOpen = false
        tasksOpen = false
        usageOpen = false
        model.openNotifications = false
        settingsOpen = false
        knowledgeActivityOpen = false
        closePlan()
        noteOpen = nil
        channels.behind = nil
        selectedChat = nil
        tab = .home
    }
}
