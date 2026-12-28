import Foundation

/// What a model is told before a chat, taken from the request HUB last sent.
public struct HubModelTold: Equatable, Sendable {
    /// The instructions, cut where a new heading starts.
    public struct Part: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let text: String
    }
    public let model: String
    public let parts: [Part]
    public let toolCount: Int
    public let toolBytes: Int
    public let messageCount: Int

    /// About four letters make one token.
    public static func tokens(_ letters: Int) -> Int { (letters + 3) / 4 }
    public var instructionTokens: Int { Self.tokens(parts.reduce(0) { $0 + $1.text.count }) }
    public var toolTokens: Int { Self.tokens(toolBytes) }

    public init?(json: String) {
        guard let request = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        let system: String
        if let text = request["system"] as? String { system = text }
        else if let blocks = request["system"] as? [[String: Any]] { system = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n\n") }
        else { return nil }
        let tools = request["tools"] as? [Any] ?? []
        model = request["model"] as? String ?? (request["config"] as? [String: Any])?["model"] as? String ?? ""
        toolCount = tools.count
        toolBytes = tools.isEmpty ? 0 : (try? JSONSerialization.data(withJSONObject: tools))?.count ?? 0
        messageCount = (request["messages"] as? [Any])?.count ?? 0
        parts = Self.split(system)
    }

    static func split(_ system: String) -> [Part] {
        var out: [Part] = [], title = "", lines: [Substring] = [], fenced = false
        func close() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || !title.isEmpty { out.append(Part(id: out.count, title: title, text: text)) }
        }
        for line in system.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") { fenced.toggle() }
            if !fenced, line.hasPrefix("# ") {
                close()
                title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                lines = []
            } else { lines.append(line) }
        }
        close()
        return out
    }
}
