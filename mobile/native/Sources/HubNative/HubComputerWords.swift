import Foundation

/// What the assistant does on the PC, in plain words: "Clicking Save" while it
/// goes on, "Clicked Save" afterwards. Never the names of its tools.
public enum HubComputerWords {
    public static func isStep(_ tool: String?) -> Bool { tool?.contains("hub_desktop_") == true }

    /// The names behind ids such as "c12", as the last look at the screen
    /// listed them: `c12 button "Save" 640,700`.
    static func controls(in text: String) -> [String: String]? {
        struct Screen: Decodable { let controls: [String]? }
        guard text.contains("\"controls\""), let list = (try? JSONDecoder().decode(Screen.self, from: Data(text.utf8)))?.controls else { return nil }
        var names: [String: String] = [:]
        for line in list.prefix(120) {
            guard let id = line.split(separator: " ").first, let name = quoted(line) else { continue }
            names[String(id)] = String(name.prefix(60))
        }
        return names
    }

    /// Nil for anything that is not a step on the PC.
    public static func doing(_ tool: String, arguments: String?, controls: [String: String] = [:]) -> String? {
        guard isStep(tool) else { return nil }
        if tool.hasSuffix("_look") { return "Looking at the PC screen" }
        let given = arguments.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } ?? [:]
        let steps = given["steps"] as? [[String: Any]] ?? [given]
        var words: [String] = []
        for step in steps {
            guard let action = step["action"] as? String, let verb = verbs[action] else { continue }
            let name = pointed.contains(action) ? (step["control"] as? String).flatMap { controls[$0] } : nil
            let word = name.map { verb + " " + $0 } ?? verb
            if !words.contains(word) { words.append(word) }
        }
        guard !words.isEmpty else { return "Using the PC" }
        return words.prefix(3).enumerated().map { $0.offset == 0 ? $0.element : $0.element.prefix(1).lowercased() + $0.element.dropFirst() }.joined(separator: ", ")
    }

    /// HUB says `Click button "Save"`; a finished step reads "Clicked Save".
    public static func done(_ name: String) -> String {
        name.components(separatedBy: " · ").map(past).joined(separator: " · ")
    }

    private static let pointed: Set<String> = ["click", "double_click", "right_click"]
    private static let verbs = [
        "click": "Clicking", "double_click": "Double-clicking", "right_click": "Right-clicking", "move": "Moving the pointer",
        "drag": "Dragging", "scroll": "Scrolling", "type": "Typing", "keys": "Pressing keys", "focus": "Switching window",
    ]

    private static func past(_ step: String) -> String {
        for (now, then) in [("Click ", "Clicked"), ("Double-click ", "Double-clicked"), ("Right-click ", "Right-clicked"),
                            ("Point at ", "Pointed at"), ("Drag ", "Dragged")] where step.hasPrefix(now) {
            let rest = String(step.dropFirst(now.count))
            if let name = quoted(rest) { return then + " " + name }
            // A place in pixels says nothing to a person.
            if rest.first?.isNumber == true { return now == "Point at " ? "Moved the pointer" : now == "Drag " ? "Dragged something" : then }
            return then + " a " + (rest.split(separator: " ").first.map(String.init) ?? "button")
        }
        if step.hasPrefix("Scroll ") { return "Scrolled " + step.dropFirst(7) }
        if step.hasPrefix("Type ") { return "Typed " + step.dropFirst(5) }
        if step.hasPrefix("Press ") {
            return "Pressed " + step.dropFirst(6).split(separator: "+").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "+")
        }
        return step == "Bring a window to the front" ? "Switched window" : step
    }

    private static func quoted(_ text: String) -> String? {
        guard let first = text.firstIndex(of: "\""), let last = text.lastIndex(of: "\""), first < last else { return nil }
        let name = text[text.index(after: first)..<last].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}