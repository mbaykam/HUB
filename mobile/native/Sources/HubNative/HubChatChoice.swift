import Foundation

/// A question the assistant asked with hub_ask_choice. The app shows the most
/// recent one above the message box until the user writes again; tapping an
/// option sends its label as an ordinary message.
public struct HubChatChoice: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let label: String
        public let detail: String?
    }
    public let sequence: Int
    public let question: String
    public let options: [Option]
    /// Whether to offer a button for typing a different answer.
    public let other: Bool

    public static let tool = "hub_ask_choice"

    /// The newest valid choice asked after the user's latest message, if any.
    public static func pending(in activity: [HubChatActivity], afterUserMessage latest: String?) -> HubChatChoice? {
        let asked = latest.flatMap(Int.init) ?? -1
        guard let call = activity.last(where: { $0.title == tool && $0.sequence > asked && !$0.failed }) else { return nil }
        return parse(call.detail, sequence: call.sequence)
    }

    /// Mirrors the host's checks, so a call the host rejected never shows.
    static func parse(_ arguments: String?, sequence: Int) -> HubChatChoice? {
        guard let data = arguments?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let question = (object["question"] as? String).map(clean), !question.isEmpty,
              let raw = object["options"] as? [Any], (2...5).contains(raw.count) else { return nil }
        var options: [Option] = []
        for item in raw {
            let label = clean((item as? String) ?? ((item as? [String: Any])?["label"] as? String) ?? "")
            guard !label.isEmpty, !options.contains(where: { $0.label.lowercased() == label.lowercased() }) else { return nil }
            let detail = ((item as? [String: Any])?["detail"] as? String).map(clean)
            options.append(Option(label: String(label.prefix(40)), detail: detail?.isEmpty == false ? String(detail!.prefix(90)) : nil))
        }
        return HubChatChoice(sequence: sequence, question: String(question.prefix(200)), options: options,
                             other: object["other"] as? Bool ?? true)
    }

    private static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
