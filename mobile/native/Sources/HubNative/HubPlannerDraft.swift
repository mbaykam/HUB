import Foundation

public struct HubPlannerDraft {
    public enum Kind: String, CaseIterable { case todo, event }

    public let id: String
    public let version: Int
    public var kind: Kind
    public var title: String
    public var details: String
    public var horizon: HubHomePlanner.Horizon
    public var timeZone: String
    public var date: Date?
    public var start: Date?
    public var end: Date?
    /// "yearly", "monthly" or "weekly" for an event that comes back; nil once.
    public var repeats: String?
    /// Where an event happens; empty for none.
    public var location: String

    public init(item: HubHomePlanner.Item? = nil, kind: Kind, horizon: HubHomePlanner.Horizon) {
        id = item?.id ?? UUID().uuidString.lowercased()
        version = item?.version ?? 0
        self.kind = item.flatMap { Kind(rawValue: $0.kind) } ?? kind
        title = item?.title ?? ""
        details = item?.details ?? ""
        self.horizon = item.flatMap { HubHomePlanner.Horizon(rawValue: $0.horizon ?? "") } ?? horizon
        timeZone = item?.timeZone ?? TimeZone.current.identifier
        if let text = item?.date {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: timeZone)
            formatter.dateFormat = "yyyy-MM-dd"
            date = formatter.date(from: text)
        }
        start = Self.parseInstant(item?.start)
        end = Self.parseInstant(item?.end)
        repeats = item?.repeat
        location = item?.location ?? ""
    }

    /// Google Maps directions to a place: the app when it is installed,
    /// otherwise the web page (which offers the app).
    public static func mapsLinks(for place: String) -> (app: URL?, web: URL?) {
        let query = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return (nil, nil) }
        var app = URLComponents(string: "comgooglemaps://")
        app?.queryItems = [URLQueryItem(name: "daddr", value: query), URLQueryItem(name: "directionsmode", value: "driving")]
        var web = URLComponents(string: "https://www.google.com/maps/dir/")
        web?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "destination", value: query)]
        return (app?.url, web?.url)
    }

    public static func parseInstant(_ value: String?) -> Date? {
        guard let value else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = parser.date(from: value) { return parsed }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: value)
    }
}
