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
        /// How many you own; nothing when you only follow the price.
        public let amount: Double?
        public var id: String { symbol }

        /// What yours are worth now.
        public var worth: Double? {
            guard let amount, let quote else { return nil }
            return amount * quote.price
        }
    }

    /// What you own in one currency, at the prices now.
    public struct Total: Decodable, Identifiable, Equatable, Sendable {
        public let currency: String
        public let value: Double
        /// Since the last close.
        public let change: Double
        /// Owned, but without a price right now, so not counted.
        public let missing: Int
        public var id: String { currency }

        public var changePercent: Double? {
            let before = value - change
            return before > 0 ? change / before : nil
        }
    }

    /// "$1,234.50"; a currency code the phone does not know stays readable.
    public static func money(_ value: Double, _ currency: String, signed: Bool = false, locale: Locale = .autoupdatingCurrent) -> String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency, locale: locale).precision(.fractionLength(2))
        return signed ? value.formatted(style.sign(strategy: .always(showZero: false))) : value.formatted(style)
    }

    /// Reads "12.5" and "12,5"; nothing when it is not a number of things one can own.
    public static func amount(from text: String) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(plain), value.isFinite, value >= 0, value <= 1e12 else { return nil }
        return value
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
    /// Missing from a HUB that does not know about owning yet.
    public let totals: [Total]?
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

    /// How many you own; 0 only follows the price.
    public func holdMarket(_ symbol: String, amount: Double) async throws -> HubMarkets {
        try JSONDecoder().decode(HubMarkets.self, from: await marketsPost(["action": "hold", "symbol": symbol, "amount": amount]))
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
