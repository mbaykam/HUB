import Foundation

/// Where the user is in their knowledge graph: what a search found, what they
/// look at now, and the way they came.
public struct HubBrainWalk: Equatable, Sendable {
    public private(set) var found: [HubHomeKnowledge.Node] = []
    /// The dot in the middle; nil while all found ones are shown together.
    public private(set) var focus: String?
    public private(set) var trail: [String] = []

    public init() {}

    public var isIdle: Bool { found.isEmpty && focus == nil }
    /// Among the found ones, not walked on from them.
    public var amongFound: Bool { !found.isEmpty && trail.isEmpty && (focus == nil || place != nil) }
    public var place: Int? { focus.flatMap { id in found.firstIndex { $0.id == id } } }

    public mutating func show(_ nodes: [HubHomeKnowledge.Node]) { found = nodes; focus = nil; trail = [] }

    /// Another one of the found ones.
    public mutating func turn(to id: String) {
        guard focus != id, found.contains(where: { $0.id == id }) else { return }
        focus = id; trail = []
    }

    /// On to a connected one. Where they have been already is a way back.
    public mutating func step(to id: String) {
        guard id != focus else { return }
        if let at = trail.lastIndex(of: id) { trail.removeSubrange(at...) }
        else if let from = focus ?? found.first?.id, from != id {
            trail.append(from)
            if trail.count > 40 { trail.removeFirst() }
        }
        focus = id
    }

    /// One step back; from the start, away from it all.
    public mutating func back() {
        if let last = trail.popLast() { focus = last } else { clear() }
    }

    public mutating func clear() { self = HubBrainWalk() }
}

/// Something next to a dot, and why it is there.
public struct HubBrainNeighbor: Identifiable, Equatable, Sendable {
    public enum Why: Equatable, Sendable { case linked, similar, inside }
    public let id: String
    public let title: String
    public let isChat: Bool
    public let why: Why
}

public extension HubHomeKnowledge {
    /// The graph calls a domain by its id with this in front.
    static let domainPrefix = "hub:"

    /// What a dot is connected to: linked notes, then chats, then notes about
    /// something similar. For a domain, what is inside it.
    func neighbors(of id: String, limit: Int = 30) -> [HubBrainNeighbor] {
        var seen: Set<String> = [id]
        func take(_ ids: [String], _ why: HubBrainNeighbor.Why) -> [HubBrainNeighbor] { listed(ids.filter { seen.insert($0).inserted }, why: why) }
        if id.hasPrefix(Self.domainPrefix) {
            let inside = graphForDomain(String(id.dropFirst(Self.domainPrefix.count)))?.nodes.map(\.id) ?? []
            return Array(take(inside, .inside).prefix(limit))
        }
        if let asset = assets?.first(where: { $0.id == id }) { return Array(take(asset.conversationIds, .linked).prefix(limit)) }
        let linked = take(edges.compactMap { $0.source == id ? $0.target : $0.target == id ? $0.source : nil }, .linked)
        let alike = take((similarities ?? []).sorted { $0.score > $1.score }
            .compactMap { $0.source == id ? $0.target : $0.target == id ? $0.source : nil }, .similar)
        return Array((linked.filter { !$0.isChat } + linked.filter(\.isChat) + alike).prefix(limit))
    }

    /// These records, as far as the graph has them.
    func listed(_ ids: [String], why: HubBrainNeighbor.Why = .linked) -> [HubBrainNeighbor] {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { id in
            byID[id].map { HubBrainNeighbor(id: id, title: $0.title ?? "Untitled", isChat: $0.kind == "conversation", why: why) }
        }
    }

    /// The most exact domain a note is in.
    func domain(of id: String) -> Domain? {
        let known = Dictionary((domains ?? []).filter { $0.status != "merged" }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mine = (memberships ?? []).filter { $0.nodeId == id }.compactMap { known[$0.domainId] }
        return mine.first { $0.parentId != nil } ?? mine.first
    }
}

/// A line or two of a note, around the words somebody searched for.
public enum HubBrainExcerpt {
    public static func text(_ content: String, around query: String = "", title: String = "", limit: Int = 170) -> String {
        var plain = Self.plain(content)
        // The title stands above it already.
        if !title.isEmpty, plain.hasPrefix(title) { plain = String(plain.dropFirst(title.count)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·"))) }
        guard plain.count > limit else { return plain }
        let words = [query.trimmingCharacters(in: .whitespacesAndNewlines)] + query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 }
        let searched = HubSearchMatch.dotted(plain)
        let hit = words.lazy.filter { !$0.isEmpty }.compactMap { searched.range(of: HubSearchMatch.dotted($0), options: [.caseInsensitive, .diacriticInsensitive]) }.first
        let before = hit.map { max(0, searched.distance(from: searched.startIndex, to: $0.lowerBound) - 50) } ?? 0
        var start = plain.index(plain.startIndex, offsetBy: before)
        if start > plain.startIndex, let space = plain[start...].firstIndex(of: " ") { start = plain.index(after: space) }
        let end = plain.index(start, offsetBy: limit, limitedBy: plain.endIndex) ?? plain.endIndex
        var cut = plain[start..<end]
        if end < plain.endIndex, let space = cut.lastIndex(of: " ") { cut = cut[..<space] }
        return (start > plain.startIndex ? "…" : "") + String(cut) + (end < plain.endIndex ? "…" : "")
    }

    /// The note without its own title on top, for a page that shows the title already.
    public static func body(_ content: String, title: String) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeSubrange(...end) }
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[first].hasPrefix("# "),
              lines[first].dropFirst(2).trimmingCharacters(in: .whitespaces) == title else { return content }
        return lines[(first + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// Without the marks of Markdown, in one line. A dot stands between the
    /// parts of a list and after a heading.
    static func plain(_ content: String) -> String {
        var lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeSubrange(...end) }
        let kept = lines.compactMap { line -> (text: String, apart: Bool)? in
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("Source:") || text.hasPrefix("|--") { return nil }
            let whole = text
            text = text.replacingOccurrences(of: #"^(#{1,6}|>|[-*+]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            let apart = text != whole
            text = text.replacingOccurrences(of: #"!?\[\[(?:[^\]|]*\|)?([^\]]*)\]\]"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
            return text.isEmpty ? nil : (text, apart)
        }
        var out = ""
        for (at, line) in kept.enumerated() {
            if at > 0 { out += (line.apart || kept[at - 1].apart) && !(out.last.map { ".!?:…".contains($0) } ?? false) ? " · " : " " }
            out += line.text
        }
        return out
    }
}
