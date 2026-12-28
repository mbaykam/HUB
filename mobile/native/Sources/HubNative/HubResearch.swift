import Foundation

public struct HubResearchCatalog: Decodable {
    public struct Researcher: Decodable, Identifiable {
        public let id: String
        public let name: String
        public let model: String?
    }
    public struct Limit: Decodable {
        public let rounds: Int
        public let minutes: Int
        public let reads: Int
    }
    public let jobs: [HubResearchJob]
    public let characters: [Researcher]
    public let automaticId: String?
    public let limits: [String: Limit]
}

public struct HubResearchJob: Decodable, Identifiable {
    public struct Ledger: Decodable {
        public struct Observation: Decodable, Identifiable {
            public let id: String
            public let title: String
            public let url: String?
            public let text: String
        }
        public struct Failure: Decodable { public let message: String }
        public struct Report: Decodable {
            public struct Claim: Decodable {
                public struct Citation: Decodable { public let sourceId: String }
                public let text: String
                public let uncertain: Bool?
                public let citations: [Citation]
            }
            public let markdown: String
            public let claims: [Claim]
            public let limitations: [String]
            public let conflicts: [String]
        }
        public let observations: [Observation]
        public let failures: [Failure]
        public let report: Report?
    }
    public let id: String
    public let title: String
    public let state: String
    public let status: String
    public let reason: String?
    public let revision: Int
    public let rounds: Int
    public let checkpoint: String?
    public let sessionId: String?
    public let ledger: Ledger?
}

public struct HubResearchDraft: Equatable {
    public enum Depth: String, CaseIterable { case quick, standard, deep }
    public enum Sources: String, CaseIterable {
        case web
        case webAndKnowledge = "web+knowledge"
    }
    public enum Freshness: String, CaseIterable { case current, year, any }

    public var question: String
    public var depth = Depth.standard
    public var sources = Sources.web
    public var freshness = Freshness.current
    public var characterID = "auto"

    public init(question: String) { self.question = question }
}

public enum HubResearchAction: String {
    case pause, resume, stop
    case resumeCredit = "resume-credit"
}

/// What a research run is doing right now. Every field an older or newer HUB
/// may leave out has a fallback, so an unknown one never breaks the page.
public struct HubResearchProgress: Decodable, Equatable {
    public struct Page: Decodable, Equatable {
        public let title: String
        public let site: String
        public let url: String
        public let state: String
        public let reason: String?

        /// Only an ordinary web address may be opened.
        public var link: URL? {
            guard let value = URL(string: url), ["https", "http"].contains(value.scheme?.lowercased() ?? ""),
                  value.host != nil, value.user == nil, value.password == nil else { return nil }
            return value
        }
        public var note: String {
            switch state {
            case "used": return "Used"
            case "reading": return "Reading"
            case "skipped": return reason.map { "Skipped: \($0)" } ?? "Skipped"
            default: return "Found"
            }
        }
    }
    public struct Counts: Decodable, Equatable {
        public let found: Int
        public let read: Int
        public let used: Int
        public let skipped: Int
        public let claimsChecked: Int
    }
    public let id: String
    public let sessionId: String
    public let kind: String
    public let question: String
    public let phase: String
    public let text: String
    public let startedAt: Double
    public let endedAt: Double?
    public let seq: Int
    public let pages: [Page]
    public let counts: Counts

    public var running: Bool { endedAt == nil }

    /// The page to look at now: the one being read, else the last one that was
    /// of use, else the last one found.
    public var current: Page? {
        let open = pages.filter { $0.link != nil }
        return open.last { $0.state == "reading" } ?? open.last { $0.state == "used" } ?? open.last { $0.state != "skipped" }
    }

    /// "12 pages read · 3 skipped · 5 claims checked · 2 min". What `text`
    /// already counts in this phase is left out.
    public func summary(now: Date) -> String {
        var parts: [String] = []
        if counts.read > 0, phase != "reading" { parts.append("\(counts.read) \(counts.read == 1 ? "page" : "pages") read") }
        if counts.skipped > 0 { parts.append("\(counts.skipped) skipped") }
        if counts.claimsChecked > 0, phase != "checking" { parts.append("\(counts.claimsChecked) \(counts.claimsChecked == 1 ? "claim" : "claims") checked") }
        let end = endedAt.map { $0 / 1_000 } ?? now.timeIntervalSince1970, taken = end - startedAt / 1_000
        // No start, or one that cannot be right, says nothing instead of nonsense.
        if startedAt > 0, taken > -86_400, taken < 86_400 {
            let seconds = max(0, Int(taken))
            parts.append(seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min")
        }
        return parts.joined(separator: " · ")
    }

    struct Answer: Decodable { let live: HubResearchProgress? }
}

public extension HubResearchJob {
    /// The state in everyday words.
    var statusText: String {
        switch status {
        case "working", "planning", "verifying": return "Working"
        case "scheduled": return "Next step starts soon"
        case "waiting-foreground": return "Waiting until your chat is free"
        case "waiting-hours": return "Waiting for its working hours"
        case "waiting-credit": return "Waiting for the plan to renew"
        case "needs-input": return "Stopped before it was finished"
        case "needs-approval": return "Waiting for your approval"
        case "completed": return "Finished"
        case "paused": return "Paused"
        case "stopped": return "Stopped"
        case "draft": return "Not started"
        default: return status.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
    /// New directions can be given until the job has ended.
    var canSteer: Bool { ["active", "paused"].contains(state) }
}

public extension HubConversationAPI {
    /// The newest research in a chat, or nil. With `since` HUB answers when something changed, after 20 seconds at the latest.
    func researchProgress(sessionID: String, since: Int? = nil) async throws -> HubResearchProgress? {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        var query = [URLQueryItem(name: "live", value: "1"), URLQueryItem(name: "sessionId", value: sessionID)]
        if let since { query.append(URLQueryItem(name: "since", value: String(since))) }
        let data = try await requestData("api/hub/research", headers: ["x-hub-research": "1"], query: query, operationTimeout: 35)
        return try JSONDecoder().decode(HubResearchProgress.Answer.self, from: data).live
    }

    /// Adds a direction to running research; pages already read are kept.
    func steerResearch(sessionID: String, job: HubResearchJob, guidance: String) async throws -> HubResearchJob {
        let words = guidance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HubVoiceAPI.validID(sessionID), HubVoiceAPI.validID(job.id), job.revision >= 0, !words.isEmpty, words.utf16.count <= 2_000 else {
            throw HubAttachmentError.invalidResponse
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "steer", "id": job.id, "revision": job.revision, "guidance": words, "sessionId": sessionID,
        ] as [String: Any])
        let data = try await requestData("api/hub/research", headers: ["x-hub-research": "1"], body: body)
        let result = try JSONDecoder().decode(HubResearchJob.self, from: data)
        guard result.id == job.id else { throw HubAttachmentError.invalidResponse }
        return result
    }
}