#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Invented answers for the Settings pages, so they can be reviewed in
/// simulator pictures. Nil for anything else.
enum HubSettingsFixture {
    static func data(for request: URLRequest) -> Data? {
        if let tidy = HubKnowledgeTidyFixture.data(for: request) ?? HubBrainFixture.data(for: request) { return tidy }
        if request.url?.path == "/api/hub/backup", request.value(forHTTPHeaderField: "x-hub-backup") == "1" { return backup(opened: request.httpMethod == "POST") }
        guard request.httpMethod == "GET", let url = request.url, url.query == nil else { return nil }
        func asked(_ header: String) -> Bool { request.value(forHTTPHeaderField: header) == "1" }
        switch url.path {
        case "/api/hub/instructions" where asked("x-hub-instructions"): return Data(instructions.utf8)
        case "/api/hub/voice/settings" where asked("x-hub-speech-settings"): return Data(#"{"revision":2,"speech":\#(speech)}"#.utf8)
        case "/api/hub/voice/speech-models" where asked("x-hub-speech-models"): return Data(#"{"download":null}"#.utf8)
        case "/api/hub/voice/soniox" where asked("x-hub-speech-settings"): return Data(#"{"configured":true}"#.utf8)
        case "/api/hub/tools" where asked("x-hub-tools"): return Data(tools.utf8)
        case "/api/hub/memory" where asked("x-hub-memory"): return Data(knowledge.utf8)
        case "/api/hub/models" where asked("x-hub-models"): return Data(models.utf8)
        case "/api/hub/mail" where asked("x-hub-mail"):
            return Data(#"{"configured":true,"address":"sample@example.com","accounts":["sample@example.com","work@example.com"],"drafts":[]}"#.utf8)
        case "/api/hub/3d" where asked("x-hub-3d"): return Data(#"{"huggingFace":{"configured":false}}"#.utf8)
        case "/hub/bookmarks" where asked("x-hub-bookmarks"): return Data(#"{"revision":1,"sessionIds":["fixture-soup"]}"#.utf8)
        default: return nil
        }
    }

    private static func backup(opened: Bool) -> Data {
        let now = Date().timeIntervalSince1970 * 1_000
        let items: [[String: Any]] = [0.3, 1.3, 2.3, 3.3, 9.3].map { days in
            ["id": "copy-\(days)", "at": now - days * 86_400_000, "files": 9_131, "bytes": 376_000_000 - Int(days * 2_000_000), "added": 4_200_000, "skipped": 0]
        }
        var value: [String: Any] = ["running": false, "last": items[0], "next": now + 60_000_000, "items": items,
                                    "away": ["found": true, "on": true, "running": false, "last": now - 25_000_000, "bytes": 304_000_000],
                                    "test": ["at": now - 400_000_000, "ok": true, "files": 9_120],
                                    // The answer to asking for the code.
                                    "code": "0000-1111-2222-3333-4444-5555-6666-7777"]
        if opened { value["restored"] = "HUB backup sample" }
        return (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
    }

    private static let hash = String(repeating: "a", count: 64)

    private static let instructions = #"""
    {"shared":[
      {"id":"SOUL.md","name":"How it behaves","content":"Be calm and direct. Say so when something is not known.","hash":"\#(hash)","editable":true,"scope":"Every chat"},
      {"id":"USER.md","name":"About you","content":"Likes woodworking. Studies in the mornings.","hash":"\#(hash)","editable":true,"scope":"Every chat"}],
     "characters":[{"id":"11111111-1111-4111-8111-111111111111","name":"Assistant","role":"Smart",
      "instructions":{"id":"character:11111111-1111-4111-8111-111111111111","name":"Assistant","content":"Be concise.","hash":"\#(hash)","editable":true,"scope":"Smart"}}]}
    """#

    static let speech = #"{"stt":{"engine":"soniox","model":"live"},"tts":{"engine":"supertonic","model":"supertonic-3","voice":"F5","language":"en"},"attention":{"idleSeconds":60,"wakePhrases":["Hey there"],"contextSeconds":30}}"#

    static let speechCatalog = #"{"stt":[{"engine":"soniox","model":"live","available":true},{"engine":"whisper","model":"base","available":false,"downloadable":true}],"tts":[{"engine":"supertonic","model":"supertonic-3","available":true,"voices":["F5","M2"]}]}"#

    private static let tools: String = {
        let list = [("web_search", "Search the web and read the pages it finds."), ("web_fetch", "Read one web page."),
                    ("hub_memory_search", "Look something up in Knowledge."), ("hub_memory_save", "Keep something for later."),
                    ("hub_planner", "Add or change events and to-dos."), ("hub_view_screen", "Look at the screen you are sharing."),
                    ("hub_browser", "Use a web browser on the PC."), ("read", "Read a file on the PC."), ("write", "Write a file on the PC."),
                    ("bash", "Run a command on the PC.")]
        let rows = list.map { #"{"name":"\#($0.0)","description":"\#($0.1)","hostRegistered":true,"contexts":1,"characterContexts":[]}"# }
        return #"{"tools":[\#(rows.joined(separator: ","))],"characters":[],"services":{"browser":{"ready":true,"installed":true,"version":"1.0"}},"meaning":"Sample tools"}"#
    }()

    private static let knowledge = #"""
    {"enabled":true,"status":"ready","todayEstimatedCost":0.04,"monthEstimatedCost":0.61,"notes":128,"embedding":"ready",
     "historyArchivesReady":true,"counts":{"done":212,"queued":2,"failed":0},"outcomes":{"organized":180,"archive-only":32},
     "settings":{"enabled":true,"provider":"fixture","model":"fixture-small","reasoningEffort":"","dailyBudget":0.5,"monthlyBudget":8,
      "inputPrice":0.2,"outputPrice":0.8,"idleSeconds":300,"mode":"automatic","channels":["pwa","voice"],
      "categories":["projects","people","preferences"],"detail":"balanced","language":"auto","assistantEvidence":"confirmed-only",
      "linking":"inline","maxLinks":5,"duplicatePolicy":"merge","instructions":"","reflections":true,"profileSuggestions":true,"extractMemories":true,"describePhotos":false}}
    """#

    private static let models = #"""
    {"providers":[{"id":"fixture","name":"Sample Provider"},{"id":"other","name":"Other Provider"}],"stale":false,"refreshedAt":"2026-11-14T17:45:00.000Z","models":[
     {"provider":"fixture","id":"fixture-model","name":"Sample Large","description":"For careful, longer work.","contextWindow":200000,"maxTokens":32000,
      "input":["text","image"],"tools":true,"reasoning":true,"pricing":{"input":3,"output":15},
      "efforts":[{"id":"low","name":"Low"},{"id":"high","name":"High"}],"defaultEffort":"low","enabled":true,"available":true,"favorite":true},
     {"provider":"fixture","id":"fixture-small","name":"Sample Small","description":"Quick answers.","contextWindow":128000,"maxTokens":8000,
      "input":["text"],"tools":true,"reasoning":false,"pricing":{"input":0.2,"output":0.8},"enabled":true,"available":true},
     {"provider":"other","id":"other-model","name":"Another Model","contextWindow":64000,"input":["text"],"tools":false,"reasoning":false,"enabled":false,"available":true}]}
    """#
}
#endif