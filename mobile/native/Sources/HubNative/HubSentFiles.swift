import Foundation

/// Why a message or one of its files could not be sent, in words for the user.
public struct HubSendFailure: Error, Equatable {
    public let reason: String
    public init(reason: String) { self.reason = reason }
    init(answer: Data) {
        let value = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any]
        let text = (value?["error"] as? String).map { String($0.prefix(300)) } ?? ""
        reason = text.isEmpty ? "The message could not be sent. Try again." : text
    }
}

/// Files that travel with a chat message. HUB puts the text it read from a file
/// into the message for the assistant; the user sees their own words and the
/// names of their files.
public enum HubSentFiles {
    private static let block = try! NSRegularExpression(
        pattern: #"(?:\A|\n\n)User attachment: ([^\n]{1,400})\n\{HUB_ATTACHMENT:[0-9a-fA-F-]{36}\}"#)

    public static func split(_ message: String) -> (text: String, names: [String]) {
        guard message.contains("{HUB_ATTACHMENT:") else { return (message, []) }
        let whole = NSRange(message.startIndex..., in: message)
        let found = block.matches(in: message, range: whole)
        guard let first = found.first, let start = Range(first.range, in: message) else { return (message, []) }
        let names = found.compactMap { Range($0.range(at: 1), in: message).map { String(message[$0]) } }
        return (message[..<start.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines), names)
    }

    /// The message as the user wrote it, with one line for each file.
    public static func shown(_ message: String) -> String {
        let parts = split(message)
        guard !parts.names.isEmpty else { return message }
        return ([parts.text].filter { !$0.isEmpty } + [parts.names.map { "📎 " + $0 }.joined(separator: "\n")]).joined(separator: "\n\n")
    }

    /// Stands for a file that is already on HUB.
    public static func marker(_ id: UUID) -> String { "{HUB_ATTACHMENT:\(id.uuidString.lowercased())}" }

    /// The uploads these references stand for, or nil when one carries text itself.
    static func uploads(_ references: [String]) -> [String]? {
        let ids = references.compactMap { value -> String? in
            guard value.hasPrefix("{HUB_ATTACHMENT:"), value.hasSuffix("}") else { return nil }
            return UUID(uuidString: String(value.dropFirst(16).dropLast()))?.uuidString.lowercased()
        }
        return ids.isEmpty || ids.count != references.count ? nil : ids
    }

    /// The same message with the same files always has the same identity, so
    /// trying again after a lost answer can never deliver it twice.
    static func requestID(sessionID: String, text: String, uploads: [String]) -> String {
        let hex = Array(HubAttachmentStore.digest(Data(([sessionID, text] + uploads).joined(separator: "\u{0}").utf8)))
        return [hex[0..<8], hex[8..<12], hex[12..<16], hex[16..<20], hex[20..<32]].map { String($0) }.joined(separator: "-")
    }
}

extension HubConversationAPI {
    /// Sends a message whose files are already on HUB. The request is small and
    /// has a fixed identity, so it is repeated when the connection drops.
    func sendUploads(_ text: String, sessionID: String, uploads: [String], delivery: HubChatPreferences.Delivery,
                     pause: UInt64 = 1_500_000_000) async throws {
        try await sendOnce(id: HubSentFiles.requestID(sessionID: sessionID, text: text, uploads: uploads), text,
                           sessionID: sessionID, uploads: uploads, mode: delivery.rawValue, pause: pause)
    }

    func sendOnce(id: String, _ text: String, sessionID: String, uploads: [String], mode: String, pause: UInt64) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "requestId": id, "sessionId": sessionID, "text": text, "uploads": uploads, "mode": mode,
            "clientTimeZone": TimeZone.current.identifier,
        ])
        for attempt in 0..<4 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * pause) }
            do {
                let answer = try await requestData("api/hub/uploads/send", headers: ["x-hub-upload": "1"], body: body, operationTimeout: 45)
                if (try JSONSerialization.jsonObject(with: answer) as? [String: Any])?["accepted"] as? Bool == true { return }
            } catch let failure as HubSendFailure {
                throw failure
            } catch HubAttachmentError.signInRequired {
                throw HubChatSendError.signInRequired
            } catch {
                if Task.isCancelled { throw error }
            }
        }
        throw HubChatSendError.unknownDelivery(sessionID: sessionID)
    }
}

/// A long paste becomes an attached text file, so the message field stays
/// readable and the text is not cut.
public enum HubPastedText {
    public static let limit = 6_000

    /// What was put in at once between `old` and `new`, when it is long.
    public static func split(old: String, new: String) -> (rest: String, pasted: String)? {
        guard new.utf8.count > limit, new.utf8.count - old.utf8.count > limit / 2 else { return nil }
        let before = Array(old), after = Array(new)
        var start = 0, end = 0
        while start < min(before.count, after.count), before[start] == after[start] { start += 1 }
        while end < min(before.count, after.count) - start, before[before.count - 1 - end] == after[after.count - 1 - end] { end += 1 }
        let pasted = String(after[start..<(after.count - end)])
        guard pasted.count > limit else { return nil }
        return (String(after[..<start]) + String(after[(after.count - end)...]), pasted)
    }
}
