#if DEBUG && targetEnvironment(simulator)
import Foundation
import HubNative

/// Invented notifications in each state, for the screen pictures.
enum HubNotificationsFixture {
    static var recent: [HubPushReceipt]? {
        guard ProcessInfo.processInfo.arguments.contains("--hub-native-read-fixture") else { return nil }
        let now = Date().timeIntervalSince1970 * 1000, hour = 3_600_000.0
        let rows: [(String, String, String, Double, String)] = [
            ("Watch: concert tickets", "Waits for 07:30.", "automation", 1, "waiting"),
            ("Your day", "10:30 Meet the supervisor · 2 to-dos due", "brief", 9, "arrived"),
            ("Price watch: desk lamp", "Now 29 euros, it was 41.", "automation", 12, "summary"),
            ("HUB replied", "The outline of chapter 2 is ready, with a short limitations section.", "reply", 20, "sent"),
            ("Call the library", "", "reminder", 31, "failed"),
        ]
        let list = rows.enumerated().map { ["id": "sample-\($0.offset)", "title": $0.element.0, "body": $0.element.1, "kind": $0.element.2, "sessionId": "fixture-soup", "at": now - $0.element.3 * hour, "state": $0.element.4] as [String: Any] }
        return (try? JSONSerialization.data(withJSONObject: list)).flatMap { try? JSONDecoder().decode([HubPushReceipt].self, from: $0) }
    }
}
#endif
