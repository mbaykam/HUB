import Foundation

/// One conversation in the lists: a quick chat, or a thread of a project.
public struct HubThread: Decodable, Identifiable, Equatable, Sendable {
    public enum State: String, Decodable, Sendable { case idle, working, waiting, failed }

    public let sessionId: String
    public var title: String
    public var updatedAt: Double
    /// Missing for a quick chat.
    public var projectId: String?
    public var state: State
    public var unread: Bool
    public var pinned: Bool
    public var archived: Bool
    /// The user marked this work as done.
    public var resolved = false
    /// The tool it uses right now.
    public var doing: String?
    /// The user started it on the project, and its result is still to come back.
    public var started = false
    /// The last message in one line, and whether the user wrote it.
    public var line: String?
    public var lineRole: String?
    /// The words a search found in it.
    public var snippet: String?
    public var id: String { sessionId }

    public init(sessionId: String, title: String, updatedAt: Double, projectId: String? = nil, state: State = .idle,
                unread: Bool = false, pinned: Bool = false, archived: Bool = false, line: String? = nil, snippet: String? = nil) {
        self.sessionId = sessionId; self.title = title; self.updatedAt = updatedAt; self.projectId = projectId
        self.state = state; self.unread = unread; self.pinned = pinned; self.archived = archived
        self.line = line; self.snippet = snippet
    }

    private enum Key: String, CodingKey {
        case sessionId, title, updatedAt, projectId, state, unread, pinned, archived, resolved, doing, started, line, lineRole, snippet
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        sessionId = try values.decode(String.self, forKey: .sessionId)
        guard HubVoiceAPI.validID(sessionId) else { throw HubAttachmentError.invalidResponse }
        title = (try? values.decode(String.self, forKey: .title)) ?? ""
        updatedAt = (try? values.decode(Double.self, forKey: .updatedAt)) ?? 0
        projectId = try? values.decode(String.self, forKey: .projectId)
        // A state this app does not know yet stays quiet.
        state = (try? values.decode(State.self, forKey: .state)) ?? .idle
        unread = (try? values.decode(Bool.self, forKey: .unread)) ?? false
        pinned = (try? values.decode(Bool.self, forKey: .pinned)) ?? false
        archived = (try? values.decode(Bool.self, forKey: .archived)) ?? false
        resolved = (try? values.decode(Bool.self, forKey: .resolved)) ?? false
        doing = try? values.decode(String.self, forKey: .doing)
        started = (try? values.decode(Bool.self, forKey: .started)) ?? false
        line = try? values.decode(String.self, forKey: .line)
        lineRole = try? values.decode(String.self, forKey: .lineRole)
        snippet = try? values.decode(String.self, forKey: .snippet)
    }
}

public struct HubThreadList: Decodable, Sendable {
    public let threads: [HubThread]
    /// Some older chats still miss their line and state; ask again soon.
    public let partial: Bool
    /// The new chat a copy made.
    public let sessionId: String?

    public init(threads: [HubThread], partial: Bool = false, sessionId: String? = nil) {
        self.threads = threads; self.partial = partial; self.sessionId = sessionId
    }

    private struct Row: Decodable {
        let thread: HubThread?
        init(from decoder: Decoder) throws { thread = try? HubThread(from: decoder) }
    }
    private enum Key: String, CodingKey { case threads, partial, sessionId }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        var seen: Set<String> = []
        // One row that cannot be read does not hide the others.
        threads = try values.decode([Row].self, forKey: .threads).compactMap(\.thread).filter { seen.insert($0.sessionId).inserted }
        partial = (try? values.decode(Bool.self, forKey: .partial)) ?? false
        sessionId = try? values.decode(String.self, forKey: .sessionId)
    }
}

public enum HubThreadChange: Equatable, Sendable {
    case rename(String, String)
    case pin(String, Bool)
    case unread(String, Bool)
    case archive(String, Bool)
    /// Closes a piece of work, or opens it again.
    case resolve(String, Bool)
    /// nil takes it out of its project.
    case move(String, String?)
    case copy(String)
    case stop(String)

