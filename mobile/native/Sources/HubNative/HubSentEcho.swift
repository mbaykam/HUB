import Foundation

/// The message just sent, shown at once until HUB's own copy of it arrives.
///
/// HUB takes a message out of its queue first and writes it into the chat only
/// after it has put together what the model reads. In a new chat that takes a
/// second or more, and the message is in neither place meanwhile. So it stands
/// here until the copy is in the chat, not only until it was in the queue.
public struct HubSentEcho: Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let attachments: Int
    /// Nothing was going on when it was sent, so HUB takes it in at once. It
    /// then stays one bubble and does not turn into a waiting one for a blink.
    public let isNext: Bool
    /// The newest message of the user that is known to be an earlier one.
    public private(set) var after: String

    public init(text: String, attachments: Int, isNext: Bool, after: String) {
        id = UUID()
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.attachments = attachments
        self.isNext = isNext
        self.after = after
    }

    /// Whether this entry of HUB's queue is the message.
    public func isIn(_ item: HubQueuedChatMessage) -> Bool {
        let waiting = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if waiting == text { return true }
        // Files add a line with their name for each.
        guard attachments > 0 else { return false }
        return text.isEmpty ? waiting.hasPrefix("📎 ") : waiting.hasPrefix(text + "\n\n📎 ")
    }

    public func waits(in queue: [HubQueuedChatMessage]) -> Bool { queue.contains(where: isIn) }

    /// Whether it is drawn here, and not as an entry of the queue.
    public func stands(beside queue: [HubQueuedChatMessage]) -> Bool { isNext || !waits(in: queue) }

    /// The queue without the entry that is drawn here already.
    public func rest(of queue: [HubQueuedChatMessage]) -> [HubQueuedChatMessage] {
        guard isNext, let index = queue.lastIndex(where: isIn) else { return queue }
        var others = queue
        others.remove(at: index)
        return others
    }

    /// Looks at the newest message of the user in the chat. True when it is
    /// this one, so the chat shows it from now on.
    public mutating func arrived(latest: String?, queue: [HubQueuedChatMessage]) -> Bool {
        let newest = latest ?? ""
        guard newest != after else { return false }
        // One sent before it was taken in; this one still waits its turn.
        if waits(in: queue) { after = newest; return false }
        return true
    }
}
