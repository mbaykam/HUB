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
    }

    func forgetSaved() {
        saved = HubHomeSaved()
        HubThreadsModel.shared.reset()
    }
}
