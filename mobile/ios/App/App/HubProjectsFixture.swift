#if DEBUG && targetEnvironment(simulator)
import Foundation
import HubNative

/// Invented projects and chats for simulator pictures. Pinning, archiving and
/// the other changes work on them until the app closes.
final class HubProjectsFixture {
    static let shared = HubProjectsFixture()
    static let thesis = "7d3c4d0e-0d55-4e43-9d1e-5a0c4c1f2b11", chapter = "4f1b8a77-2c55-4c0e-9f6e-0d2b7a9c1e33", move = "9a0c2e51-7b3d-4f8a-a1c6-5e2d9b4f7a10"

    private let lock = NSLock()
    private var revision = 2
    private var projects: [[String: Any]]
    private var threads: [[String: Any]]

    private init() {
        let now = (Date().timeIntervalSince1970 * 1_000).rounded(), hour = 3_600_000.0
        func project(_ id: String, _ name: String, _ folder: String, instructions: String = "", note: String = "") -> [String: Any] {
            ["id": id, "name": name, "folder": "C:\\Users\\Fixture\\Documents\\HUB Projects\\" + folder, "instructions": instructions,
             "sessionIds": [String](), "note": note, "createdAt": 0, "updatedAt": 0]
        }
        var first = project(Self.thesis, "Thesis", "Thesis", instructions: "Answer formally.", note: "# Thesis\n\nDraft due 1 March.")
        first["threadSessionId"] = "fixture-thesis-thread"
        first["sessionIds"] = ["fixture-project-chat", "fixture-sources"]
        var inside = project(Self.chapter, "Chapter 2", "Thesis\\Chapter 2")
        inside["parentId"] = Self.thesis
        projects = [first, inside, project(Self.move, "Home move", "Home move", note: "# Home move\n\nKeys on 3 February.")]
        func thread(_ id: String, _ title: String, _ ago: Double, project: String? = nil, state: String = "idle", unread: Bool = false,
                    pinned: Bool = false, archived: Bool = false, line: String) -> [String: Any] {
            var row: [String: Any] = ["sessionId": id, "title": title, "updatedAt": now - ago * hour, "state": state, "unread": unread,
                                      "pinned": pinned, "archived": archived, "line": line, "lineRole": "assistant"]
            row["projectId"] = project
            return row
        }
        threads = [
            thread("fixture-work", "Collect reading notes", 0.1, line: "Four of the notes still need a page number."),
            thread("fixture-thesis-thread", "Outline of chapter 2", 0.2, project: Self.thesis, unread: true, line: "The limitations section is at the end of the outline."),
            thread("fixture-chapter-thread", "Count the survey answers", 0.4, project: Self.chapter, state: "working", line: "Counting the answers per question"),
            thread("fixture-project-chat", "Literature review plan", 26, project: Self.thesis, state: "waiting", line: "Which of the two orders do you prefer?"),
            thread("fixture-sources", "Missing sources in the introduction", 50, project: Self.thesis, state: "failed", line: "Looking up the 2019 paper"),
            thread("fixture-boxes", "How many boxes for a two-room flat", 72, project: Self.move, line: "About forty, ten of them small for books."),
            thread("fixture-soup", "Lentil soup for four", 1, pinned: true, line: "Rinse the lentils, fry the onion, simmer for 25 minutes, then add the lemon."),
            thread("fixture-drill", "Which drill bit for birch plywood", 25, line: "A 3 mm brad point bit, slowly."),
            thread("fixture-train", "Train times to the coast and a place to stay near the harbour", 111, line: "Two trains fit: 8:12 and 10:40."),
            thread("fixture-old-trip", "Trip ideas for October", 960, archived: true, line: "Three fit a long weekend."),
            thread("fixture-old-bike", "Bike repair checklist", 1_500, archived: true, line: "Brakes first, then the chain."),
        ]
    }

    /// The answer to a request about projects or chats; nil when it is about something else.
    func answer(for request: URLRequest, body: () -> [String: Any]?) -> Data? {
        guard let path = request.url?.path, path == "/api/hub/projects" || path == "/api/hub/threads",
              request.value(forHTTPHeaderField: "x-hub-projects") == "1" else { return nil }
        let command = request.httpMethod == "POST" ? body() : nil
        if request.httpMethod == "POST", command == nil { return nil }
        lock.lock()
        defer { lock.unlock() }
        var extra: [String: Any] = [:]
        if path == "/api/hub/projects" {
            if let command { guard changeProject(command, &extra) else { return nil } }
            extra["revision"] = revision
            extra["main"] = ["threadSessionId": "fixture-work"]
            extra["projects"] = projects
        } else {
            if let command { guard changeThread(command, &extra) else { return nil } }
            extra["revision"] = revision
            extra["threads"] = threads
            if let query = request.value(forHTTPHeaderField: "x-hub-thread-query")?.removingPercentEncoding?.lowercased() {
                extra["threads"] = threads.filter { ($0["line"] as? String)?.lowercased().contains(query) == true }.map { row -> [String: Any] in
                    var found = row
                    found["snippet"] = row["line"]
                    return found
                }
            }
        }
        return try? JSONSerialization.data(withJSONObject: extra)
    }

    private func changeProject(_ command: [String: Any], _ extra: inout [String: Any]) -> Bool {
        let id = command["id"] as? String
        guard let action = command["action"] as? String else { return false }
        if action == "openThread" { extra["threadSessionId"] = "fixture-work"; return id == "main" }
        if action == "order", let ids = command["ids"] as? [String] {
            projects = ids.compactMap { id in projects.first { $0["id"] as? String == id } } + projects.filter { !ids.contains($0["id"] as? String ?? "") }
            revision += 1
            return true
        }
        guard let place = projects.firstIndex(where: { $0["id"] as? String == id }) else { return false }
        switch action {
        case "pin": projects[place]["pinned"] = command["pinned"]
        case "archive": projects[place]["archived"] = command["archived"]
        // An unused thread changes nothing here.
        case "add": break
        default: return false
        }
        revision += 1
        return true
    }

    private func changeThread(_ command: [String: Any], _ extra: inout [String: Any]) -> Bool {
        guard let action = command["action"] as? String, let id = command["sessionId"] as? String else { return false }
        guard let place = threads.firstIndex(where: { $0["sessionId"] as? String == id }) else { return action == "unread" }
        switch action {
        case "rename": threads[place]["title"] = command["title"]
        case "pin", "unread", "archive":
            let key = action == "pin" ? "pinned" : action == "archive" ? "archived" : "unread"
            threads[place][key] = command[key]
        case "move": threads[place]["projectId"] = command["projectId"] as? String
        case "stop": threads[place]["state"] = "idle"
        case "copy":
            var copy = threads[place]
            let made = "session-" + UUID().uuidString.lowercased()
            copy["sessionId"] = made
            copy["title"] = (copy["title"] as? String ?? "") + " (copy)"
            copy["updatedAt"] = (Date().timeIntervalSince1970 * 1_000).rounded()
            threads.insert(copy, at: 0)
            extra["sessionId"] = made
        default: return false
        }
        revision += 1
        return true
    }
}
#endif
