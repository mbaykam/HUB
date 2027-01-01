import Foundation

/// One way the assistant can answer, made and named in Settings: a model with
/// its own instructions. Name, memory and personality stay the same in all.
public struct HubMode: Codable, Identifiable, Equatable, Sendable {
    /// The configured model behind it.
    public let id: String
    public var title: String
    /// The name of a system symbol.
    public var icon: String
    /// For a model without the usual refusals.
    public var unrestricted: Bool
    /// Made by the user; the ones HUB came with keep a few habits of their own.
    public let made: Bool
    /// The model that takes over when the mode's own one does not answer (HUB 1.10.81+).
    public var fallback: HubCharacterSettings.Character.Route?

    public init(id: String, title: String, icon: String, unrestricted: Bool = false, made: Bool = true,
                fallback: HubCharacterSettings.Character.Route? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.unrestricted = unrestricted
        self.made = made
        self.fallback = fallback
    }

    /// The symbols to choose from.
    public static let icons = ["sparkles", "bolt", "brain", "book", "graduationcap", "lightbulb", "pencil", "hammer",
                               "chevron.left.forwardslash.chevron.right", "briefcase", "chart.bar", "globe", "paintbrush", "camera",
                               "music.note", "gamecontroller", "heart", "leaf", "flame", "moon", "house", "cart", "airplane",
                               "lock.open.fill"]

    /// What HUB on the PC had before modes could be changed.
    static func earlier(main: String?, voice: String?, unrestricted: String?) -> [HubMode] {
        var list: [HubMode] = []
        if let main { list.append(HubMode(id: main, title: "Smart", icon: "sparkles", made: false)) }
        if let voice, voice != main { list.append(HubMode(id: voice, title: "Fast", icon: "bolt", made: false)) }
        if let unrestricted, !list.contains(where: { $0.id == unrestricted }) {
            list.append(HubMode(id: unrestricted, title: "Unrestricted", icon: "lock.open.fill", unrestricted: true, made: false))
        }
        return list
    }

    /// Whether `title` can be saved for the mode `id` (nil for a new one).
    public static func canName(_ title: String, id: String?, in modes: [HubMode]) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 40
            && !modes.contains { $0.id != id && $0.title.trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() }
    }
}

extension HubChatCharacterPicker {
    /// The modes this chat can switch to, in the user's order.
    public var choices: [HubMode] { modes ?? HubMode.earlier(main: mainId, voice: voiceId, unrestricted: unrestrictedId) }

    /// The mode answering now; a call can differ from what the chat chose.
    public var current: HubMode? {
        let answering = currentId ?? selectedId
        return choices.first { $0.id == selectedId && $0.unrestricted } ?? choices.first { $0.id == answering }
            ?? choices.first { $0.id == selectedId } ?? choices.first
    }

    /// Where a refused question can be asked again; nil when this chat is there already.
    public var retry: HubMode? {
        guard !unlocked, let unrestrictedId else { return nil }
        return choices.first { $0.id == unrestrictedId }
    }

    /// The mode a request to Siri named, by id or by one of the three earlier words.
    public func mode(for route: HubSiriRoute) -> HubMode? {
        if let id = route.modeId, let mode = choices.first(where: { $0.id == id }) { return mode }
        let id: String?
        switch route.mode {
        case "smart": id = mainId
        case "fast": id = voiceId
        case "unrestricted": id = unrestrictedId
        default: id = nil
        }
        return choices.first { $0.id == id }
    }
}

public enum HubModeChange {
    case order([String])
    /// The mode of calls, new chats and chats in which none was chosen.
    case newChats(String)
    /// The model that works on the PC; nil lets HUB pick a quick one.
    case computer(HubCharacterSettings.Character.Route?)
    case delete(String)

    var command: [String: Any] {
        switch self {
        case .order(let ids): return ["action": "mode-order", "ids": ids]
        case .newChats(let id): return ["action": "mode-default", "id": id]
        case .computer(let route):
            let encoded = route.flatMap { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
            return ["action": "computer-model", "route": encoded ?? (NSNull() as Any)]
        case .delete(let id): return ["action": "mode-delete", "id": id]
        }
    }
}

/// What a save does with the second model of a mode.
public enum HubModeFallback {
    /// HUB on the PC does not have them yet, so nothing is said about it.
    case unsaid
    case none
    case model(HubCharacterSettings.Character.Route)
}

extension HubConversationAPI {
    public func changeModes(_ change: HubModeChange) async throws -> HubCharacterSettings {
        try await modeCommand(change.command)
    }

    /// Makes a mode (`id` nil) or changes one.
    public func saveMode(id: String?, title: String, icon: String, unrestricted: Bool,
                         route: HubCharacterSettings.Character.Route, fallback: HubModeFallback = .unsaid,
                         instructions: String) async throws -> HubCharacterSettings {
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(route))
        var mode: [String: Any] = ["title": title.trimmingCharacters(in: .whitespacesAndNewlines), "icon": icon,
                                   "unrestricted": unrestricted, "route": encoded, "instructions": instructions]
        switch fallback {
        case .unsaid: break
        case .none: mode["fallback"] = NSNull()
        case .model(let second): mode["fallback"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(second))
        }
        return try await modeCommand(["action": "mode-save", "id": id.map { $0 as Any } ?? (NSNull() as Any), "mode": mode])
    }

    /// Every choice made in a chat counts the settings up too, so the change is
    /// made on what is saved right now.
    private func modeCommand(_ command: [String: Any]) async throws -> HubCharacterSettings {
        let headers = ["x-hub-characters": "1", "x-hub-mode-change": "1"]
        var command = command
        command["revision"] = try await characterSettings().revision
        let data = try await requestData("api/hub/characters", headers: headers, body: JSONSerialization.data(withJSONObject: command))
        return try JSONDecoder().decode(HubCharacterSettings.self, from: data)
    }
}
