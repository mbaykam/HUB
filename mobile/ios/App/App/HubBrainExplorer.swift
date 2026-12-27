import SwiftUI
import HubNative

/// What the Brain tab is showing: a search, what it found, and the walk from
/// one note to the next.
@MainActor
final class HubBrainExplorer: ObservableObject {
    enum Kind { case note, chat, domain, project, image, file }

    struct Search: Hashable {
        let query: String
        let api: ObjectIdentifier?
        let retry: Int
    }

    /// More would light up half the brain.
    static let most = 24

    @Published var query = ""
    @Published var reading = false
    @Published private(set) var walk = HubBrainWalk()
    @Published private(set) var searching = false
    /// The words the results are for.
    @Published private(set) var searched: String?
    /// HUB could not be asked, so only titles were compared.
    @Published private(set) var onlyTitles = false
    @Published private(set) var retry = 0
    @Published private(set) var notes: [String: HubKnowledgeNote] = [:]
    @Published private(set) var failed: Set<String> = []
    /// Goes up when notes may have changed and are read again.
    @Published private(set) var round = 0

    /// The one its card is about.
    var shown: String? { walk.focus ?? walk.found.first?.id }
    var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func search(_ graph: HubHomeKnowledge?, api: HubConversationAPI?) async {
        let words = words
        guard !words.isEmpty else {
            searching = false
            if searched != nil { close() }
            return
        }
        // Back on the page: what was found is still there.
        guard searched != words || onlyTitles else { return }
        searching = true
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            guard let api else { throw HubAttachmentError.unavailable }
            show(try await api.searchKnowledge(String(words.prefix(120)), scope: .all), for: words, onlyTitles: false)
        } catch {
            guard !Task.isCancelled else { return }
            let named = (graph?.nodes ?? []).filter { ($0.title ?? "").localizedStandardContains(words) }
            show(named, for: words, onlyTitles: true)
        }
    }

    private func show(_ nodes: [HubHomeKnowledge.Node], for words: String, onlyTitles: Bool) {
        guard !Task.isCancelled else { return }
        searching = false
        searched = words
        self.onlyTitles = onlyTitles
        reading = false
        walk.show(Array(nodes.prefix(Self.most)))
    }

    /// Another one of the found ones.
    func turn(to id: String) {
        guard id != shown else { return }
        walk.turn(to: id)
    }

    func step(to id: String) { walk.step(to: id) }

    func back() {
        walk.back()
        if walk.isIdle { close() }
    }

    /// A tap on the graph: on a dot, or next to them all (nil).
    func pick(_ id: String?) {
        guard let id else {
            if reading { reading = false }
            else if walk.focus != nil, !walk.found.isEmpty { let found = walk.found; walk.show(found) }
            else { close() }
            return
        }
        if id == walk.focus { reading = true }
        else if walk.amongFound, walk.found.contains(where: { $0.id == id }) { walk.turn(to: id) }
        else { walk.step(to: id) }
    }

    func close() {
        query = ""; searched = nil; onlyTitles = false; reading = false; searching = false
        walk.clear()
    }

    func again() { onlyTitles = true; retry += 1 }

    /// Reads a note once and keeps it.
    func load(_ id: String, api: HubConversationAPI?) async {
        guard notes[id] == nil, let api else { return }
        failed.remove(id)
        do {
            let note = try await api.knowledgeNote(id: id)
            if !Task.isCancelled { notes[id] = note }
        } catch {
            if !Task.isCancelled { failed.insert(id) }
        }
    }

    /// The page was covered: a note may have been changed meanwhile.
    func refresh() {
        guard !notes.isEmpty || !failed.isEmpty else { return }
        notes = [:]; failed = []; round += 1
    }
}

/// What a dot is, by its id.
struct HubBrainSpot {
    let id: String
    let title: String
    let kind: HubBrainExplorer.Kind
    /// The topic a note is in.
    let domain: HubHomeKnowledge.Domain?
    let near: [HubBrainNeighbor]

    /// Notes and chats have text to read.
    var hasText: Bool { kind == .note || kind == .chat }

    init?(_ id: String, graph: HubHomeKnowledge?, projects: [HubProject], found: [HubHomeKnowledge.Node]) {
        guard let graph else { return nil }
        self.id = id
        if id.hasPrefix(HubHomeKnowledge.domainPrefix) {
            let own = String(id.dropFirst(HubHomeKnowledge.domainPrefix.count))
            guard let match = graph.domains?.first(where: { $0.id == own }) else { return nil }
            title = match.title; kind = .domain; domain = nil
            near = graph.neighbors(of: id, limit: 60)
        } else if id.hasPrefix("project:") {
            guard let project = projects.first(where: { "project:" + $0.id == id }) else { return nil }
            title = project.name; kind = .project; domain = nil
            near = graph.listed(project.sessionIds.map { HubBrainSimulation.conversationID(sessionID: $0) }, why: .inside)
        } else if let asset = graph.assets?.first(where: { $0.id == id }) {
            title = asset.title; kind = asset.kind == "image" ? .image : .file
            domain = asset.domainId.flatMap { own in graph.domains?.first { $0.id == own } }
            near = graph.neighbors(of: id)
        } else if let node = graph.nodes.first(where: { $0.id == id }) ?? found.first(where: { $0.id == id }) {
            title = node.title ?? String(localized: "Untitled")
            kind = node.kind == "conversation" ? .chat : .note
            domain = graph.domain(of: id)
            near = graph.neighbors(of: id)
        } else { return nil }
    }

    var kindName: LocalizedStringKey {
        switch kind {
        case .note: return "Note"
        case .chat: return "Chat"
        case .domain: return "Topic"
        case .project: return "Project"
        case .image: return "Picture"
        case .file: return "File"
        }
    }
}
