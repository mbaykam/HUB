import Foundation
import ActivityKit

@available(iOS 16.2, *)
struct HubVoiceActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        var muted: Bool
        /// Set while the call can see this iPhone's screen.
        var sharingScreen: Bool? = nil
        /// The user's latest words and the assistant's latest reply, shortened.
        var heard: String? = nil
        var said: String? = nil
    }
    var voiceID: UUID
}

/// Links the Live Activity opens while the screen is shared.
enum HubScreenLink {
    static let point = URL(string: "mbhub://screen/point")!
    static let stop = URL(string: "mbhub://screen/stop")!
}
