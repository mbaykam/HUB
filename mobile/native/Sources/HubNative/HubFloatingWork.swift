import Foundation
import CoreGraphics

/// Which work the small floating window shows, and when it stays away.
public struct HubFloatingWork: Equatable {
    /// Finished work says so this long before the window leaves.
    public static let goodbye = 3.0

    public private(set) var work: [HubLiveWork] = []
    public private(set) var shown: HubLiveWork?
    private var picked: String?
    private var sentAway: Set<String> = []
    private var endedAt: Double?

    public init() {}

    /// Work the owner can switch to, the newest first.
    public var choices: [HubLiveWork] { work.filter { !$0.ended && !sentAway.contains($0.id) } }

    public mutating func update(_ latest: [HubLiveWork], at time: Double) {
        work = latest
        // An id never comes back, so old ones need not be kept.
        sentAway.formIntersection(latest.map(\.id))
        choose(time)
    }
    public mutating func pick(_ id: String, at time: Double) { picked = id; choose(time) }

    /// Closed by the owner but still going on: a small button at the edge
    /// brings it back.
    public var tucked: HubLiveWork? { shown == nil ? work.first { !$0.ended && sentAway.contains($0.id) } : nil }
    public mutating func bringBack(at time: Double) { sentAway = []; choose(time) }

    /// Closed: only a small button is left until something new starts.
    public mutating func sendAway() {
        sentAway.formUnion(work.map(\.id))
        if let shown { sentAway.insert(shown.id) }
        shown = nil; picked = nil; endedAt = nil
    }
    /// The connection is gone, so nothing here is known to be true.
    public mutating func clear() { work = []; shown = nil; picked = nil; endedAt = nil }

    /// Call now and then while `shown` has ended.
    public mutating func tick(at time: Double) { choose(time) }

    private mutating func choose(_ time: Double) {
        let running = choices
        if let next = running.first(where: { $0.id == picked }) ?? running.first {
            shown = next; endedAt = nil
            return
        }
        // Only work that was on show says goodbye; work that ended before the
        // app was opened never appears.
        guard let last = shown else { return }
        let ended = work.first { $0.id == last.id && $0.ended } ?? HubLiveWork(id: last.id, kind: last.kind, sessionId: last.sessionId, text: "Done", ended: true)
        let since = endedAt ?? time
        endedAt = since
        shown = time - since >= Self.goodbye ? nil : ended
        if shown == nil { endedAt = nil; picked = nil; sentAway.insert(last.id) }
    }
}

/// Where the floating window rests: in a corner, clear of what must stay free.
public enum HubFloatingPlace {
    public enum Corner: String, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var left: Bool { self == .topLeft || self == .bottomLeft }
        var top: Bool { self == .topLeft || self == .topRight }
    }
    public static let margin: CGFloat = 12

    /// `avoid` holds what may not be covered: the message field, the keyboard
    /// and the call bar. All of them reach from their top edge to the bottom.
    public static func frame(_ corner: Corner, size: CGSize, area: CGRect, avoid: [CGRect]) -> CGRect {
        let free = freeArea(area, avoid: avoid)
        let x = corner.left ? free.minX + margin : free.maxX - margin - size.width
        // With little room, for example in landscape with the keyboard up, the top wins.
        let y = corner.top ? free.minY + margin : max(free.minY + margin, free.maxY - margin - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
    public static func freeArea(_ area: CGRect, avoid: [CGRect]) -> CGRect {
        // From the bottom up, so a message field above the keyboard counts and a search field at the top does not.
        var bottom = area.maxY
        for taken in avoid.sorted(by: { $0.minY > $1.minY }) where !taken.isEmpty && taken.intersects(area) {
            if taken.midY > (area.minY + bottom) / 2 { bottom = min(bottom, taken.minY) }
        }
        return CGRect(x: area.minX, y: area.minY, width: area.width, height: max(0, bottom - area.minY))
    }
    /// Small enough to leave the text field alone even there: one line instead of a picture.
    public static func needsPill(height: CGFloat, area: CGRect, avoid: [CGRect]) -> Bool {
        freeArea(area, avoid: avoid).height < height + margin * 2
    }

    public enum Drop: Equatable { case corner(Corner), away }
    /// Where a window that was let go ends up. A flick counts as well as the
    /// place; pushed over the side edge it leaves.
    public static func drop(center: CGPoint, speed: CGSize, size: CGSize, area: CGRect) -> Drop {
        let reach = CGPoint(x: center.x + speed.width * 0.18, y: center.y + speed.height * 0.18)
        if reach.x < area.minX || reach.x > area.maxX, abs(speed.width) >= abs(speed.height) || center.x < area.minX || center.x > area.maxX { return .away }
        let left = reach.x < area.midX, top = reach.y < area.midY
        return .corner(top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight))
    }
}
