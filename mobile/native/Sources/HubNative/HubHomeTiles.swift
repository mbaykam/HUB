import Foundation

/// Home's tiles as HUB on the PC keeps them, so the phone and the assistant
/// change the same layout: every tile's place, the hidden ones, and the tiles
/// the assistant made.
public struct HubHomeTiles: Codable, Equatable, Sendable {
    /// Tiles the app draws itself, in their first order.
    public static let builtIn = ["stocks", "coming", "todo", "usage", "work", "pc", "steps", "notes"]
    /// Added in HUB 1.10.81. An older one on the PC could not keep their place,
    /// so they show once HUB lists them.
    public static let later = ["schedule"]
    /// Tiles that wait in the menu until they are asked for.
    public static let hiddenAtFirst = ["pc", "steps", "notes"]

    /// Half a row, a whole row, or a whole row with more in it.
    public enum Size: String, CaseIterable, Sendable { case small, wide, large }

    /// A tile made for the user, filled in by the assistant.
    public struct Tile: Codable, Equatable, Identifiable, Sendable {
        public struct Open: Codable, Equatable, Sendable {
            public let type: String
            public let id: String?
            public let url: String?
        }
        public let id: String
        public let kind: String
        public let title: String
        public let tint: String
        public let icon: String
        public let wide: Bool
        public let value: String?
        public let detail: String?
        /// "2027-03-01", a day in the phone's own calendar.
        public let date: String?
        public let items: [String]?
        public let progress: Double?
        public let points: [Double]?
        public let open: Open?

        /// Whole days from today to `date`; negative once it has passed.
        public func days(from now: Date = Date(), timeZone: TimeZone = .current) -> Int? {
            let parts = (date ?? "").split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            guard let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day
        }

        /// Only a plain https address may leave the app.
        public var link: URL? {
            guard open?.type == "link", let url = open?.url.flatMap(URL.init(string:)), url.scheme == "https",
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
            return url
        }
    }

    public var revision: Int
    public var order: [String]
    public var hidden: [String]
    public var tiles: [Tile]
    /// Tiles taken away lately, newest first; each can come back.
    public var removed: [Tile]
    public var canUndo: Bool
    /// The sizes the user chose. Missing from an older HUB.
    public var sizes: [String: String]?

    /// Nil while the tile keeps its own size.
    public func size(_ id: String) -> Size? { sizes?[id].flatMap(Size.init(rawValue:)) }
    public mutating func resize(_ id: String, _ size: Size) { sizes = (sizes ?? [:]).merging([id: size.rawValue]) { $1 } }

    public init(revision: Int = 0, order: [String] = HubHomeTiles.builtIn, hidden: [String] = HubHomeTiles.hiddenAtFirst, tiles: [Tile] = [],
                removed: [Tile] = [], canUndo: Bool = false) {
        self.revision = revision; self.order = order; self.hidden = hidden; self.tiles = tiles
        self.removed = removed; self.canUndo = canUndo
    }

    /// Every tile this app can draw, in order: ones it does not know are left
    /// out, and ones the list misses come at the end.
    public var known: [String] {
        let all = Set(Self.builtIn + Self.later).union(tiles.map(\.id))
        var seen = Set<String>()
        return (order + Self.builtIn + tiles.map(\.id)).filter { all.contains($0) && seen.insert($0).inserted }
    }

    public var shown: [String] {
        let hidden = Set(hidden)
        return known.filter { !hidden.contains($0) }
    }

    public func tile(_ id: String) -> Tile? { tiles.first { $0.id == id } }

    public mutating func show(_ id: String, _ visible: Bool) {
        hidden.removeAll { $0 == id }
        if !visible { hidden.append(id) }
    }

    /// Puts a tile where another one is. Returns its new place in `order`.
    @discardableResult public mutating func move(_ id: String, to target: String) -> Int? {
        var list = known
        guard id != target, let from = list.firstIndex(of: id), let to = list.firstIndex(of: target) else { return nil }
        list.remove(at: from)
        list.insert(id, at: to)
        order = list
        return to
    }

    /// Two to a row; a wide tile, or one left alone, takes the whole row.
    public static func rows(_ ids: [String], wide: (String) -> Bool) -> [[String]] {
        var rows: [[String]] = [], waiting: String?
        for id in ids {
            if wide(id) {
                if let first = waiting { rows.append([first]); waiting = nil }
                rows.append([id])
            } else if let first = waiting {
                rows.append([first, id])
                waiting = nil
            } else {
                waiting = id
            }
        }
        if let waiting { rows.append([waiting]) }
        return rows
    }
}

public enum HubHomeTilesChange: Equatable, Sendable {
    case hide(String), show(String), remove(String), restore(String), undo
    case move(String, to: Int)
    case size(String, HubHomeTiles.Size)
    /// The layout this phone kept by itself before HUB did.
    case carryOver(order: [String], hidden: [String])

    var command: [String: Any] {
        switch self {
        case .hide(let id): return ["action": "hide", "id": id]
        case .show(let id): return ["action": "show", "id": id]
        case .remove(let id): return ["action": "remove", "id": id]
        case .restore(let id): return ["action": "restore", "id": id]
        case .undo: return ["action": "undo"]
        case .move(let id, let index): return ["action": "move", "id": id, "to": index]
        case .size(let id, let size): return ["action": "size", "id": id, "size": size.rawValue]
        case .carryOver(let order, let hidden): return ["action": "import", "order": order, "hidden": hidden]
        }
    }
}

extension HubConversationAPI {
    /// The tiles now, or with `after`, as soon as they are no longer at that
    /// revision (HUB answers after 20 seconds in any case).
    public func homeTiles(after revision: Int? = nil) async throws -> HubHomeTiles {
        let data = try await requestData("api/hub/home-tiles", headers: ["x-hub-home-tiles": "1"],
                                         query: revision.map { [URLQueryItem(name: "after", value: String($0))] } ?? [],
                                         operationTimeout: revision == nil ? 15 : 35)
        return try JSONDecoder().decode(HubHomeTiles.self, from: data)
    }

    public func changeHomeTiles(_ change: HubHomeTilesChange) async throws -> HubHomeTiles {
        let data = try await requestData("api/hub/home-tiles", headers: ["x-hub-home-tiles": "1"],
                                         body: JSONSerialization.data(withJSONObject: change.command), operationTimeout: 15)
        return try JSONDecoder().decode(HubHomeTiles.self, from: data)
    }
}
