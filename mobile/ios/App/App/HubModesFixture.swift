#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Invented modes that can really be changed, for the simulator pictures.
/// It follows the rules of HUB on the PC (host/modes.ts), which has its own tests.
final class HubModesFixture {
    static let shared = HubModesFixture()
    private static let main = "11111111-1111-4111-8111-111111111111"
    private static let calls = "22222222-2222-4222-8222-222222222222"
    private static let study = "33333333-3333-4333-8333-333333333333"
    private static let free = "44444444-4444-4444-8444-444444444444"

    private let lock = NSLock()
    private var revision = 7
    private var voice = HubModesFixture.calls
    private var newChats = HubModesFixture.main
    private var chosen: [String: String] = [:]
    private var computer: [String: Any]?
    private var modes: [[String: Any]] = [
        ["id": HubModesFixture.main, "title": "Smart", "icon": "sparkles", "unrestricted": false, "made": false],
        ["id": HubModesFixture.calls, "title": "Fast", "icon": "bolt", "unrestricted": false, "made": false],
        ["id": HubModesFixture.study, "title": "Study", "icon": "book", "unrestricted": false, "made": true,
         "fallback": ["provider": "other", "model": "other-model"]],
        ["id": HubModesFixture.free, "title": "Unrestricted", "icon": "lock.open.fill", "unrestricted": true, "made": false],
    ]
    private var characters: [[String: Any]] = [
        HubModesFixture.character(HubModesFixture.main, "Fixture Mira", "Be concise."),
        HubModesFixture.character(HubModesFixture.calls, "Fixture voice", "Use short replies."),
        HubModesFixture.character(HubModesFixture.study, "Study", "Explain things step by step, then ask me three questions."),
        HubModesFixture.character(HubModesFixture.free, "Fixture open", ""),
    ]

    private static func character(_ id: String, _ name: String, _ instructions: String) -> [String: Any] {
        ["id": id, "name": name, "avatar": "mint", "description": "", "instructions": instructions,
         "route": ["provider": "fixture", "model": "fixture-model"], "tools": ["mode": "inherit"]]
    }

    func answer(for request: URLRequest, body: () -> [String: Any]?) -> Data? {
        guard request.url?.path == "/api/hub/characters", request.value(forHTTPHeaderField: "x-hub-characters") == "1" else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        if let session = query?.first(where: { $0.name == "sessionId" })?.value { return json(picker(session)) }
        if request.httpMethod == "POST" {
            guard let command = body(), change(command) else { return nil }
            revision += 1
            // HUB also says whether a choice waits for the running reply.
            return json(settings().merging(["pending": false]) { old, _ in old })
        }
        return json(settings())
    }

    private func change(_ command: [String: Any]) -> Bool {
        let id = command["id"] as? String
        switch command["action"] as? String {
        case "select":
            guard let session = command["sessionId"] as? String, let id else { return false }
            chosen[session] = id
        case "mode-default": newChats = id ?? newChats
        case "computer-model": computer = command["route"] as? [String: Any]
        case "mode-order":
            let ids = command["ids"] as? [String] ?? []
            modes = ids.compactMap { id in modes.first { $0["id"] as? String == id } }
        case "mode-delete":
            guard id != HubModesFixture.main else { return false }
            modes.removeAll { $0["id"] as? String == id }
            characters.removeAll { $0["id"] as? String == id }
            if voice == id { voice = HubModesFixture.main }
            if newChats == id { newChats = HubModesFixture.main }
            chosen = chosen.filter { $0.value != id }
        case "mode-save":
            guard let mode = command["mode"] as? [String: Any] else { return false }
            let target = id ?? UUID().uuidString.lowercased()
            let old = modes.first { $0["id"] as? String == target }
            var next: [String: Any] = ["id": target, "title": mode["title"] ?? "", "icon": mode["icon"] ?? "sparkles",
                                       "unrestricted": mode["unrestricted"] ?? false, "made": old?["made"] ?? true]
            // Not named: kept. Null: taken away.
            next["fallback"] = mode.keys.contains("fallback") ? mode["fallback"] as? [String: Any] : old?["fallback"]
            var character = characters.first { $0["id"] as? String == target } ?? Self.character(target, mode["title"] as? String ?? "", "")
            character["instructions"] = mode["instructions"]
            character["route"] = mode["route"]
            if let index = modes.firstIndex(where: { $0["id"] as? String == target }) { modes[index] = next } else { modes.append(next) }
            if let index = characters.firstIndex(where: { $0["id"] as? String == target }) { characters[index] = character } else { characters.append(character) }
        default: return false
        }
        return true
    }

    private func settings() -> [String: Any] {
        ["revision": revision, "mainId": HubModesFixture.main, "voiceId": voice, "defaultId": newChats, "modes": modes, "characters": characters, "fallbacks": !HubScheduleFixture.older,
         "computer": ["route": computer ?? ["provider": "fixture", "model": "fixture-model"], "chosen": computer != nil] as [String: Any],
         "tools": [["name": "hub_view_screen", "description": "Read one consented frame"]]]
    }

    private func picker(_ session: String) -> [String: Any] {
        let selected = chosen[session] ?? newChats
        let rows: [[String: Any]] = characters.map { ["id": $0["id"] ?? "", "name": $0["name"] ?? "", "role": "", "model": "fixture / fixture-model"] }
        var value: [String: Any] = ["revision": revision, "selectedId": selected, "currentId": selected, "pending": false, "canSelect": true,
                                    "mainId": HubModesFixture.main, "voiceId": voice, "defaultId": newChats, "modes": modes, "characters": rows]
        if let free = modes.first(where: { $0["unrestricted"] as? Bool == true })?["id"] { value["unrestrictedId"] = free }
        return value
    }

    private func json(_ value: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: value) }
}
#endif
