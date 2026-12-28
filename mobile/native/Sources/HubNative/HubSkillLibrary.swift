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
