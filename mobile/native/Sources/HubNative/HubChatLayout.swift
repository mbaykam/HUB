import CoreGraphics
import Foundation

/// Where the pictures and files of a chat stand between its messages, worked
/// out once per update instead of once per message.
public struct HubChatLayout {
    /// The first and last reply of each turn.
    public private(set) var first: [Int: String] = [:]
    public private(set) var last: [Int: String] = [:]
    /// Pictures taken before a turn's first reply, by turn.
    public private(set) var screenshotsBefore: [Int: [HubChatScreenshot]] = [:]
    /// Pictures that follow a message, by message.
    public private(set) var screenshotsAfter: [String: [HubChatScreenshot]] = [:]
    public private(set) var filesAfter: [String: [HubChatSentFile]] = [:]
    /// Pictures and files of a turn whose first reply has not arrived yet.
    public private(set) var waitingScreenshots: [HubChatScreenshot] = []
    public private(set) var waitingFiles: [HubChatSentFile] = []

    public init(messages: [HubChatMessage], screenshots: [HubChatScreenshot], files: [HubChatSentFile]) {
        for message in messages where message.role == "assistant" {
            guard let turn = message.turn else { continue }
            if first[turn] == nil { first[turn] = message.id }
            last[turn] = message.id
        }
        // One from an earlier turn whose messages are not loaded waits for them.
        let oldest = first.keys.min()
        for shot in screenshots {
            if first[shot.turn] == nil {
                if oldest.map({ shot.turn > $0 }) ?? true { waitingScreenshots.append(shot) }
            } else if let anchor = HubChatScreenshot.anchor(of: shot, in: messages) {
                screenshotsAfter[anchor, default: []].append(shot)
            } else {
                screenshotsBefore[shot.turn, default: []].append(shot)
            }
        }
        for file in files {
            if let anchor = HubChatSentFile.anchor(of: file, in: messages) { filesAfter[anchor, default: []].append(file) }
            else if oldest.map({ file.turn >= $0 }) ?? true { waitingFiles.append(file) }
        }
    }
}

/// The swipe from the left edge that leaves a chat.
public enum HubEdgeSwipe {
    public static let edge: CGFloat = 30
    /// A tap slides this much without meaning a swipe.
    public static let slack: CGFloat = 18
    /// How far from the top left the Back button reaches.
    static let backButton = CGSize(width: 60, height: 120)

    /// Only a sideways drag to the right that starts at the edge, so scrolling
    /// and swipes inside the chat are left alone.
    public static func begins(at x: CGFloat, dx: CGFloat, dy: CGFloat) -> Bool {
        x < edge && dx >= slack && dx > abs(dy) * 1.2
    }

    /// Far enough, or fast enough, to go; a flick back stays.
    public static func leaves(dx: CGFloat, predicted: CGFloat, width: CGFloat) -> Bool {
        dx > 0 && predicted > 0 && max(dx, predicted) > width * 0.35
    }

    /// A finger that slid on the Back button still meant Back.
    public static func wasBack(from start: CGPoint, dx: CGFloat, predicted: CGFloat) -> Bool {
        start.x < backButton.width && start.y < backButton.height && dx > 0 && dx < 60 && predicted > 0
    }
}

public extension HubConversationAPI {
    /// How long a chat waits before it tries the connection again by itself.
    static func retryDelay(after failures: Int) -> TimeInterval {
        min(30, 3 * pow(2, Double(max(0, min(failures, 6)))))
    }
}

/// Where the user was when the app left the screen.
public struct HubLastPlace: Codable, Equatable, Sendable {
    /// After this long a start is a new start, on Home.
    public static let keptFor: TimeInterval = 3_600
    public var tab: String
    public var chatID: String?
    public var chatTitle: String?
    public var leftAt: Date

    public init(tab: String, chatID: String? = nil, chatTitle: String? = nil, leftAt: Date) {
        self.tab = tab; self.chatID = chatID; self.chatTitle = chatTitle; self.leftAt = leftAt
    }
    public func isFresh(at now: Date) -> Bool { (0..<Self.keptFor).contains(now.timeIntervalSince(leftAt)) }
}

/// Where the drawer goes when the finger lets go: the way it was moving, or
/// else by how far it had come.
public enum HubDrawerMove {
    /// Pulled up from the bar. `predicted` is where the movement would end.
    public static func opens(up: CGFloat, predicted: CGFloat) -> Bool { predicted > 130 && predicted > up - 60 }
    /// Pulled down from its top edge.
    public static func closes(down: CGFloat, predicted: CGFloat) -> Bool { predicted > 260 || down > 90 && predicted > down - 60 }
}
