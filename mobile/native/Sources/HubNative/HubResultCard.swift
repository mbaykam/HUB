import Foundation

/// One thing the assistant found and put on a card: a product, a place, a film.
public struct HubResultCard: Codable, Identifiable, Equatable {
    public let name: String
    public let url: URL
    public let site: String
    public let image: URL?
    public let price: String?
    /// The earlier price its page shows.
    public let before: String?
    public let seller: String?
    public let note: String?
    public let tag: String?
    public var id: URL { url }

    /// Reads leniently: a card without a web link is dropped, never the event.
    struct List: Decodable {
        private struct Item: Decodable {
            let card: HubResultCard?
            init(from decoder: Decoder) throws {
                let card = try? HubResultCard(from: decoder)
                self.card = card.flatMap { ["https", "http"].contains($0.url.scheme?.lowercased() ?? "") && $0.url.host != nil && !$0.name.isEmpty ? $0 : nil }
            }
        }
        private enum Keys: String, CodingKey { case items }
        let cards: [HubResultCard]?
        init(from decoder: Decoder) throws {
            let found = try decoder.container(keyedBy: Keys.self).decode([Item].self, forKey: .items).compactMap(\.card)
            var seen: Set<URL> = []
            let once = found.filter { seen.insert($0.url).inserted }.prefix(10)
            cards = once.isEmpty ? nil : Array(once)
        }
    }

    /// The cards of one turn. Shown again, they replace the earlier ones.
    public static func latest(_ entries: [HubChatActivity]) -> [HubResultCard]? { entries.last { $0.results != nil }?.results }
}
