import SwiftUI
import HubNative

/// What Home and the drawer show from the phone's own copy until HUB answers.
struct HubHomeSaved {
    var api: ObjectIdentifier?
    var briefing: HubBriefing?
    var usage: HubUsageSnapshot?
}

// Opening at once with the last content.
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
        HubThreadsModel.shared.restore(api)
        markets.restore(api)
        returnToPlace()
    }

    func forgetSaved() {
        saved = HubHomeSaved()
        HubThreadsModel.shared.reset()
        HubPlaceStore.save(nil)
    }

    /// Written down when the app leaves the screen, in case iOS ends it.
    func rememberPlace() {
        var place = HubLastPlace(tab: tab.rawValue, leftAt: Date())
        // A new chat nobody wrote in is not worth coming back to.
        if let chat = selectedChat?.request.choice, !HubNewChats.shared.isUnused(chat.sessionId) || !HubChatDrafts.load(chat.sessionId).isEmpty {
            place.chatID = chat.sessionId
            place.chatTitle = chat.title
        }
        HubPlaceStore.save(place)
    }

    /// Once after the app was started again. While it stayed open nothing moved.
    private func returnToPlace() {
        guard let place = HubPlaceStore.takeForLaunch(), place.isFresh(at: Date()),
              selectedChat == nil, !pageOpen, model.openNativeChat == nil else { return }
        if let last = HubTab(rawValue: place.tab) { tab = last }
        if let id = place.chatID {
            showChat(HubNativeChatRequest(choice: HubConversationChoice(sessionId: id, title: place.chatTitle ?? "", updatedAt: 0)))
        }
    }
}

enum HubPlaceStore {
    private static let key = "hub.last.place"
    private static var launched = false

    static func save(_ place: HubLastPlace?) {
        UserDefaults.standard.set(place.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
    static func takeForLaunch() -> HubLastPlace? {
        guard !launched else { return nil }
        launched = true
        #if DEBUG && targetEnvironment(simulator)
        // Each test starts on Home; the one about coming back asks for it.
        guard ProcessInfo.processInfo.arguments.contains("--hub-keep-place") else { return nil }
        #endif
        return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(HubLastPlace.self, from: $0) }
    }
}
