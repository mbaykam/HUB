import Foundation

/// A reply that went on with the second model of its mode, because the first
/// one did not answer (HUB 1.10.81+). HUB writes it into the chat as a retry
/// of the request, with the names in its policy key.
public struct HubModelSwitch: Codable, Equatable, Sendable {
    public let from: String
    public let to: String
    public let why: String
    public var mode: String?
    /// When the first model can be used again, in milliseconds, if HUB knows.
    public var until: Double?

    /// The title of its entry among the steps of a chat.
    static let title = "Switched model"
    /// Both models failed, so the reply ended with the first one's own reason.
    static let returned = "Neither model answered"
    private static let mark = "hub-fallback:", returnMark = "hub-return"

    public init(from: String, to: String, why: String, mode: String? = nil, until: Double? = nil) {
        self.from = from
        self.to = to
        self.why = why
        self.mode = mode
        self.until = until
    }

    init?(policyKey: String?) {
        guard let policyKey, policyKey.hasPrefix(Self.mark),
              let value = try? JSONDecoder().decode(HubModelSwitch.self, from: Data(policyKey.dropFirst(Self.mark.count).utf8)),
              !value.from.isEmpty, !value.to.isEmpty else { return nil }
        self = value
    }

    static func isReturn(_ policyKey: String?) -> Bool { policyKey == returnMark }

    /// The model that wrote one turn, when it is not the one of its mode.
    public static func last(in entries: [HubChatActivity]) -> HubModelSwitch? {
        let marks = entries.sorted { $0.sequence < $1.sequence }.filter { $0.title == title || $0.title == returned }
        return marks.last?.switched
    }

    /// The steps without the second half of each switch, which says nothing new.
    public static func tidy(_ entries: [HubChatActivity]) -> [HubChatActivity] {
        var result: [HubChatActivity] = []
        var switched = false
        for entry in entries {
            defer { switched = entry.title == title || entry.title == returned }
            if switched, entry.title == HubChatActivity.retryingTitle { continue }
            result.append(entry)
        }
        return result
    }

    /// Why the first model is not answering, for example "Opus has reached its limit until 18:00".
    public func reason(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch why {
        case "limit":
            guard let until, until / 1000 > now.timeIntervalSince1970 else { return String(localized: "\(from) has reached its limit") }
            let date = Date(timeIntervalSince1970: until / 1000)
            let time = Self.time(date, now: now, calendar: calendar, locale: locale)
            return String(localized: "\(from) has reached its limit until \(time)")
        case "credit": return String(localized: "\(from) is out of credit")
        case "signed-out": return String(localized: "\(from) needs you to sign in again on the PC")
        case "unreachable": return String(localized: "\(from) could not be reached")
        default: return String(localized: "\(from) did not work")
        }
    }

    private static func time(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        var style = calendar.isDate(date, inSameDayAs: now) ? Date.FormatStyle(date: .omitted, time: .shortened)
            : Date.FormatStyle().weekday(.abbreviated).hour().minute()
        style.locale = locale
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        return date.formatted(style)
    }
}
