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

    /// Only a sideways drag to the right that starts at the edge, so scrolling
    /// and swipes inside the chat are left alone.
    public static func begins(at x: CGFloat, dx: CGFloat, dy: CGFloat) -> Bool {
        x < edge && dx > 0 && dx > abs(dy) * 1.2
    }

    /// Far enough, or fast enough, to go; a flick back stays.
    public static func leaves(dx: CGFloat, predicted: CGFloat, width: CGFloat) -> Bool {
        dx > 0 && predicted > 0 && max(dx, predicted) > width * 0.35
    }
}

public extension HubConversationAPI {
    /// How long a chat waits before it tries the connection again by itself.
    static func retryDelay(after failures: Int) -> TimeInterval {
        min(30, 3 * pow(2, Double(max(0, min(failures, 6)))))
    }
}