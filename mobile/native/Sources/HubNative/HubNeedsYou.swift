import Foundation

/// One thing that waits for the user, wherever it came from.
public struct HubNeedsYou: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case question, approval, mail, job, script }
    public let id: String
    public let kind: Kind
    public let title: String
    public let detail: String
    public let at: Double
    /// The name of the project it belongs to.
    public let project: String?
    public let sessionId: String?
    public let goalId: String?
    public let approvalId: String?
    public let revision: Int?
    public let jobId: String?
    /// The program a job wants to run.
    public let path: String?

    /// It can be answered with yes or no right in the list.
    public var canDecide: Bool { decision != nil || script != nil }
    public var script: (jobID: String, path: String)? {
        guard kind == .script, let jobId, let path else { return nil }
        return (jobId, path)
    }

    /// A goal's operation that can be answered right in the list.
    public var decision: (goalID: String, approvalID: String, revision: Int)? {
        guard kind == .approval, let goalId, let approvalId, let revision else { return nil }
        return (goalId, approvalId, revision)
    }
}

public struct HubNeedsYouList: Codable, Equatable, Sendable {
    public var items: [HubNeedsYou]

    public init(items: [HubNeedsYou] = []) { self.items = items }

    private struct Row: Decodable {
        let item: HubNeedsYou?
        init(from decoder: Decoder) throws { item = try? HubNeedsYou(from: decoder) }
    }
    private enum Key: String, CodingKey { case items }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        var seen: Set<String> = []
        // A kind this app does not know yet does not hide the others.
        items = try values.decode([Row].self, forKey: .items).compactMap(\.item).filter { item in
            (item.sessionId.map(HubVoiceAPI.validID) ?? true) && seen.insert(item.id).inserted
        }
    }
}

public extension HubConversationAPI {
    func needsYou() async throws -> HubNeedsYouList {
        let data = try await requestData("api/hub/needs-you", headers: ["x-hub-projects": "1"], maxBytes: 1_048_576, operationTimeout: 20)
        return try JSONDecoder().decode(HubNeedsYouList.self, from: data)
    }
}
