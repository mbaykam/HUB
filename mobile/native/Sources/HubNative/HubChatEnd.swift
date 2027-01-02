import CoreGraphics

/// Where a chat rests on its newest line.
public enum HubChatEnd {
    /// Empty space under the newest line.
    public static let space: CGFloat = 16

    /// The position to go to, or nothing when the newest line is in view and
    /// the chat is not scrolled past its end.
    public static func offset(from now: CGFloat, content: CGFloat, viewport: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat? {
        guard viewport > 0 else { return nil }
        let first = -top
        let last = max(first, content + bottom - viewport)
        let rest = max(first, last - space)
        return now >= rest - 1 && now <= last + 1 ? nil : rest
    }
}
