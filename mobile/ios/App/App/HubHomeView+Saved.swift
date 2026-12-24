import SwiftUI
import HubNative

/// What Home and the drawer show from the phone's own copy until HUB answers.
struct HubHomeSaved {
    var api: ObjectIdentifier?
    var briefing: HubBriefing?
    var usage: HubUsageSnapshot?
}

// Opening at once with the last content, and the pinned chats.
extension HubHomeView {
    /// Chats and pages open whenever a HUB is known, connected or not.
    var canOpen: Bool { model.connection != .needsSetup && model.connection != .signInRequired }

    /// Puts back what each page showed last time, once per connection. The
    /// planner, chats and knowledge graph are put back before Home appears.
    func restoreSaved() {
        guard let api = chatAPI(), saved.api != ObjectIdentifier(api) else { return }
        saved = HubHomeSaved(api: ObjectIdentifier(api), briefing: api.saved(.briefing), usage: api.saved(.usage))
        if let snapshot = api.saved(.projects, as: HubProjectsSnapshot.self) {
            projects = snapshot.projects
            channels.snapshot = snapshot
        }
        pinnedChats = api.saved(.bookmarks, as: HubChatBookmarks.self)?.sessionIds ?? []
        markets.restore(api)
    }

    func forgetSaved() {
        saved = HubHomeSaved()
        pinnedChats = []
        olderPinned = []
    }

    // MARK: - Pinned chats

    func loadPinned(_ api: HubConversationAPI) async {
        guard let value = try? await api.chatBookmarks(), !Task.isCancelled, chatAPI() === api else { return }
        pinnedChats = value.sessionIds
        // The recent list holds 50 chats; an older pinned one is looked up.
        let recent = Set((model.conversations ?? []).map(\.sessionId))
        let missing = value.sessionIds.filter { !recent.contains($0) }
        guard !missing.isEmpty else { olderPinned = []; return }
        guard let titles = try? await api.workspaceChatTitles(), chatAPI() === api else { return }
        olderPinned = missing.compactMap { titles[$0] }
    }

    func setPinned(_ chat: HubConversationChoice, _ pinned: Bool) async {
        guard let api = chatAPI() else { return }
        do {
            let value = try await api.setChatPinned(sessionID: chat.sessionId, pinned: pinned)
            guard chatAPI() === api else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { pinnedChats = value.sessionIds }
            chatNotice = nil
        } catch {
            chatNotice = pinned ? String(localized: "Could not pin the chat. Try again when connected.")
                : String(localized: "Could not unpin the chat. Try again when connected.")
        }
    }

    @ViewBuilder func pinAction(_ chat: HubConversationChoice) -> some View {
        let pinned = pinnedChats.contains(chat.sessionId)
        Button { Task { await setPinned(chat, !pinned) } } label: {
            Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
        }
    }
}
