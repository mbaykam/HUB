import Foundation

/// A thread the main chat of a project started for a piece of work.
public struct HubStartedThread: Codable, Equatable, Identifiable, Sendable {
    public let sessionId: String
    public let title: String?
    public var id: String { sessionId }

    public init(sessionId: String, title: String?) {
        self.sessionId = sessionId
        self.title = title
    }

    var valid: HubStartedThread? { HubVoiceAPI.validID(sessionId) ? self : nil }
}

/// Which replies present work that came back from a thread.
public enum HubThreadOrigins {
    /// The role of the line that stands before such a reply. Its text is the thread's id.
    public static let role = "thread"
    static let plugin = "hub-background-result"

    static func sessionID(in note: String) -> String? {
        let words = note.prefix { !$0.isNewline }.split(separator: " ")
        guard words.count == 2, words[0] == "HUB_BACKGROUND_RESULT", HubVoiceAPI.validID(String(words[1])) else { return nil }
        return String(words[1])
    }

    /// The thread behind each such turn.
    public static func byTurn(_ messages: [HubChatMessage]) -> [Int: String] {
        var out: [Int: String] = [:]
        var from: (id: String, turn: Int?)?
        for message in messages {
            if message.role == role { from = (message.text, nil); continue }
            guard message.role == "assistant", let turn = message.turn, let source = from else {
                if message.role == "user" { from = nil }
                continue
            }
            if let known = source.turn, known != turn { from = nil; continue }
            from = (source.id, turn)
            out[turn] = source.id
        }
        return out
    }
}

/// What was made in a project and what was found online for it.
public struct HubProjectWork: Decodable, Equatable, Sendable {
    public struct Made: Decodable, Identifiable, Equatable, Sendable {
        public enum Kind: String, Decodable, Sendable { case app, model, file }
        public let id: String
        public let kind: Kind
        public let title: String
        public let at: Double
        /// The thread it was made in; unknown for a file.
        public let sessionId: String?
        /// Where a file is inside the project's folder.
        public let path: String?
        public let bytes: Int?
        /// A model's newest version, an app's letter and colour.
        public let version: Int?
        public let icon: String?
        public let color: String?

        public var isPicture: Bool {
            kind == .file && ["png", "jpg", "jpeg", "heic", "webp", "gif"].contains((title as NSString).pathExtension.lowercased())
        }
    }

    public struct Found: Decodable, Identifiable, Equatable, Sendable {
        public let title: String
        public let url: URL
        public let site: String
        public let at: Double
        public let sessionId: String?
        public let image: URL?
        public let price: String?
        public var id: URL { url }
    }

    public let made: [Made]
    public let found: [Found]
    public let files: Int

    private struct Row<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
    private enum Key: String, CodingKey { case made, found, files }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        var seen: Set<String> = [], links: Set<URL> = []
        // One entry this app cannot read does not hide the others.
        made = try values.decode([Row<Made>].self, forKey: .made).compactMap(\.value).filter { seen.insert($0.kind.rawValue + $0.id).inserted }
        found = try values.decode([Row<Found>].self, forKey: .found).compactMap(\.value)
            .filter { ["http", "https"].contains($0.url.scheme?.lowercased() ?? "") && links.insert($0.url).inserted }
        files = (try? values.decode(Int.self, forKey: .files)) ?? 0
    }
}

/// A project inside another one, in the order a list shows them.
public struct HubNestedProject: Identifiable, Equatable {
    public let project: HubProject
    /// 1 right inside, 2 one deeper.
    public let depth: Int
    public var id: String { project.id }

    public static func == (a: HubNestedProject, b: HubNestedProject) -> Bool { a.id == b.id && a.depth == b.depth }
}

public extension HubThreadShelf {
    /// Everything inside a project, each one right under its own parent.
    func below(_ projectID: String) -> [HubNestedProject] {
        var out: [HubNestedProject] = [], seen: Set<String> = [projectID]
        func add(_ id: String, _ depth: Int) {
            for project in inner(of: id) where seen.insert(project.id).inserted {
                out.append(HubNestedProject(project: project, depth: depth))
                if depth < 4 { add(project.id, depth + 1) }
            }
        }
        add(projectID, 1)
        return out
    }

    /// The work of a project: its threads without the chat that leads it.
    func work(in project: HubProject, archived: Bool = false) -> [HubThread] {
        threads(in: project.id, archived: archived).filter { $0.sessionId != project.threadSessionId }
    }
}

public extension HubConversationAPI {
    func projectWork(_ projectID: String) async throws -> HubProjectWork {
        let data = try await requestData("api/hub/project-work", headers: ["x-hub-projects": "1", "x-hub-channel": projectID],
                                         maxBytes: 4_194_304, operationTimeout: 45)
        return try JSONDecoder().decode(HubProjectWork.self, from: data)
    }
}