    var command: [String: Any] {
        switch self {
        case .rename(let id, let title): return ["action": "rename", "sessionId": id, "title": title]
        case .pin(let id, let pinned): return ["action": "pin", "sessionId": id, "pinned": pinned]
        case .unread(let id, let unread): return ["action": "unread", "sessionId": id, "unread": unread]
        case .archive(let id, let archived): return ["action": "archive", "sessionId": id, "archived": archived]
        case .resolve(let id, let resolved): return ["action": "resolve", "sessionId": id, "resolved": resolved]
        case .move(let id, let project): return ["action": "move", "sessionId": id, "projectId": project.map { $0 as Any } ?? NSNull()]
        case .copy(let id): return ["action": "copy", "sessionId": id]
        case .stop(let id): return ["action": "stop", "sessionId": id]
        }
    }

    /// What the list looks like before HUB has answered.
    public func applied(to threads: [HubThread]) -> [HubThread] {
        func edit(_ id: String, _ change: (inout HubThread) -> Void) -> [HubThread] {
            threads.map { thread in
                guard thread.sessionId == id else { return thread }
                var next = thread
                change(&next)
                return next
            }
        }
        switch self {
        case .rename(let id, let title): return edit(id) { $0.title = title }
        case .pin(let id, let pinned): return edit(id) { $0.pinned = pinned }
        case .unread(let id, let unread): return edit(id) { $0.unread = unread }
        case .archive(let id, let archived): return edit(id) { $0.archived = archived }
        case .resolve(let id, let resolved): return edit(id) { $0.resolved = resolved; if resolved { $0.unread = false } }
        case .move(let id, let project): return edit(id) { $0.projectId = project }
        case .copy, .stop: return threads
        }
    }
}

/// This HUB has no list of threads yet.
struct HubThreadsMissing: Error {}

/// HUB said no, in a sentence the user can read.
public struct HubThreadFailure: LocalizedError, Equatable {
    public let reason: String
    init(answer: Data) {
        struct Answer: Decodable { let detail: String? }
        let text = (try? JSONDecoder().decode(Answer.self, from: answer))?.detail ?? ""
        reason = text.contains(" ") ? String(text.prefix(240)) : "HUB could not do this. Try again."
    }
    public var errorDescription: String? { reason }
}

/// Threads and projects put in the order the lists show them.
public struct HubThreadShelf {
    public let threads: [HubThread]
    public let projects: [HubProject]
    public let mainID: String?
    private let known: Set<String>

    public init(threads: [HubThread], projects: [HubProject], mainID: String?) {
        self.threads = threads; self.projects = projects; self.mainID = mainID
        known = Set(projects.map(\.id))
    }

    /// The ongoing conversation with the assistant.
    public var main: HubThread? { threads.first { $0.sessionId == mainID } }

    public func quickChats(archived: Bool = false) -> [HubThread] {
        ordered(threads.filter { project(of: $0) == nil && $0.sessionId != mainID && $0.archived == archived })
    }

    public func threads(in projectID: String, archived: Bool = false) -> [HubThread] {
        ordered(threads.filter { $0.projectId == projectID && $0.sessionId != mainID && $0.archived == archived })
    }

    /// Every chat that is not put away, those of projects too, newest first.
    public var allChats: [HubThread] {
        threads.filter { !$0.archived && $0.sessionId != mainID && project(of: $0)?.archived != true }.sorted { ($0.updatedAt, $0.sessionId) > ($1.updatedAt, $1.sessionId) }
    }

    /// What was last talked about in a project, or in one inside it.
    public func latest(in projectID: String) -> HubThread? {
        let ids = family(of: projectID)
        return threads.filter { !$0.archived && ids.contains($0.projectId ?? "") && $0.updatedAt > 0 }.max { $0.updatedAt < $1.updatedAt }
    }

    /// The project and those inside it.
    private func family(of projectID: String) -> Set<String> {
        var ids: Set<String> = [], next = [projectID]
        while let id = next.popLast() {
            guard ids.insert(id).inserted else { continue }
            next += inner(of: id).map(\.id)
        }
        return ids
    }

    /// Everything put away, wherever it was.
    public var archivedThreads: [HubThread] { ordered(threads.filter { $0.archived && $0.sessionId != mainID }) }
    public var archivedProjects: [HubProject] { projects.filter { $0.archived == true } }

