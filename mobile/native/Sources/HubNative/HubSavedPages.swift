import Foundation

/// The pages the phone keeps a copy of, so each one opens with its last content
/// (also without a connection) while HUB sends the current one.
/// Running work, helpers and approvals are left out on purpose: an old copy of
/// those would claim something is still going on.
public enum HubSavedPage: String, CaseIterable, Sendable {
    case knowledge, planner, usage, markets, projects, schedule, bookmarks
    case assistant, models, tools, instructions, knowledgeSettings, mail, apps, threads, skills

    private var path: String {
        switch self {
        case .knowledge, .knowledgeSettings: return "api/hub/memory"
        case .planner: return "api/hub/planner"
        case .usage: return "minke/api/usage"
        case .markets: return "api/hub/markets"
        case .projects: return "api/hub/projects"
        case .schedule: return "api/hub/schedule"
        case .bookmarks: return "hub/bookmarks"
        case .assistant: return "api/hub/characters"
        case .models: return "api/hub/models"
        case .tools: return "api/hub/tools"
        case .instructions: return "api/hub/instructions"
        case .mail: return "api/hub/mail"
        case .apps: return "api/hub/apps"
        case .threads: return "api/hub/threads"
        case .skills: return "api/hub/skills"
        }
    }

    /// The page a request reads, or nil when its answer is not kept. A change
    /// (`isChange`) is kept only where HUB answers with the whole page again.
    static func page(path: String, query: [URLQueryItem], isChange: Bool) -> HubSavedPage? {
        let view = query.first { $0.name == "view" }?.value
        let page: HubSavedPage?
        if path == HubSavedPage.knowledge.path {
            page = view == "graph" && query.count == 1 ? .knowledge : query.isEmpty ? .knowledgeSettings : nil
        } else {
            page = query.isEmpty ? allCases.first { $0.path == path } : nil
        }
        guard isChange else { return page }
        switch page {
        case .planner, .schedule, .bookmarks, .threads, .skills: return page
        default: return nil
        }
    }
}

/// One file per HUB address and page in the app's caches folder, readable only
/// after the phone was unlocked once. Signing out removes them all.
struct HubSavedPages {
    static let maxBytes = 4 * 1_024 * 1_024
    private static let queue = DispatchQueue(label: "hub.saved-pages", qos: .utility)

    let origin: URL
    var folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("hub-pages", isDirectory: true)

    /// The app's sample data lives at an address that cannot exist; it is never kept.
    private var keeps: Bool { origin.host?.hasSuffix(".invalid") != true }

    func url(_ page: HubSavedPage) -> URL {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in (origin.absoluteString + "\n" + page.rawValue).utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return folder.appendingPathComponent(String(hash, radix: 16) + ".json")
    }

    func read(_ page: HubSavedPage) -> Data? {
        guard keeps, let data = try? Data(contentsOf: url(page)), data.count <= Self.maxBytes else { return nil }
        return data
    }

    func write(_ data: Data, for page: HubSavedPage) {
        guard keeps, data.count <= Self.maxBytes else { return }
        let url = url(page), folder = folder
        Self.queue.async {
            // Pages are read far more often than they change.
            if (try? Data(contentsOf: url)) == data { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: url, options: [.atomic])
            #endif
        }
    }

    func clear() {
        let folder = folder
        Self.queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    /// Waits for the writes so far; for tests.
    static func settle() { queue.sync {} }
}

public extension HubConversationAPI {
    /// What this page showed last time, or nil when nothing usable is saved.
    func saved<Value: Decodable>(_ page: HubSavedPage, as type: Value.Type = Value.self) -> Value? {
        savedPages.read(page).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// The same, read and decoded away from the screen, for the large pages.
    func savedInBackground<Value: Decodable & Sendable>(_ page: HubSavedPage, as type: Value.Type = Value.self) async -> Value? {
        let pages = savedPages
        return await Task.detached(priority: .userInitiated) {
            pages.read(page).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }.value
    }

    /// Forgets every saved page, e.g. after signing out.
    func forgetSavedPages() { savedPages.clear() }
}

public extension HubConversationAPI {
    /// Chats with the pinned ones on top, in the order they were pinned.
    static func pinnedFirst(_ chats: [HubConversationChoice], pinned: [String]) -> [HubConversationChoice] {
        let place = Dictionary(pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let top = chats.filter { place[$0.sessionId] != nil }.sorted { place[$0.sessionId, default: 0] < place[$1.sessionId, default: 0] }
        return top + chats.filter { place[$0.sessionId] == nil }
    }
}
