import Foundation

/// The assistant's tools as a person reads them: grouped by what they are for,
/// with a plain name and one line, from the catalogue HUB sends.
public struct HubToolList: Equatable {
    public struct Tool: Equatable, Identifiable {
        public let name: String
        public let title: String
        public let summary: String
        public let detail: String
        public var id: String { name }
    }

    public enum Area: String, CaseIterable {
        case web = "Web and research", knowledge = "Memory and Knowledge", plans = "Plans and reminders"
        case phone = "Your iPhone", computer = "Your PC", chats = "Chats and helpers", other = "More"

        public var icon: String {
            switch self {
            case .web: return "globe"
            case .knowledge: return "circle.hexagongrid"
            case .plans: return "calendar"
            case .phone: return "iphone"
            case .computer: return "desktopcomputer"
            case .chats: return "bubble.left.and.bubble.right"
            case .other: return "square.grid.2x2"
            }
        }
    }

    public struct Section: Equatable, Identifiable {
        public let area: Area
        public let tools: [Tool]
        public var id: String { area.rawValue }
    }

    public let sections: [Section]
    public var count: Int { sections.reduce(0) { $0 + $1.tools.count } }

    public init(_ catalog: HubToolCatalog, search: String = "") {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        // Old tool names and tools HUB cannot run now would only confuse.
        let usable = catalog.tools.filter { $0.isRegistered && !$0.isRetired }.map(Self.tool).filter {
            query.isEmpty || "\($0.title) \($0.name) \($0.detail)".localizedCaseInsensitiveContains(query)
        }
        let groups = Dictionary(grouping: usable) { Self.area($0.name) }
        sections = Area.allCases.compactMap { area in
            guard let tools = groups[area] else { return nil }
            return Section(area: area, tools: tools.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }
    }

    private static func tool(_ tool: HubToolCatalog.Tool) -> Tool {
        let detail = tool.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return Tool(name: tool.name, title: title(tool.name), summary: firstSentence(detail), detail: detail)
    }

    private static func words(_ name: String) -> [String] {
        // "mcp__server__do_this" is one tool of a connected service.
        let own = name.components(separatedBy: "__").last ?? name
        return own.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func title(_ name: String) -> String {
        var parts = words(name)
        if parts.count > 1, parts[0] == "hub" { parts.removeFirst() }
        let text = parts.joined(separator: " ")
        return text.isEmpty ? name : text.prefix(1).uppercased() + text.dropFirst()
    }

    static func firstSentence(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let sentence = line.range(of: ". ").map { String(line[..<$0.lowerBound]) + "." } ?? line
        return sentence.count > 140 ? String(sentence.prefix(139)) + "…" : sentence
    }

    static func area(_ name: String) -> Area {
        let parts = Set(words(name))
        func has(_ keys: String...) -> Bool { !parts.isDisjoint(with: keys) }
        if has("phone", "camera", "location", "health", "screen", "iphone") { return .phone }
        if has("chat", "chats", "conversation", "conversations", "thread", "project", "projects", "delegate", "agent", "agents", "helper", "helpers") { return .chats }
        if has("memory", "knowledge", "note", "notes", "skill", "skills", "history", "recall", "bookmark") && !has("browser") { return .knowledge }
        if has("planner", "goal", "goals", "automation", "automations", "routine", "schedule", "reminder", "calendar", "plan", "todo") { return .plans }
        if has("web", "browser", "search", "research", "fetch", "url", "image") { return .web }
        if has("computer", "windows", "bash", "shell", "exec", "command", "file", "files", "read", "write", "edit", "glob", "grep", "desktop", "app", "apps", "terminal") { return .computer }
        return .other
    }
}