    /// Projects that are not inside another one, pinned ones first, else in the user's own order.
    public var topProjects: [HubProject] { pinnedFirst(projects.filter { parent(of: $0) == nil && $0.archived != true }) }

    public func inner(of projectID: String) -> [HubProject] {
        pinnedFirst(projects.filter { $0.parentId == projectID && $0.id != projectID && $0.archived != true })
    }

    public func parent(of project: HubProject) -> HubProject? {
        guard let id = project.parentId, id != project.id else { return nil }
        return projects.first { $0.id == id }
    }

    public func project(of thread: HubThread) -> HubProject? {
        guard let id = thread.projectId, known.contains(id) else { return nil }
        return projects.first { $0.id == id }
    }

    /// Where a thread can go: "Chapter 2 · Thesis" for a project inside another.
    public var places: [(project: HubProject, name: String)] {
        topProjects.flatMap { top -> [(project: HubProject, name: String)] in
            var out = [(project: top, name: top.name)]
            var next = inner(of: top.id), seen: Set<String> = [top.id]
            while !next.isEmpty {
                let project = next.removeFirst()
                guard seen.insert(project.id).inserted else { continue }
                out.append((project, "\(project.name) · \(parent(of: project)?.name ?? top.name)"))
                next = inner(of: project.id) + next
            }
            return out
        }
    }

    /// What a project's row tells about its threads, and those of the projects inside it.
    public func summary(of projectID: String) -> (state: HubThread.State, unread: Int, failed: String?) {
        let ids = family(of: projectID)
        let own = threads.filter { !$0.archived && ids.contains($0.projectId ?? "") }
        // What needs the user goes before what runs by itself.
        let state = [HubThread.State.waiting, .working, .failed].first { value in own.contains { $0.state == value } } ?? .idle
        return (state, own.filter(\.unread).count, own.first { $0.state == .failed }?.title)
    }

    /// Projects and threads whose name has every word, archived ones too.
    /// `found` are HUB's own matches, which also look inside the messages.
    public func search(_ query: String, found: [HubThread] = []) -> (projects: [HubProject], threads: [HubThread]) {
        let words = Self.plain(query).split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return ([], []) }
        func matches(_ text: String) -> Bool {
            let text = Self.plain(text)
            return words.allSatisfy { text.contains($0) }
        }
        let inside = Dictionary(found.map { ($0.sessionId, $0.snippet) }, uniquingKeysWith: { first, _ in first })
        var hits = threads.filter { matches($0.title) }.map { thread -> HubThread in
            var hit = thread
            hit.snippet = inside[thread.sessionId] ?? nil
            return hit
        }
        let named = Set(hits.map(\.sessionId))
        hits += found.filter { !named.contains($0.sessionId) }
        return (projects.filter { matches($0.name) }, hits)
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ı", with: "i")
    }

    private func ordered(_ threads: [HubThread]) -> [HubThread] {
        threads.sorted { ($0.pinned ? 1 : 0, $0.updatedAt, $0.sessionId) > ($1.pinned ? 1 : 0, $1.updatedAt, $1.sessionId) }
    }

    private func pinnedFirst(_ projects: [HubProject]) -> [HubProject] {
        projects.filter { $0.pinned == true } + projects.filter { $0.pinned != true }
    }

    /// The same rows from what an older HUB can tell.
    static func older(recent: [HubConversationChoice], titles: [String: HubConversationChoice], snapshot: HubProjectsSnapshot,
                      pinned: [String], archived: [String], work: HubHomeWork?) -> [HubThread] {
        var projectOf: [String: String] = [:]
        for project in snapshot.projects {
            for id in project.sessionIds + [project.threadSessionId].compactMap({ $0 }) { projectOf[id] = project.id }
        }
        var choices: [String: HubConversationChoice] = [:]
        for id in Array(projectOf.keys) + pinned + archived + [snapshot.main?.threadSessionId].compactMap({ $0 }) { choices[id] = titles[id] }
        for chat in recent { choices[chat.sessionId] = chat }
        let pins = Set(pinned), away = Set(archived)
        return choices.values.map { chat in
            let item = work?.byId[chat.sessionId]
            return HubThread(sessionId: chat.sessionId, title: chat.title, updatedAt: chat.updatedAt, projectId: projectOf[chat.sessionId],
                             state: item?.running == true ? .working : item?.failed == true ? .failed : .idle,
                             pinned: pins.contains(chat.sessionId), archived: away.contains(chat.sessionId))
        }
    }
}

