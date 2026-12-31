import Foundation

/// A skill the assistant loaded for a reply. HUB sends it with the result, so
/// looking through the list, or a skill that could not be read, never counts.
public struct HubUsedSkill: Codable, Equatable, Identifiable, Sendable {
    public let name: String
    public let title: String
    public var id: String { name }

    public init(name: String, title: String) { self.name = name; self.title = title }

    var valid: HubUsedSkill? {
        let words = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard HubKnowledgeSkillDraft.validName(name), !words.isEmpty else { return nil }
        return HubUsedSkill(name: name, title: String(words.prefix(100)))
    }

    /// The skills of one turn in the order they were loaded, each once.
    public static func used(in entries: [HubChatActivity]) -> [HubUsedSkill] {
        var seen: Set<String> = []
        return entries.sorted { $0.sequence < $1.sequence }.compactMap(\.skill).filter { seen.insert($0.name).inserted }
    }
}

/// The Skills page: what comes with HUB, what the user made and what HUB
/// learned, each part in its own order.
public struct HubSkillLibrary {
    public typealias Skill = HubKnowledgeSkillCatalog.Skill

    public enum Group: String, CaseIterable, Sendable {
        case builtin = "default", yours, learned
        /// HUB on the PC is older and does not say where a skill comes from.
        case saved
    }

    public struct Section: Identifiable {
        public let group: Group
        public let skills: [Skill]
        public var id: String { group.rawValue }
    }

    public let sections: [Section]
    /// Whether HUB on the PC can switch skills on and off.
    public let hasSwitches: Bool
    public var isEmpty: Bool { sections.isEmpty }

    public init(_ catalog: HubKnowledgeSkillCatalog, search: String = "") {
        hasSwitches = catalog.skills.contains { $0.enabled != nil }
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let found = catalog.skills.filter { skill in
            let text = [skill.title, skill.name, skill.summary ?? "", skill.description].joined(separator: " ")
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
        let grouped = Dictionary(grouping: found) { $0.group.flatMap(Group.init(rawValue:)) ?? .saved }
        sections = Group.allCases.compactMap { group in
            guard let skills = grouped[group] else { return nil }
            // HUB's own keep the order HUB gives them; the others go by name.
            return Section(group: group, skills: group == .builtin ? skills : skills.sorted {
                $0.shownTitle.localizedCaseInsensitiveCompare($1.shownTitle) == .orderedAscending
            })
        }
    }
}

public extension HubKnowledgeSkillCatalog.Skill {
    var shownTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : title }
    /// Everything is on until it is switched off, also on an older HUB.
    var isOn: Bool { enabled ?? true }

    /// When the assistant uses it, as the user reads it: "Use when the user
    /// plans a trip" becomes "When the user plans a trip".
    var whenUsed: String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("use when ") else { return text }
        let rest = text.dropFirst(4)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// One line for the list: what the user gets, or else when it is used.
    var line: String { summary.flatMap { $0.isEmpty ? nil : $0 } ?? whenUsed }
}

public extension HubKnowledgeSkillDraft {
    /// The short name that belongs to a title: "Trip plan" is "trip-plan".
    static func slug(_ title: String) -> String {
        // The dotless i has no accent to take off, so it would be lost.
        let plain = title.replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = plain.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }
        return String(words.joined(separator: "-").prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

public extension HubKnowledgeSkillDraft {
    /// The same limits as HUB on the PC (host/knowledge-skills.ts).
    static let titleLimit = 100, whenLimit = 2_000, lineLimit = 200, contentLimit = 30_000

    /// Why this skill cannot be saved the way it is; the first thing in the
    /// order of the page.
    enum Problem: Equatable {
        case noTitle, longTitle(Int), shortName, longSummary(Int), noWhen, longWhen(Int), noContent, longContent(Int), longExample(Int), tools

        /// What to do about it. The numbers say how much is too much.
        public var words: String {
            switch self {
            case .noTitle: return "Give the skill a name first."
            case .longTitle(let over): return "The name is \(Self.characters(over)) too long."
            case .shortName: return "The short name can have small letters, numbers and hyphens, like trip-plan. You find it under Optional."
            case .longSummary(let over): return "“What you get, in one line” is \(Self.characters(over)) too long."
            case .noWhen: return "Write when to use the skill. Without it, it would never be used."
            case .longWhen(let over): return "“When to use it” is \(Self.characters(over)) too long. It can have \(HubKnowledgeSkillDraft.whenLimit.formatted(.number.locale(Locale(identifier: "en_US"))))."
            case .noContent: return "Write what to do. That is the skill itself."
            case .longContent(let over): return "“What to do” is about \(Self.characters(over)) too long."
            case .longExample(let over): return "“Something to try” is \(Self.characters(over)) too long."
            case .tools: return "Tool names have no spaces or special characters, at most 32 of them. Leave the field empty if you are not sure."
            }
        }

        private static func characters(_ count: Int) -> String {
            count == 1 ? "1 character" : "\(count.formatted(.number.locale(Locale(identifier: "en_US")))) characters"
        }
    }

    var problem: Problem? {
        func isEmpty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        func isOneLine(_ text: String) -> Bool { !text.unicodeScalars.contains { $0.value < 32 } }
        if isEmpty(title) || !isOneLine(title) { return .noTitle }
        if title.utf16.count > Self.titleLimit { return .longTitle(title.utf16.count - Self.titleLimit) }
        if summary.utf16.count > Self.lineLimit || !isOneLine(summary) { return .longSummary(max(1, summary.utf16.count - Self.lineLimit)) }
        if isEmpty(description) { return .noWhen }
        if description.utf16.count > Self.whenLimit { return .longWhen(description.utf16.count - Self.whenLimit) }
        if isEmpty(content) { return .noContent }
        if content.utf8.count > Self.contentLimit { return .longContent(content.utf8.count - Self.contentLimit) }
        if example.utf16.count > Self.lineLimit || !isOneLine(example) { return .longExample(max(1, example.utf16.count - Self.lineLimit)) }
        if !Self.validName(name) { return .shortName }
        if requiredTools.count > 32 || !requiredTools.allSatisfy({ $0.range(of: #"\A[-A-Za-z0-9_.]+\z"#, options: .regularExpression) != nil }) { return .tools }
        return nil
    }

    var isValid: Bool { problem == nil }
}

/// HUB on the PC did not take a skill, and why, in words for the user.
public struct HubSkillFailure: Error, Equatable {
    public let reason: String

    init(answer: Data) {
        let value = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any]
        let detail = (value?["detail"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.hasPrefix("Skill changed") {
            reason = "This skill was changed somewhere else in the meantime. Copy your text, go back and open the skill again."
        } else if detail.contains("credentials") {
            reason = "There seems to be a password or a key in this skill. Take it out, then save again."
        } else if detail.isEmpty {
            reason = "HUB on your PC did not take this skill. Your text is still here."
        } else {
            reason = "HUB on your PC did not take this skill: " + String(detail.prefix(300))
        }
    }
}
