#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit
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
        first["sessionIds"] = ["fixture-project-chat", "fixture-sources", "fixture-outline", "fixture-count"]
        var inside = project(Self.chapter, "Chapter 2", "Thesis\\Chapter 2")
        inside["parentId"] = Self.thesis
        projects = [first, inside, project(Self.move, "Home move", "Home move", note: "# Home move\n\nKeys on 3 February.")]
        func done(_ row: [String: Any]) -> [String: Any] { row.merging(["resolved": true]) { $1 } }
        func thread(_ id: String, _ title: String, _ ago: Double, project: String? = nil, state: String = "idle", unread: Bool = false,
                    pinned: Bool = false, archived: Bool = false, line: String) -> [String: Any] {
            var row: [String: Any] = ["sessionId": id, "title": title, "updatedAt": now - ago * hour, "state": state, "unread": unread,
                                      "pinned": pinned, "archived": archived, "line": line, "lineRole": "assistant"]
            row["projectId"] = project
            return row
        }
        threads = [
            thread("fixture-work", "Collect reading notes", 0.1, line: "Four of the notes still need a page number."),
            thread("fixture-thesis-thread", "Thesis", 0.2, project: Self.thesis, line: "Two lamps that stay dim enough for the evening."),
            thread("fixture-outline", "Outline of chapter 2", 0.3, project: Self.thesis, unread: true, line: "The limitations section is at the end of the outline."),
            thread("fixture-count", "Count the answers per question", 0.05, project: Self.thesis, state: "working", line: "Reading the survey file").merging(["doing": "hub_web_search"]) { $1 },
            done(thread("fixture-title", "Ideas for the title", 75, project: Self.thesis, line: "Five titles, the second one is the shortest.")),
            thread("fixture-format", "Format of the reference list", 30, project: Self.thesis, line: "All 42 entries follow one style now."),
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
        guard let path = request.url?.path, ["/api/hub/projects", "/api/hub/threads", "/api/hub/project-work", "/api/hub/needs-you"].contains(path),
              request.value(forHTTPHeaderField: "x-hub-projects") == "1" else { return nil }
        if path == "/api/hub/project-work" { return Self.work(request.value(forHTTPHeaderField: "x-hub-channel")) }
        if path == "/api/hub/needs-you" {
            return ProcessInfo.processInfo.arguments.contains("--hub-needs-you-fixture") ? Self.needs() : Data(#"{"items":[]}"#.utf8)
        }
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

    private static func needs() -> Data? {
        let now = Date().timeIntervalSince1970 * 1_000, hour = 3_600_000.0
        return try? JSONSerialization.data(withJSONObject: ["items": [
            ["id": "chat:fixture-project-chat", "kind": "question", "title": "Literature review plan", "detail": "Which of the two orders do you prefer?", "at": now - hour, "project": "Thesis", "sessionId": "fixture-project-chat"],
            ["id": "goal:fixture", "kind": "approval", "title": "Reading list", "detail": "Rename 12 files in the Sources folder.", "at": now - 2 * hour, "goalId": "fixture-goal", "approvalId": "fixture-approval", "revision": 1, "sessionId": "fixture-work"],
            ["id": "job:job-backup", "kind": "job", "title": "Backup report", "detail": "The backup folder could not be opened.", "at": now - 3 * hour, "jobId": "job-backup"],
            ["id": "script:job-backup:C:\\Jobs\\check-copy.ps1", "kind": "script", "title": "Backup report", "detail": "C:\\Jobs\\check-copy.ps1", "at": now - 4 * hour, "jobId": "job-backup", "path": "C:\\Jobs\\check-copy.ps1"],
        ] as [[String: Any]]])
    }

    private static func work(_ project: String?) -> Data? {
        let now = Date().timeIntervalSince1970 * 1_000, hour = 3_600_000.0
        guard project == thesis else { return Data(#"{"made":[],"found":[],"files":0}"#.utf8) }
        return try? JSONSerialization.data(withJSONObject: [
            "files": 3,
            "made": [
                ["id": "6b1f0c52-3c1d-4b57-8a53-0e9f6f1d2a03", "kind": "app", "title": "Exam countdown", "at": now - 20 * hour,
                 "sessionId": "fixture-outline", "icon": "E", "color": "#6B5BB0"],
                ["id": "box", "kind": "model", "title": "Book stand", "at": now - 27 * hour, "sessionId": "fixture-project-chat", "version": 1],
                ["id": chapter + "/Chapter 2/Outline.txt", "kind": "file", "title": "Outline.txt", "at": now - 25 * hour, "path": "Chapter 2/Outline.txt", "channelId": thesis, "bytes": 41],
                ["id": thesis + "/Draft v3.docx", "kind": "file", "title": "Draft v3.docx", "at": now - 111 * hour, "path": "Draft v3.docx", "channelId": thesis, "bytes": 220_311],
            ] as [[String: Any]],
            "found": [
                ["title": "Clip lamp with warm light", "url": "https://lamps.example/clip", "site": "lamps.example", "at": now - hour, "sessionId": "fixture-thesis-thread", "price": "€24"],
                ["title": "Survey methods in small samples", "url": "https://journal.example/small-samples", "site": "journal.example", "at": now - 26 * hour, "sessionId": "fixture-outline"],
                ["title": "How to write a limitations section", "url": "https://writing.example/limits", "site": "writing.example", "at": now - 26 * hour, "sessionId": "fixture-outline"],
                ["title": "Response rates by age group", "url": "https://statistics.example/rates", "site": "statistics.example", "at": now - 27 * hour, "sessionId": "fixture-outline"],
            ] as [[String: Any]],
        ] as [String: Any])
    }

    /// The main chat of the thesis: work handed out, brought back, and cards.
    static func leadChat(now: Int) -> Data? {
        func event(_ type: String, _ seq: Int, _ ago: Int, _ data: [String: Any]) -> [String: Any] {
            ["event": ["type": type, "seq": seq, "time": now - ago * 1_000, "data": data] as [String: Any]]
        }
        func text(_ words: String) -> [[String: Any]] { [["type": "text", "text": words]] }
        func asked(_ seq: Int, _ ago: Int, _ words: String) -> [String: Any] {
            event("user/message", seq, ago, ["source": ["kind": "user"], "content": text(words)])
        }
        func said(_ seq: Int, _ ago: Int, _ turn: Int, _ words: String) -> [String: Any] {
            event("assistant/message", seq, ago, ["turn": turn, "message": ["content": text(words)]])
        }
        func gave(_ seq: Int, _ ago: Int, _ turn: Int, _ meta: [String: Any]) -> [String: Any] {
            event("tool/result", seq, ago, ["turn": turn, "message": ["content": [["type": "tool-result", "toolCallId": "call-\(seq)", "isError": false] as [String: Any]]], "meta": meta])
        }
        let end: [String: Any] = ["reason": ["kind": "completed"]], day = 86_400
        return try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "records": [
            asked(1, day, "Can you outline chapter 2 and make me a countdown to the exam?"),
            gave(2, day - 5, 1, ["kind": "hub-thread", "sessionId": "fixture-outline", "title": "Outline of chapter 2"]),
            said(3, day - 9, 1, "I started a thread for it. The outline comes back here."),
            event("turn/end", 4, day - 9, end),
            event("user/message", 5, day - 400, ["source": ["kind": "plugin", "plugin": "hub-background-result"], "content": text("HUB_BACKGROUND_RESULT fixture-outline\nDone.")]),
            said(6, day - 410, 2, "The outline is ready: method, results by question, and what the survey cannot show. The countdown to the exam is below."),
            event("turn/end", 7, day - 410, end),
            asked(8, 600, "Count the answers per question too. And I need a small lamp for late evenings."),
            gave(9, 590, 3, ["kind": "hub-thread", "sessionId": "fixture-count", "title": "Count the answers per question"]),
            gave(10, 560, 3, ["kind": "hub-results", "items": [
                ["name": "Clip lamp with warm light", "url": "https://lamps.example/clip", "site": "lamps.example", "image": picture(.systemOrange), "price": "€24", "before": "€32",
                 "seller": "Lamp Corner", "note": "Dims to one percent and clips to a shelf.", "tag": "Best fit"],
                ["name": "Folding desk lamp with a battery that lasts a week", "url": "https://desk.example/fold", "site": "desk.example", "image": picture(.systemTeal), "price": "€39"],
                ["name": "How bright should a reading lamp be?", "url": "https://light.example/guide", "site": "light.example", "note": "A short guide with a table."],
            ] as [[String: Any]]]),
            said(11, 550, 3, "Counting runs in its own thread. For the lamp, the clip one fits best: it gets dim enough for the evening."),
            event("turn/end", 12, 550, end),
        ]] as [String: Any])
    }

    /// A drawn lamp on white, like a shop's picture; nothing is loaded from the web.
    private static func picture(_ color: UIColor) -> String {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 180)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 180))
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: 70, y: 20, width: 100, height: 60)).fill()
            UIBezierPath(rect: CGRect(x: 116, y: 78, width: 8, height: 72)).fill()
            UIBezierPath(roundedRect: CGRect(x: 80, y: 148, width: 80, height: 12), cornerRadius: 6).fill()
        }
        return "data:image/png;base64," + (image.pngData()?.base64EncodedString() ?? "")
    }

    private func changeProject(_ command: [String: Any], _ extra: inout [String: Any]) -> Bool {
        let id = command["id"] as? String
        guard let action = command["action"] as? String else { return false }
        if action == "startThread" {
            guard let session = command["sessionId"] as? String, let task = command["message"] as? String else { return false }
            threads.insert(["sessionId": session, "title": String(task.prefix(40)), "updatedAt": (Date().timeIntervalSince1970 * 1_000).rounded(), "state": "working",
                            "unread": false, "pinned": false, "archived": false, "started": true, "line": task, "lineRole": "user", "projectId": id ?? ""], at: 0)
            extra["threadSessionId"] = session
            revision += 1
            return true
        }
        if action == "openThread" {
            if id == "main" { extra["threadSessionId"] = "fixture-work"; return true }
            guard let place = projects.firstIndex(where: { $0["id"] as? String == id }) else { return false }
            // The first visit makes the main chat, still empty.
            let lead = projects[place]["threadSessionId"] as? String ?? "session-" + UUID().uuidString.lowercased()
            projects[place]["threadSessionId"] = lead
            extra["threadSessionId"] = lead
            revision += 1
            return true
        }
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
        case "resolve": threads[place]["resolved"] = command["resolved"]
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
