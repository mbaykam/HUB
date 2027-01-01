import Foundation

/// A ready-made visual beside a reply: sizes to scale, steps, a timeline, a
/// chart, a map, the weather or dates. HUB has checked its numbers.
public struct HubVisual: Codable, Equatable {
    public enum Kind: String, Codable { case sizes, steps, timeline, chart, map, weather, dates }

    public struct Item: Codable, Equatable {
        public let name: String
        public var note: String?
        // Sizes, all in the visual's unit.
        public var width: Double?
        public var height: Double?
        public var shape: String?
        /// The case of a cartridge: how long it is.
        public var part: Double?
        /// The bullet of a cartridge: its diameter.
        public var tip: Double?
        // Steps and timelines.
        public var when: String?
        public var state: String?
        // Charts and the temperature now.
        public var value: Double?
        public var series: String?
        // Places.
        public var lat: Double?
        public var lon: Double?
        public var address: String?
        public var hours: String?
        public var rating: Double?
        public var phone: String?
        public var image: URL?
        public var url: URL?
        /// A point the route only passes.
        public var via: Bool?
        // Weather.
        public var symbol: String?
        public var high: Double?
        public var low: Double?
        public var rain: Double?
        // Dates, on the user's clock: 2027-01-31 or 2027-01-31T14:30.
        public var start: String?
        public var end: String?
        public var place: String?

        public var isPlace: Bool {
            guard let lat, let lon else { return false }
            return (-90...90).contains(lat) && (-180...180).contains(lon)
        }
    }

    public let type: Kind
    public let title: String
    public var note: String?
    public var approximate: Bool?
    public var unit: String?
    public var chart: String?
    public var mode: String?
    public var route: Bool?
    public var fromHere: Bool?
    public var source: URL?
    public let items: [Item]

    /// Reads leniently: what cannot be drawn is dropped, never the event.
    struct Received: Decodable {
        private struct Lenient: Decodable {
            let item: Item?
            init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
        }
        private enum Keys: String, CodingKey { case type, title, note, approximate, unit, chart, mode, route, fromHere, source, items }
        let visual: HubVisual?
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: Keys.self)
            let kind = try box.decode(Kind.self, forKey: .type)
            func text(_ key: Keys) -> String? { (try? box.decodeIfPresent(String.self, forKey: key)).flatMap { $0 } }
            func flag(_ key: Keys) -> Bool? { (try? box.decodeIfPresent(Bool.self, forKey: key)).flatMap { $0 } }
            let items = try box.decode([Lenient].self, forKey: .items).compactMap(\.item).filter { Self.drawable($0, kind) }.prefix(60)
            let source = text(.source).flatMap { URL(string: $0) }.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            visual = items.isEmpty ? nil : HubVisual(type: kind, title: text(.title) ?? "", note: text(.note), approximate: flag(.approximate), unit: text(.unit),
                                                     chart: text(.chart), mode: text(.mode), route: flag(.route), fromHere: flag(.fromHere), source: source, items: Array(items))
        }

        private static func drawable(_ item: Item, _ kind: Kind) -> Bool {
            switch kind {
            case .sizes: return (item.width ?? 0) > 0 && (item.height ?? 0) > 0
            case .chart: return item.value?.isFinite == true
            case .map: return item.isPlace
            case .weather: return item.symbol != nil && (item.value != nil || item.high != nil && item.low != nil)
            case .dates: return item.start.flatMap(HubVisualDay.init) != nil
            case .steps, .timeline: return !item.name.isEmpty
            }
        }
    }

    /// The visuals of one turn, in order. One shown again under the same title
    /// takes the place of the earlier one.
    public static func shown(_ entries: [HubChatActivity]) -> [HubVisual] {
        var all: [HubVisual] = []
        for visual in entries.compactMap(\.visual) {
            if let same = all.firstIndex(where: { $0.title == visual.title && $0.type == visual.type }) { all[same] = visual } else { all.append(visual) }
        }
        return Array(all.suffix(4))
    }

    /// The names of the lines or groups of a chart, in order.
    public var seriesNames: [String] { var seen: Set<String> = []; return items.compactMap(\.series).filter { seen.insert($0).inserted } }

    /// "9.01" and "1,250" the way the phone writes numbers, with the unit.
    public static func number(_ value: Double, unit: String? = nil) -> String {
        let style = NumberFormatter()
        style.numberStyle = .decimal
        style.maximumFractionDigits = abs(value) >= 1000 ? 0 : 2
        let text = style.string(from: NSNumber(value: value)) ?? String(value)
        guard let unit, !unit.isEmpty else { return text }
        return unit == "%" ? text + "%" : text + " " + unit
    }
}

/// How large each thing is drawn, all to one scale, side by side on a common floor.
public struct HubSizeLayout: Equatable {
    public let scale: Double
    public let widths: [Double]
    public let heights: [Double]

