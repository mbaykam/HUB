import Foundation

/// A project's threads the way its page shows them: what the user should look
/// at, the other open ones, and those the user marked as done.
public struct HubProjectTasks: Equatable {
    /// Waiting for an answer, broken off, or finished with a result nobody read.
    public let important: [HubThread]
    /// Everything else that is open, what works right now first.
    public let open: [HubThread]
    public let resolved: [HubThread]

    public init(_ threads: [HubThread]) {
        func rank(_ thread: HubThread) -> Int {
            switch thread.state {
            case .waiting: return 0
            case .failed: return 1
            case .idle, .working: return 2
            }
        }
        let live = threads.filter { !$0.resolved }
        let important = live.filter { $0.state == .waiting || $0.state == .failed || ($0.state == .idle && $0.unread) }
        self.important = important.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        let rest = live.filter { thread in !important.contains { $0.sessionId == thread.sessionId } }
        open = rest.filter { $0.state == .working } + rest.filter { $0.state != .working }
        resolved = threads.filter(\.resolved).sorted { ($0.updatedAt, $0.sessionId) > ($1.updatedAt, $1.sessionId) }
    }

    /// The same, with only the threads whose name or last line has the words.
    public func matching(_ query: String) -> HubProjectTasks {
        let words = Self.plain(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return self }
        return HubProjectTasks((important + open + resolved).filter { thread in
            let text = Self.plain(thread.title + " " + (thread.line ?? ""))
            return words.allSatisfy { text.contains($0) }
        })
    }

    public var isEmpty: Bool { important.isEmpty && open.isEmpty && resolved.isEmpty }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ı", with: "i")
    }
}

/// The task a thread was given. HUB writes a note for the assistant in front of
/// it, in brackets; the user sees only the task.
public enum HubTaskBrief {
    private static let starts = ["(Work handed out by ", "(Opened by HUB ", "(Background work HUB started"]

    public static func shown(_ text: String) -> String {
        guard starts.contains(where: text.hasPrefix), let end = text.firstIndex(of: ")") else { return text }
        let task = text[text.index(after: end)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return task.isEmpty ? text : task
    }

    public static func isHandedOut(_ text: String) -> Bool { text.hasPrefix(starts[0]) }
}

/// What a tool does, in two or three words, for a thread's row.
public enum HubToolWords {
    public static func doing(_ tool: String) -> String {
        let name = tool.lowercased()
        let words: [(String, String)] = [
            ("web_search", String(localized: "Searching the web")), ("camofox_search", String(localized: "Searching the web")),
            ("camofox", String(localized: "Using a website")), ("script", String(localized: "Running a script")), ("mail", String(localized: "Looking in your mail")),
            ("planner", String(localized: "Looking in your planner")), ("schedule", String(localized: "Planning")), ("maps", String(localized: "Looking at the map")),
            ("present", String(localized: "Making a picture")), ("pwsh", String(localized: "Running a command")), ("job_", String(localized: "Running a command")), ("research", String(localized: "Researching")),
            ("web", String(localized: "Reading a page")), ("desktop", String(localized: "Using the PC")), ("build", String(localized: "Making a 3D model")),
            ("knowledge", String(localized: "Looking in your notes")), ("video", String(localized: "Watching a video")),
            ("edit", String(localized: "Writing a file")), ("write", String(localized: "Writing a file")), ("read", String(localized: "Reading a file")),
            ("app", String(localized: "Making an app")), ("bash", String(localized: "Running a command")), ("shell", String(localized: "Running a command")),
        ]
        return words.first { name.contains($0.0) }?.1 ?? String(localized: "Working")
    }
}

public extension HubConversationAPI {
    /// Starts a thread with its first task; it runs at once and its result comes
    /// back to the project's main chat. The same id twice starts one thread.
    func startThread(in projectID: String, sessionID: String, task: String) async throws -> HubProjectsSnapshot {
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 12_000, HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidFile }
        let body = try JSONSerialization.data(withJSONObject: ["action": "startThread", "id": projectID, "sessionId": sessionID, "message": text])
        let data = try await requestData("api/hub/projects", headers: ["x-hub-projects": "1"], body: body, maxBytes: 8_388_608, operationTimeout: 60)
        return try JSONDecoder().decode(HubProjectsSnapshot.self, from: data)
    }
}
