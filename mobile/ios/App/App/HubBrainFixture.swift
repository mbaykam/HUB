#if DEBUG && targetEnvironment(simulator)
import Foundation

/// An invented brain of a useful size, so searching and walking through it can
/// be reviewed in simulator pictures. Only with its own launch argument.
enum HubBrainFixture {
    private struct Note { let id: String, title: String, text: String, topic: String }

    static let isOn = ProcessInfo.processInfo.arguments.contains("--hub-big-brain")

    private static let topics: [(id: String, title: String, notes: [(String, String)])] = [
        ("wood", "Woodwork", [
            ("Oak bench", "The bench for the hallway is made of oak, 120 cm long and 42 cm high. It is finished with hard wax oil, two thin coats with a day between them."),
            ("Finishing oils", "Hard wax oil is the easiest to repair: sand the spot and oil it again. Tung oil takes about a week to dry. Linseed oil turns light wood yellow."),
            ("Birch shelf", "Three boards of birch plywood on a hidden rail. The edges are sanded round and left without oil."),
            ("Workshop tools", "A hand plane, two chisels, a pull saw and a cordless drill. The plane needs a new blade in spring."),
            ("Sanding steps", "80, then 120, then 180 grit. Wet the wood once before the last step so the fibres stand up."),
            ("Dovetail practice", "Mark the tails first. Saw on the waste side of the line and clean up with the chisel."),
            ("Clamps to buy", "Four 60 cm clamps are missing for the next glue-up."),
        ]),
        ("cook", "Cooking", [
            ("Sourdough bread", "500 g flour, 350 g water, 100 g starter, 10 g salt. Bake at 240 °C for 40 minutes in a closed pot."),
            ("Olive oil from the market", "The stand by the bridge sells a green, peppery olive oil. One litre lasts about two months."),
            ("Lentil soup", "Red lentils, carrots, cumin and a spoon of olive oil at the end. Ready in 25 minutes."),
            ("Pizza dough", "Same flour as the bread, 65 % water, two days in the fridge."),
            ("Spice drawer", "Cumin, sumac, smoked paprika and oregano. The sumac is nearly empty."),
            ("Sunday breakfast", "Eggs, tomatoes, olives, white cheese and bread from the day before."),
        ]),
        ("trip", "Travel", [
            ("Weekend in Izmir", "The ferry leaves at 9:15. The market is best in the morning, the seaside in the evening."),
            ("Packing list", "Charger, rain jacket, book, reusable bottle and copies of the tickets."),
            ("Train to the coast", "Window seats on the right side have the view of the sea."),
            ("Camping gear", "The tent is waterproof again since it was treated with silicone oil in May."),
            ("Museum days", "Open until eight on Thursdays; free on the first Sunday of the month."),
        ]),
        ("home", "Home", [
            ("Squeaky door", "The bedroom door is quiet since a drop of machine oil on both hinges."),
            ("Heating", "The filter is changed every October. The spare one is on the top shelf."),
            ("Plants", "The fig needs water twice a week, the cactus once a month."),
            ("Paint colours", "The living room is warm white, the hallway a light sage green."),
            ("Bike", "Chain cleaned and oiled in September. Tyre pressure 4 bar."),
        ]),
        ("learn", "Learning", [
            ("Spanish words", "Ten new words a day, the hard ones again on Friday."),
            ("How to take notes", "One idea for each note, and a link to at least one older note."),
            ("Reading list", "Two novels, a book about bridges and one about bread."),
            ("Guitar", "Twenty minutes in the evening. Change the strings every three months."),
            ("Statistics course", "Lesson 6 is about confidence intervals. The exercises are due on Monday."),
        ]),
    ]

    private static let notes: [Note] = topics.flatMap { topic in
        topic.notes.enumerated().map { Note(id: "\(topic.id)-\($0.offset)", title: $0.element.0, text: $0.element.1, topic: topic.id) }
    }

    private static let chats = ["What oil for an oak bench?", "Bread that rises better", "Planning the Izmir weekend", "Why is the door squeaking?",
                                "A plan for the statistics exam", "Shelf over the desk", "Dinner for six", "New strings for the guitar"]
    private static let links = [("wood-0", "wood-1"), ("wood-0", "wood-4"), ("wood-2", "wood-4"), ("wood-3", "wood-5"), ("wood-0", "wood-6"), ("wood-1", "home-0"),
                                ("cook-0", "cook-3"), ("cook-1", "cook-2"), ("cook-0", "cook-5"), ("cook-2", "cook-4"), ("trip-0", "trip-1"), ("trip-0", "cook-1"),
                                ("trip-2", "trip-0"), ("trip-3", "trip-1"), ("home-4", "home-0"), ("learn-1", "learn-0"), ("learn-2", "cook-0"), ("learn-1", "learn-4"),
                                ("wood-0", "chat-0"), ("wood-1", "chat-0"), ("cook-0", "chat-1"), ("trip-0", "chat-2"), ("home-0", "chat-3"), ("learn-4", "chat-4"),
                                ("wood-2", "chat-5"), ("cook-2", "chat-6"), ("learn-3", "chat-7")]

    static var graph: String? {
        guard isOn else { return nil }
        return json([
            "nodes": notes.map { ["id": $0.id, "title": $0.title, "kind": "note"] }
                + chats.enumerated().map { ["id": "chat-\($0.offset)", "title": $0.element, "kind": "conversation"] },
            "edges": links.map { ["source": $0.0, "target": $0.1] },
            "domains": topics.map { ["id": $0.id, "title": $0.title, "status": "active"] },
            "memberships": notes.map { ["nodeId": $0.id, "domainId": $0.topic] },
            "similarities": [["source": "wood-1", "target": "cook-1", "score": 0.71], ["source": "home-4", "target": "wood-1", "score": 0.66]],
        ]).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func data(for request: URLRequest) -> Data? {
        guard isOn, let url = request.url, url.path == "/api/hub/memory", request.httpMethod == "GET" else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        switch value("view") {
        case "search":
            let words = value("q") ?? ""
            let found = notes.filter { $0.title.localizedStandardContains(words) || $0.text.localizedStandardContains(words) }
            return json(["nodes": found.map { ["id": $0.id, "title": $0.title, "kind": "note"] }])
        case "note":
            guard let note = notes.first(where: { $0.id == value("id") }) else {
                guard let id = value("id"), let at = Int(id.replacingOccurrences(of: "chat-", with: "")), chats.indices.contains(at) else { return nil }
                return json(["id": id, "title": chats[at], "kind": "conversation", "content": "**You:** \(chats[at])\n\n**Assistant:** Here is what worked last time, and what to try now."])
            }
            return json(["id": note.id, "title": note.title, "kind": "note", "content": "# \(note.title)\n\n\(note.text)\n\n## Next time\n\n- Write down what worked\n- Take a picture of the result"])
        default: return nil
        }
    }

    private static func json(_ value: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: value) }
}
#endif
