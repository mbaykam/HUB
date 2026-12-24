import Foundation

/// Additional helper metadata is optional so old hosts remain readable.
public struct HubHelperTransparency: Decodable, Equatable {
    public struct Routing: Decodable, Equatable {
        public let preset: String
        public let provider: String
        public let model: String
        public let billingBasis: String
        public let reason: String
        public let taskKind: String?
    }
    public struct ActualRoute: Decodable, Equatable {
        public let provider: String
        public let model: String
        public let billingBasis: String
        public let evidence: String
    }
    public struct RouteChange: Decodable, Equatable {
        public let provider: String
        public let model: String
        public let billingBasis: String
        public let at: Double
    }
    public struct Entry: Decodable, Equatable {
        public let kind: String
        public let title: String?
        public let detail: String?
        public let result: String?
        public let status: String?
        public let failed: Bool?
        public let text: String?
        public let at: Double
    }
    public let sessionId: String
    public let title: String
    public let brief: String
    public let running: Bool
    public let outcome: String
    public let currentOperation: String?
    public let findings: String?
    public let result: String?
    public let blocker: String?
    public let routing: Routing?
    public let actualRoute: ActualRoute?
    public let routeChanges: [RouteChange]?
    public let entries: [Entry]
    /// Epoch milliseconds; older hosts leave these four out.
    public let startedAt: Double?
    public let endedAt: Double?
    /// The latest step and the reason for a failure, in plain words.
    public let doing: String?
    public let reason: String?

    public var statusLabel: String {
        switch outcome {
        case "running": return "Working"
        case "waiting": return "Waiting"
        case "retrying": return "Trying again"
        case "done": return "Done"
        case "stopped": return "Stopped"
        case "failed": return "Failed"
        default: return "Status unknown"
        }
    }
    /// "Try again" makes sense only for work that ended before it was finished.
    public var canRetry: Bool { !running && ["failed", "stopped"].contains(outcome) }

    /// The model as people know it: "claude-code / claude-opus-5" is "Claude Opus 5".
    public var modelName: String? {
        guard let id = actualRoute?.model ?? routing?.model, !id.isEmpty else { return nil }
        let last = id.split(separator: "/").last.map(String.init) ?? id
        let words = last.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { word -> String in
            if word.lowercased() == "gpt" { return "GPT" }
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        return words.joined(separator: " ")
    }

    /// How long it has been working, or how long it took.
    public func duration(now: Date = Date()) -> String? {
        guard let startedAt, startedAt > 0 else { return nil }
        let end = running ? now.timeIntervalSince1970 * 1000 : (endedAt ?? 0)
        guard end >= startedAt else { return nil }
        let seconds = Int((end - startedAt) / 1000)
        if seconds < 60 { return "\(seconds) sec" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        let minutes = seconds % 3600 / 60
        return minutes == 0 ? "\(seconds / 3600) h" : "\(seconds / 3600) h \(minutes) min"
    }

    /// One plain line: state, model and time.
    public func summary(now: Date = Date()) -> String {
        [statusLabel, modelName, duration(now: now)].compactMap { $0 }.joined(separator: " · ")
    }

    /// What it is doing now, or why it stopped.
    public var latest: String? {
        if running { return doing ?? currentOperation }
        if outcome == "failed" { return reason ?? blocker }
        return nil
    }

    public static func billingLabel(_ basis: String?) -> String {
        switch basis {
        case "subscription": return "Subscription"
        case "api": return "Metered API"
        default: return "Billing unknown"
        }
    }
}

extension HubConversationAPI {
    public func helperTransparency(sessionID: String) async throws -> HubHelperTransparency {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/helper", headers: ["x-hub-daily-use": "1", "x-hub-session": sessionID])
        return try JSONDecoder().decode(HubHelperTransparency.self, from: data)
    }

    /// Lets a helper that failed or was stopped go on from where it was.
    public func retryHelper(sessionID: String) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        _ = try await requestData("api/hub/helper/retry", headers: ["x-hub-daily-use": "1", "x-hub-session": sessionID],
                                  body: Data("{}".utf8), maxBytes: 8_192, operationTimeout: 25)
    }
}
