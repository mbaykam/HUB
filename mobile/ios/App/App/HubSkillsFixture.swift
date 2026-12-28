#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Invented skills that can really be switched, added and changed, for the
/// simulator pictures. It follows HUB on the PC (host/knowledge-skills.ts),
/// which has its own tests.
final class HubSkillsFixture {
    static let shared = HubSkillsFixture()
    /// Every chat then shows replies made with skills.
    static let chatAsked = ProcessInfo.processInfo.arguments.contains("--hub-native-skills-fixture")

    private let lock = NSLock()
    private var skills: [[String: Any]] = [
        make("learn", "Learn", "graduationcap", "Teaches you something step by step until you can do it yourself, instead of only giving the answer.",
             "Teach me how gear ratios work, I keep mixing them up",
             "Use when the user wants to understand something, not only get it done: teach me, explain why or how it works, quiz me, flashcards, \"I keep mixing these up\", what to study first. Not for a quick fact, a translation, news or fixing something that is broken right now.",
             "# Learn\n\nThe aim is that the user can do or explain this without you, today and next week.\n\n## 1. Find out where they are\n\nRead their message for three things before you teach:\n- What is the idea behind the question?\n- What do they have already?\n- What is in the way?\n\n## 2. Teach in small turns\n\nEach reply moves them one step forward and gives them one thing to do."),
        make("deep-research", "Deep research", "text.magnifyingglass", "Reads many sources on one question, checks the important claims and gives you a report you can rely on.",
             "Research which used EVs hold up best after 5 years", "Use when a question needs many sources weighed against each other.", "# Deep research\n\nFind out what is true and how sure that is."),
        make("canvas-design", "Canvas design", "paintpalette", "Designs a finished poster, cover, card or print as a picture or PDF and sends it to your phone.",
             "Make an A3 poster for my garage with a mountain road at dusk", "Use when the user wants a finished, still design.", "# Canvas design\n\nDecide the idea, draw it, look at it, correct it."),
        make("skill-creator", "Skill creator", "wand.and.stars", "Turns something you explain, or something that just worked, into a complete skill page HUB can use again.",
             "Make a skill for how I like my trip plans", "Use when the user wants a new skill.", "# Skill creator\n\nCollect, write, try, save."),
        ["id": "fixture-skill", "name": "weekly-review", "title": "Weekly review", "description": "Review progress", "requiredTools": ["read"],
         "hash": String(repeating: "a", count: 64), "content": "Gather the latest updates.", "group": "yours", "enabled": true],
        ["id": "fixture-tiles", "name": "tile-layout", "title": "Tile layout for a small bathroom floor", "requiredTools": [String](),
         "description": "Use when the user asks how to lay tiles, where to start, or how many boxes to buy", "hash": String(repeating: "b", count: 64),
         "content": "Start in the middle.", "group": "learned", "enabled": true],
        ["id": "fixture-label", "name": "label-photo", "title": "Reading a parts label", "requiredTools": [String](),
         "description": "Use when the user sends a photo of a label, a type plate or a part number", "hash": String(repeating: "c", count: 64),
         "content": "Read the number twice.", "group": "learned", "enabled": false],
    ]

    private static func make(_ name: String, _ title: String, _ icon: String, _ summary: String, _ example: String, _ description: String, _ content: String) -> [String: Any] {
        ["id": "builtin-" + name, "name": name, "title": title, "icon": icon, "summary": summary, "example": example, "description": description, "content": content,
         "requiredTools": [String](), "hash": String(repeating: "d", count: 64), "group": "default", "enabled": true, "original": true]
    }

    func answer(for request: URLRequest, body: () -> [String: Any]?) -> Data? {
        guard let url = request.url, url.path == "/api/hub/skills", request.value(forHTTPHeaderField: "x-hub-skills") == "1" else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if request.httpMethod == "POST" {
            guard let command = body(), change(command) else { return nil }
        } else if let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "name" })?.value {
            return skills.first { $0["name"] as? String == name }.flatMap { json(["skill": $0]) }
        }
        let list = skills.map { skill in skill.filter { $0.key != "content" } }
        return json(["skills": list, "issues": [Any]()])
    }

    private func change(_ command: [String: Any]) -> Bool {
        guard let name = command["name"] as? String else { return false }
        let index = skills.firstIndex { $0["name"] as? String == name }
        switch command["action"] as? String {
        case "set":
            guard let index, let on = command["enabled"] as? Bool else { return false }
            skills[index]["enabled"] = on
        case "reset":
            guard let index, skills[index]["original"] != nil else { return false }
            skills[index]["original"] = true
            skills[index]["hash"] = String(repeating: "d", count: 64)
        default:
            var skill = index.map { skills[$0] } ?? ["id": "fixture-" + name, "group": "yours", "enabled": true]
            for key in ["name", "title", "description", "summary", "example", "content", "requiredTools"] { skill[key] = command[key] }
            skill["hash"] = String(repeating: "e", count: 64)
            if skill["original"] != nil { skill["original"] = false }
            if let index { skills[index] = skill } else { skills.append(skill) }
        }
        return true
    }

    /// One reply made with a skill, and one that is being written with two.
    static func chat(now: Int) -> Data {
        func event(_ type: String, _ seq: Int, _ data: [String: Any]) -> [String: Any] {
            ["event": ["type": type, "seq": seq, "time": now - (60 - seq) * 1_000, "data": data] as [String: Any]]
        }
        func asked(_ seq: Int, _ words: String) -> [String: Any] {
            event("user/message", seq, ["source": ["kind": "user"], "content": [["type": "text", "text": words]]])
        }
        func call(_ seq: Int, _ turn: Int, _ tool: String, _ arguments: String) -> [String: Any] {
            event("tool/call", seq, ["turn": turn, "callId": "call-\(seq)", "name": tool, "arguments": arguments])
        }
        func loaded(_ seq: Int, _ turn: Int, _ name: String, _ title: String) -> [String: Any] {
            let block: [String: Any] = ["type": "tool-result", "toolCallId": "call-\(seq - 1)", "isError": false]
            return event("tool/result", seq, ["turn": turn, "message": ["content": [block]], "meta": ["kind": "hub-skill", "name": name, "title": title]])
        }
        let records: [[String: Any]] = [
            asked(1, "Teach me why a longer wrench makes it easier. I know it does but not why."),
            event("turn/start", 2, ["turn": 1]),
            call(3, 1, "hub_skill_read", #"{"name":"learn"}"#), loaded(4, 1, "learn", "Learn"),
            event("assistant/message", 5, ["turn": 1, "message": ["content": [["type": "text", "text": "You already have the main thing: same bolt, longer handle, less effort.\n\nImagine pushing 10 cm from the bolt and then 20 cm from it. For the same turn of the bolt your hand travels twice as far. If the work stays the same, what has to happen to the force?"]]]]),
            event("turn/end", 6, ["turn": 1, "reason": ["kind": "completed"]]),
            asked(7, "It halves! Now find out which torque wrenches are good, and plan the workshop day around it."),
            event("turn/start", 8, ["turn": 2]),
            call(9, 2, "hub_skill_read", #"{"name":"deep-research"}"#), loaded(10, 2, "deep-research", "Deep research"),
            call(11, 2, "hub_skill_read", #"{"name":"weekly-review"}"#), loaded(12, 2, "weekly-review", "Weekly review"),
            call(13, 2, "hub_web_research", #"{"question":"Which torque wrenches stay accurate?"}"#),
        ]
        return (try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "records": records] as [String: Any])) ?? Data()
    }

    private func json(_ value: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: value) }
}
#endif