public extension HubConversationAPI {
    private static let threadHeaders = ["x-hub-projects": "1"]
    private static let threadBytes = 8_388_608

    /// Every chat, archived ones too; nil from a HUB that has no such list yet.
    func threads() async throws -> HubThreadList? {
        do {
            let data = try await requestData("api/hub/threads", headers: Self.threadHeaders, maxBytes: Self.threadBytes)
            return try JSONDecoder().decode(HubThreadList.self, from: data)
        } catch is HubThreadsMissing { return nil }
    }

    /// Chats whose name or messages have these words.
    func findThreads(_ query: String) async throws -> [HubThread] {
        let text = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return [] }
        var headers = Self.threadHeaders
        headers["x-hub-thread-query"] = encoded
        let data = try await requestData("api/hub/threads", headers: headers, maxBytes: Self.threadBytes, operationTimeout: 30)
        return try JSONDecoder().decode(HubThreadList.self, from: data).threads
    }

    func changeThread(_ change: HubThreadChange) async throws -> HubThreadList {
        let body = try JSONSerialization.data(withJSONObject: change.command)
        let data = try await requestData("api/hub/threads", headers: Self.threadHeaders, body: body, maxBytes: Self.threadBytes, operationTimeout: 30)
        return try JSONDecoder().decode(HubThreadList.self, from: data)
    }

    /// The list for a HUB without one, put together from its other lists.
    func olderThreads(_ snapshot: HubProjectsSnapshot) async throws -> HubThreadList {
        let recent = try await list().conversations
        let pinned = (try? await chatBookmarks())?.sessionIds ?? []
        let archived = (try? await archivedSessionIDs()) ?? []
        let titles = (try? await workspaceChatTitles()) ?? [:]
        let work = try? await workActivity()
        return HubThreadList(threads: HubThreadShelf.older(recent: recent, titles: titles, snapshot: snapshot, pinned: pinned,
                                                           archived: archived, work: work))
    }

    /// The same change on a HUB without the list. Marking as unread and copying need the newer one.
    func changeOlderThread(_ change: HubThreadChange) async throws {
        switch change {
        case .rename(let id, let title): _ = try await renameChat(sessionID: id, title: title)
        case .pin(let id, let pinned): _ = try await setChatPinned(sessionID: id, pinned: pinned)
        case .archive(let id, true): _ = try await archiveWorkspaceSession(id)
        case .archive(let id, false): _ = try await unarchive(id)
        case .move(let id, let project?): _ = try await changeProject(.add(id: project, sessionID: id))
        case .move(let id, nil): _ = try await changeProject(.detach(sessionID: id))
        case .stop(let id): try await cancelChat(sessionID: id)
        case .unread, .copy, .resolve: throw HubThreadsMissing()
        }
    }
}

/// New chats that were opened but not used yet, one per project and one outside
/// them. The next tap on the assistant opens the same one again, so chats
/// nobody wrote in never pile up.
public final class HubUnusedChats {
    private static let key = "hub.chats.unused"
    private let defaults: UserDefaults
    private var ids: [String: String]
    /// Chats started with words already in them: not offered again.
    private var once: [String: String] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ids = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    /// The unused chat of this place, or a new one. `fresh` makes one beside it.
    public func open(in projectID: String?, fresh: Bool = false) -> String {
        if !fresh, let id = ids[projectID ?? ""] { return id }
        let id = "session-" + UUID().uuidString.lowercased()
        if fresh { once[id] = projectID ?? ""; return id }
        ids[projectID ?? ""] = id
        save()
        return id
    }

    public func isUnused(_ id: String) -> Bool { once[id] != nil || ids.values.contains(id) }

    public func projectID(of id: String) -> String? {
        let place = once[id] ?? ids.first { $0.value == id }?.key
        return place?.isEmpty == false ? place : nil
    }

    public func used(_ id: String) {
        once[id] = nil
        guard isUnused(id) else { return }
        ids = ids.filter { $0.value != id }
        save()
    }

    private func save() { defaults.set(ids, forKey: Self.key) }
}
