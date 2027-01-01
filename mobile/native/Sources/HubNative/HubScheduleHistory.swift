import Foundation

/// The last runs of one job or of the regular check, newest first (HUB 1.10.83 and later).
public struct HubScheduleHistory: Decodable, Equatable {
    public struct Run: Decodable, Equatable, Identifiable {
        public let id: String
        public let at: Double
        public let seconds: Int?
        public let status: String
        public let text: String?
        public let error: String?
        public let quiet: Bool?
        /// The tools it used, in order, with how often: "web_fetch 3".
        public let did: [String]?
        public let sessionId: String?

        public var failed: Bool { status == "failed" }
        public var running: Bool { status == "running" }

        /// What it did, in the words the chats use: "Reading a page (3), Running a script".
        public var work: String {
            var order: [String] = [], counts: [String: Int] = [:]
            for entry in did ?? [] {
                let parts = entry.split(separator: " ")
                guard let tool = parts.first else { continue }
                let words = HubToolWords.doing(String(tool)), times = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
                if counts[words] == nil { order.append(words) }
                counts[words, default: 0] += times
            }
            return order.map { (words: String) -> String in
                let times = counts[words] ?? 1
                return times > 1 ? "\(words) (\(times))" : words
            }.joined(separator: ", ")
        }

        public var outcome: String {
            if running { return String(localized: "Working on it now") }
            if failed { return error ?? String(localized: "It did not work, and HUB does not know why.") }
            return text ?? (quiet == true ? String(localized: "Nothing new") : String(localized: "Done"))
        }
    }
    public let runs: [Run]
}

public extension HubConversationAPI {
    func scheduleHistory(_ jobID: String) async throws -> HubScheduleHistory {
        let data = try await requestData("api/hub/schedule", headers: ["x-hub-schedule": "1"], query: [URLQueryItem(name: "job", value: jobID)])
        return try JSONDecoder().decode(HubScheduleHistory.self, from: data)
    }
}