    /// Fits all items into the space; `slot` is the least room one needs for its name.
    public init(_ items: [(width: Double, height: Double)], space: (width: Double, height: Double), slot: Double, gap: Double = 12) {
        guard let tallest = items.map(\.height).max(), tallest > 0, space.width > 0 else { scale = 0; widths = []; heights = []; return }
        func total(_ scale: Double) -> Double { items.reduce(0) { $0 + max(slot, $1.width * scale) } + gap * Double(items.count - 1) }
        var best = space.height / tallest
        if total(best) > space.width {
            var low = 0.0, high = best
            for _ in 0..<40 { let middle = (low + high) / 2; if total(middle) > space.width { high = middle } else { low = middle } }
            best = low
        }
        // With many narrow things the names alone may be wider than the
        // screen; the row scrolls then, and the drawing stays this large.
        if best <= 0 { best = min(space.height / tallest, slot / max(items.map(\.width).max() ?? 1, .leastNonzeroMagnitude)) }
        scale = best
        widths = items.map { $0.width * best }
        heights = items.map { $0.height * best }
    }

    /// A length for the ruler, 1, 2 or 5 times a power of ten, at most this long on the screen.
    public func ruler(atMost points: Double) -> Double {
        guard scale > 0 else { return 0 }
        let most = points / scale, power = pow(10, floor(log10(most)))
        return [5, 2, 1].map { $0 * power }.first { $0 <= most * 1.000_001 } ?? power
    }
}

/// The lowest and highest line of a chart and the steps between, on round numbers.
public struct HubChartScale: Equatable {
    public let low: Double
    public let high: Double
    public let marks: [Double]

    public init(_ values: [Double], fromZero: Bool) {
        var least = values.min() ?? 0, most = values.max() ?? 1
        if fromZero { least = min(0, least); most = max(0, most) }
        if least == most { let room = least == 0 ? 1 : abs(least) * 0.1; least -= fromZero ? 0 : room; most += room }
        let rough = (most - least) / 4, power = pow(10, floor(log10(rough)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * power }.first { $0 >= rough * 0.999_999 } ?? power * 10
        low = (least / step).rounded(.down) * step
        high = (most / step).rounded(.up) * step
        marks = Array(stride(from: low, through: high + step / 2, by: step))
    }

    /// 0 at the bottom line, 1 at the top one.
    public func place(_ value: Double) -> Double { high == low ? 0 : (value - low) / (high - low) }
}

/// A day, with a time when one was given, on the clock of whoever reads it.
public struct HubVisualDay: Equatable {
    public let date: Date
    public let hasTime: Bool

    public init?(_ text: String) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.isLenient = false
        hasTime = text.count > 10
        format.dateFormat = hasTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
        guard let date = format.date(from: text) else { return nil }
        self.date = date
    }
}

/// Links that open a place or a way in Apple's or Google's own app.
public enum HubMapLinks {
    public static func apple(_ places: [HubVisual.Item], route: Bool, fromHere: Bool, mode: String?) -> URL? {
        guard let last = places.last(where: \.isPlace), let point = pair(last) else { return nil }
        guard route || fromHere else { return link("https://maps.apple.com/", [("ll", point), ("q", last.name)]) }
        let flag = mode == "walking" ? "w" : mode == "transit" ? "r" : "d"
        var query = [("daddr", point), ("dirflg", flag)]
        if !fromHere, places.count > 1, let first = pair(places[0]) { query.insert(("saddr", first), at: 0) }
        return link("https://maps.apple.com/", query)
    }

    public static func google(_ places: [HubVisual.Item], route: Bool, fromHere: Bool, mode: String?) -> URL? {
        guard let last = places.last(where: \.isPlace), let point = pair(last) else { return nil }
        guard route || fromHere else { return link("https://www.google.com/maps/search/", [("api", "1"), ("query", last.address.map { last.name + ", " + $0 } ?? point)]) }
        var query = [("api", "1"), ("destination", point), ("travelmode", mode ?? "driving")]
        var stops = places.dropLast()
        if !fromHere, let first = stops.first, let start = pair(first) { query.append(("origin", start)); stops = stops.dropFirst() }
        let between = stops.compactMap(pair)
        if !between.isEmpty { query.append(("waypoints", between.joined(separator: "|"))) }
        return link("https://www.google.com/maps/dir/", query)
    }

    private static func pair(_ item: HubVisual.Item) -> String? {
        guard item.isPlace, let lat = item.lat, let lon = item.lon else { return nil }
        return String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)
    }
    private static func link(_ address: String, _ query: [(String, String)]) -> URL? {
        var parts = URLComponents(string: address)
        parts?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return parts?.url
    }
}
