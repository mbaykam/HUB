import SwiftUI
import HubNative

/// The list of all chats, with what can be done to them. One for the whole
/// app: the projects panel, a project's page and an open chat share it.
@MainActor
final class HubThreadsModel: ObservableObject {
    static let shared = HubThreadsModel()

    struct Undo: Identifiable {
        let id = UUID()
        let text: String
        let action: () async -> Void
    }

    @Published private(set) var threads: [HubThread]?
    /// This HUB can also copy chats and mark them as unread.
    @Published private(set) var complete = true
    @Published private(set) var failed = false
    @Published var notice: String?
    @Published private(set) var undo: Undo?
    /// What HUB found inside messages for the words being searched.
    @Published private(set) var found: [HubThread] = []

    private weak var api: HubConversationAPI?
    /// Grows with every change, so an answer from before it does not undo it.
    private var version = 0
    /// Counts the questions to HUB: an answer never replaces that of a later question.
    private var asked = 0
    private var shown = 0
    private var partial = false

    /// What the lists showed last time, until HUB answers.
    func restore(_ api: HubConversationAPI) {
        guard self.api !== api else { return }
        reset()
        self.api = api
        threads = api.saved(.threads, as: HubThreadList.self)?.threads.map { thread in
            // An old copy does not know what is running now.
            var quiet = thread
            quiet.state = .idle
            return quiet
        }
    }

    func reset() {
        api = nil
        threads = nil
        complete = true
        failed = false
        notice = nil
        undo = nil
        found = []
        partial = false
        version += 1
    }

    func load(_ api: HubConversationAPI, projects: HubProjectsSnapshot?) async {
        restore(api)
        let started = version
        asked += 1
        let question = asked
        do {
            let list: HubThreadList
            if let value = try await api.threads() {
                list = value
                if !complete { complete = true }
            } else {
                guard let projects else { return }
                list = try await api.olderThreads(projects)
                if complete { complete = false }
            }
            guard self.api === api, version == started, question > shown, !Task.isCancelled else { return }
            shown = question
            show(list)
        } catch {
            if self.api === api, !Task.isCancelled { failed = true }
        }
    }

    /// Current while a list is on screen: often while something runs, else slowly.
    func follow(_ api: HubConversationAPI, projects: () -> HubProjectsSnapshot?) async {
        while !Task.isCancelled {
            await load(api, projects: projects())
            // An older HUB needs several requests for one list, so it is asked less often.
            let working = threads?.contains(where: { $0.state == .working }) == true
            let busy = complete && (partial || working)
            do { try await Task.sleep(nanoseconds: busy ? 3_000_000_000 : 15_000_000_000) } catch { return }
        }
    }

    private func show(_ list: HubThreadList) {
        partial = list.partial
        if failed { failed = false }
        if threads != list.threads { withAnimation(.easeInOut(duration: 0.2)) { threads = list.threads } }
        for thread in list.threads where HubNewChats.shared.isUnused(thread.sessionId) { HubNewChats.shared.used(thread.sessionId) }
    }

    /// Shows the change at once and puts it back when HUB says no. Returns the
    /// new chat of a copy.
    @discardableResult
    func change(_ change: HubThreadChange, projects: HubProjectsSnapshot? = nil) async -> String? {
        guard let api else {
            notice = String(localized: "Not connected. Try again when your PC is reachable.")
            return nil
        }
        version += 1
        let mine = version, before = threads
        notice = nil
        if let threads { withAnimation(.easeInOut(duration: 0.25)) { self.threads = change.applied(to: threads) } }
        do {
            var copy: String?
            if complete {
                let list = try await api.changeThread(change)
                copy = list.sessionId
                if self.api === api, version == mine { show(list) }
            } else {
                try await api.changeOlderThread(change)
                if self.api === api, let projects { await load(api, projects: projects) }
            }
            if case .archive(let id, true) = change, self.api === api {
                let title = before?.first { $0.sessionId == id }?.title ?? ""
                offerUndo(title) { [weak self] in await self?.change(.archive(id, false), projects: projects) }
            }
            return copy
        } catch {
            guard self.api === api else { return nil }
            if version == mine { withAnimation(.easeInOut(duration: 0.25)) { threads = before } }
            notice = (error as? HubThreadFailure)?.reason ?? String(localized: "That did not work. Check the connection and try again.")
            return nil
        }
    }

    /// "Archived … Undo" for a few seconds.
    func offerUndo(_ title: String, _ action: @escaping () async -> Void) {
        let offer = Undo(text: title.isEmpty ? String(localized: "Archived") : String(localized: "Archived “\(title)”"), action: action)
        withAnimation(.easeOut(duration: 0.2)) { undo = offer }
        Task {
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if undo?.id == offer.id { withAnimation(.easeOut(duration: 0.2)) { undo = nil } }
        }
    }

    func takeUndo() {
        guard let offer = undo else { return }
        withAnimation(.easeOut(duration: 0.2)) { undo = nil }
        Task { await offer.action() }
    }

    /// The user has the chat in front of them, or just left it.
    func read(_ id: String) {
        guard complete, let api, !HubNewChats.shared.isUnused(id) else { return }
        if let threads { self.threads = HubThreadChange.unread(id, false).applied(to: threads) }
        Task { _ = try? await api.changeThread(.unread(id, false)) }
    }

    func renamed(_ id: String, _ title: String) {
        if let threads { self.threads = HubThreadChange.rename(id, title).applied(to: threads) }
    }

    func search(_ query: String) async {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard complete, words.count > 1, let api else { found = []; return }
        // Names are found on the phone at once; the messages once typing pauses.
        do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
        let hits = (try? await api.findThreads(words)) ?? []
        if !Task.isCancelled { found = hits }
    }
}

/// Opens new chats at once: the page shows first, HUB makes the chat behind it.
@MainActor
final class HubNewChats {
    static let shared = HubNewChats()

    private let unused = HubUnusedChats()
    private var making: [String: Task<Void, Error>] = [:]
    private weak var api: HubConversationAPI?

    func isUnused(_ id: String) -> Bool { unused.isUnused(id) }
    func projectID(of id: String) -> String? { unused.projectID(of: id) }

    /// The id of a new chat, or of the one opened before that nobody wrote in.
    func open(in projectID: String?, startsWithWords: Bool, api: HubConversationAPI) -> String {
        let waiting = unused.open(in: projectID)
        let id = startsWithWords && !HubChatDrafts.load(waiting).isEmpty ? unused.open(in: projectID, fresh: true) : waiting
        self.api = api
        // HUB forgets an unused chat when it restarts, so it is asked for again.
        making[id] = nil
        Task { try? await ready(id) }
        return id
    }

    /// Waits until HUB has the chat; at once for every other chat.
    func ready(_ id: String) async throws {
        if let task = making[id] { return try await task.value }
        guard unused.isUnused(id), let api else { return }
        let projectID = unused.projectID(of: id)
        let task = Task<Void, Error> {
            _ = try await api.createChat(sessionID: id)
            // In its project before the first message, so the first reply
            // already knows the project's instructions and note.
            if let projectID { _ = try await api.changeProject(.add(id: projectID, sessionID: id)) }
        }
        making[id] = task
        do { try await task.value } catch {
            making[id] = nil
            throw error
        }
    }

    /// The connection broke: ask for the chat again before the next try.
    func forget(_ id: String) { if unused.isUnused(id) { making[id] = nil } }

    func used(_ id: String) { unused.used(id) }
}
