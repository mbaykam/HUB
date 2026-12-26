import Foundation

/// What HUB understood from a request said to Siri.
public struct HubSiriRoute: Decodable, Equatable, Sendable {
    /// "call", "ask", "note" or "chat".
    public let kind: String
    /// The request itself, without the routing words.
    public let request: String
    /// "quick" or "deep" research for a question.
    public let depth: String
    /// "smart", "fast" or "unrestricted" when the user named one.
    public let mode: String?
    /// The user's own mode, when one was named (HUB 1.10.62+).
    public let modeId: String?
    /// "model" when the PC's model sorted it, "rules" when it fell back.
    public let by: String
}

extension HubConversationAPI {
    private static let siriHeaders = ["x-hub-siri": "1"]

    /// Asks the PC what the user meant; it answers within a few seconds.
    public func routeSiri(_ text: String) async throws -> HubSiriRoute {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, said.utf8.count <= 16_000 else { throw HubChatSendError.invalidDraft }
        let body = try JSONSerialization.data(withJSONObject: ["action": "route", "text": said])
        let data = try await requestData("api/hub/siri", headers: Self.siriHeaders, body: body, operationTimeout: 10)
        let route = try JSONDecoder().decode(HubSiriRoute.self, from: data)
        guard ["call", "ask", "note", "chat"].contains(route.kind) else { throw HubAttachmentError.invalidResponse }
        return route
    }

    /// The chat's answer ends in a notification, at the depth Siri understood.
    public func watchSiriChat(sessionID: String, depth: String) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubChatSendError.rejected }
        let body = try JSONSerialization.data(withJSONObject: ["action": "watch", "sessionId": sessionID, "depth": depth == "deep" ? "deep" : "quick"])
        _ = try await requestData("api/hub/siri", headers: Self.siriHeaders, body: body)
    }
}
