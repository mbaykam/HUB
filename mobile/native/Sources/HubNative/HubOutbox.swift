import Combine
import Foundation

/// A message that has not reached HUB yet.
public struct HubOutboxItem: Codable, Equatable, Identifiable, Sendable {
    /// HUB keeps this identity: sent again after a lost answer, the message is
    /// still delivered only once.
    public let id: UUID
    public let origin: String
    public let sessionID: String
    public let text: String
    public let delivery: String
    public let at: Date
    /// Why HUB did not take it. Such a message waits for the user, not for a connection.
    public var refused: String?

    public init(id: UUID = UUID(), origin: String, sessionID: String, text: String, delivery: String, at: Date = Date()) {
        self.id = id; self.origin = origin; self.sessionID = sessionID
        self.text = text; self.delivery = delivery; self.at = at
    }
}

/// Messages written while HUB could not be reached. They are kept on the phone,
/// also when the app is closed, and go out by themselves in the order written.
@MainActor
public final class HubOutbox: ObservableObject {
    public static let shared = HubOutbox(defaults: .standard)
    public static let limit = 50
    private static let key = "hub.outbox"

    @Published public private(set) var items: [HubOutboxItem]
    private let defaults: UserDefaults
    private var flushing = false

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        items = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([HubOutboxItem].self, from: $0) } ?? []
    }

    public func items(for sessionID: String) -> [HubOutboxItem] { items.filter { $0.sessionID == sessionID } }
    public var isFull: Bool { items.count >= Self.limit }

    public func add(_ item: HubOutboxItem) {
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
        save()
    }

    @discardableResult
    public func remove(_ id: UUID) -> HubOutboxItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let item = items.remove(at: index)
        save()
        return item
    }

    /// Sends what waits for this HUB. Stops at the first message that cannot get
    /// through, so a chat never receives its messages in another order.
    public func flush(origin: String, send: (HubOutboxItem) async throws -> Void) async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        while let item = items.first(where: { $0.origin == origin && $0.refused == nil }) {
            do {
                try await send(item)
                remove(item.id)
            } catch let failure as HubSendFailure {
                guard let index = items.firstIndex(where: { $0.id == item.id }) else { continue }
                items[index].refused = failure.reason
                save()
            } catch { return }
        }
    }

    private func save() {
        if items.isEmpty { defaults.removeObject(forKey: Self.key) }
        else if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: Self.key) }
    }
}

public extension HubConversationAPI {
    /// Sends one written message under its own identity. HUB remembers the
    /// identity, so this may be repeated until an answer comes.
    func send(_ item: HubOutboxItem, pause: UInt64 = 1_500_000_000) async throws {
        guard item.origin == server.origin.absoluteString, HubVoiceAPI.validID(item.sessionID) else { throw HubChatSendError.rejected }
        let text = try promptText(item.text)
        try await sendOnce(id: item.id.uuidString.lowercased(), text, sessionID: item.sessionID, uploads: [],
                           mode: item.delivery, pause: pause)
    }

    func flushOutbox(_ outbox: HubOutbox? = nil) async {
        let outbox = await MainActor.run { outbox ?? HubOutbox.shared }
        await outbox.flush(origin: server.origin.absoluteString) { try await self.send($0) }
    }

    /// The name of this HUB in a waiting message.
    var originName: String { server.origin.absoluteString }
}
