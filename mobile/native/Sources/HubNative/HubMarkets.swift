import Foundation

/// The market prices on Home. HUB on the PC keeps the list and reads the prices.
public struct HubMarkets: Decodable, Equatable, Sendable {
    public struct Quote: Decodable, Equatable, Sendable {
        public let price: Double
        public let currency: String
        public let changePercent: Double?
        public let previousClose: Double?
        public let decimals: Int
        /// When this price is from, in milliseconds.
        public let at: Double
        /// The market is open now.
        public let open: Bool
        /// Today's prices, oldest first.
        public let points: [Double]

        public var date: Date? { at > 0 ? Date(timeIntervalSince1970: at / 1_000) : nil }

        public func text(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
            let digits = min(6, max(0, decimals))
            return value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        }

        /// "+0.8%", or nothing when yesterday's close is unknown.
        public func changeText(locale: Locale = .autoupdatingCurrent) -> String? {
            changePercent.map { ($0 / 100).formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale)) }
        }
    }

    public struct Entry: Decodable, Identifiable, Equatable, Sendable {
        public let symbol: String
        public let name: String
        public let quote: Quote?
        /// The last look for a price did not work; `quote` may be older.
        public let failed: Bool?
        public var id: String { symbol }
    }

    /// A symbol found by name.
    public struct Match: Decodable, Identifiable, Equatable, Sendable {
        public let symbol: String
        public let name: String
        public let kind: String
        public let exchange: String
        public var id: String { symbol }
    }

    public let entries: [Entry]
    public let updatedAt: Double?
}

/// Whether the assistant may write first, and how often in a day.
public struct HubCheckIn: Decodable, Equatable, Sendable {
    public let enabled: Bool
    public let perDay: Int
}

extension HubConversationAPI {
    private func marketsPost(_ value: [String: Any]) async throws -> Data {
        try await requestData("api/hub/markets", headers: ["x-hub-markets": "1"],
                              body: JSONSerialization.data(withJSONObject: value), maxBytes: 1_000_000, operationTimeout: 20)
    }

    public func markets() async throws -> HubMarkets {
        let data = try await requestData("api/hub/markets", headers: ["x-hub-markets": "1"], maxBytes: 1_000_000)
        return try JSONDecoder().decode(HubMarkets.self, from: data)
    }

    public func searchMarkets(_ query: String) async throws -> [HubMarkets.Match] {
        struct Found: Decodable { let matches: [HubMarkets.Match] }
        return try JSONDecoder().decode(Found.self, from: await marketsPost(["action": "search", "query": query])).matches
    }

    public func addMarket(_ symbol: String) async throws -> HubMarkets {
        try JSONDecoder().decode(HubMarkets.self, from: await marketsPost(["action": "add", "symbol": symbol]))
    }

    public func removeMarket(_ symbol: String) async throws -> HubMarkets {
        try JSONDecoder().decode(HubMarkets.self, from: await marketsPost(["action": "remove", "symbol": symbol]))
    }

    public func moveMarket(_ symbol: String, to index: Int) async throws -> HubMarkets {
        try JSONDecoder().decode(HubMarkets.self, from: await marketsPost(["action": "move", "symbol": symbol, "to": index]))
    }

    public func checkIn() async throws -> HubCheckIn {
        let data = try await requestData("api/hub/check-in", headers: ["x-hub-check-in": "1"])
        return try JSONDecoder().decode(HubCheckIn.self, from: data)
    }

    /// Whether the assistant may write first, and how often a day (1 to 5).
    public func setCheckIn(enabled: Bool? = nil, perDay: Int? = nil) async throws -> HubCheckIn {
        var change: [String: Any] = [:]
        if let enabled { change["enabled"] = enabled }
        if let perDay { change["perDay"] = perDay }
        let data = try await requestData("api/hub/check-in", headers: ["x-hub-check-in": "1"],
                                         body: JSONSerialization.data(withJSONObject: change))
        return try JSONDecoder().decode(HubCheckIn.self, from: data)
    }
}
