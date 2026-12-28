import Foundation
import XCTest
@testable import HubNative

final class HubComputerStepTests: XCTestCase {
    private let sha = "sha256:" + String(repeating: "a", count: 64)

    private func event(_ type: String, _ data: [String: Any]) throws -> HubChatStreamFrame.Entry.Event {
        try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self,
                                 from: JSONSerialization.data(withJSONObject: ["type": type, "seq": 4, "data": data]))
    }

    private func result(_ content: Any) throws -> HubChatStreamFrame.Entry.Event {
        try event("tool/result", ["turn": 1, "meta": ["kind": "hub-desktop", "name": "Click button \"Save\""],
                                  "message": ["content": [["type": "tool-result", "toolCallId": "c7", "isError": false, "content": content]]]])
    }

    func testAComputerStepCarriesWhatItDidAndWhatTheModelSaw() throws {
        let photo: [String: Any] = ["attachmentId": sha, "bytes": 1200, "mediaType": "image/png"]
        let step = try XCTUnwrap(result([["type": "text", "text": "{}"], ["type": "image", "attachment": photo]]).activity)
        XCTAssertEqual(step.detail, "Click button \"Save\"")
        XCTAssertEqual(step.photo?.attachmentId, sha)
        XCTAssertEqual(step.callID, "c7", "The result names the call it belongs to")
        XCTAssertEqual(try event("tool/call", ["turn": 1, "callId": "c7", "name": "hub_desktop_act", "arguments": "{}"]).activity?.callID, "c7")
    }

    func testStepsAreNamedInPlainWords() throws {
        let seen = try XCTUnwrap(result([["type": "text", "text": #"{"controls":["c1 edit \"\" 20,20","c12 button \"Save as\" 640,700 disabled"]}"#]]).activity?.controls)
        XCTAssertEqual(seen, ["c12": "Save as"])
        XCTAssertEqual(HubComputerWords.doing("hub_desktop_act", arguments: #"{"action":"click","control":"c12"}"#, controls: seen), "Clicking Save as")
        XCTAssertEqual(HubComputerWords.doing("hub_desktop_act", arguments: #"{"action":"click","x":4,"y":9}"#), "Clicking")
        XCTAssertEqual(HubComputerWords.doing("hub_desktop_act", arguments: #"{"steps":[{"action":"focus"},{"action":"type","text":"secret"}]}"#), "Switching window, typing")
        XCTAssertEqual(HubComputerWords.doing("hub_desktop_act", arguments: nil), "Using the PC")
        XCTAssertNil(HubComputerWords.doing("web_fetch", arguments: "{}"))
        XCTAssertEqual(HubComputerWords.doing("hub_pc", arguments: #"{"action":"open","target":"Chrome"}"#), "Opening Chrome")
        XCTAssertEqual(HubComputerWords.doing("hub_pc", arguments: #"{"action":"open","target":"https://www.youtube.com/results?search_query=secret"}"#), "Opening youtube.com")
        XCTAssertEqual(HubComputerWords.doing("hub_pc", arguments: #"{"action":"open","target":"C:\\Users\\Someone\\Plan.pdf"}"#), "Opening Plan.pdf")
        XCTAssertEqual(HubComputerWords.doing("hub_pc", arguments: #"{"action":"minimize"}"#), "Minimizing")
        XCTAssertEqual(HubComputerWords.doing("hub_pc", arguments: #"{"action":"type","text":"secret"}"#), "Typing")
        XCTAssertNil(HubComputerWords.doing("hub_pc_learned", arguments: "{}"))
        XCTAssertNil(HubComputerWords.doing("hub_use_pc", arguments: "{}"))

        XCTAssertEqual(HubComputerWords.done("Click button \"Save\" · nothing changed on the screen"), "Clicked Save · nothing changed on the screen")
        XCTAssertEqual(HubComputerWords.done("Click 120,300 · Type 4 characters · Press ctrl+s"), "Clicked · Typed 4 characters · Pressed Ctrl+S")
        XCTAssertEqual(HubComputerWords.done("Looked at the PC screen"), "Looked at the PC screen")
    }

    func testFinishedWorkIsOneShortLine() {
        XCTAssertEqual(HubWorkSummary.words(tools: ["hub_pc", "hub_desktop_look", "hub_desktop_act"], steps: 5), "Used the PC · 5 steps")
        XCTAssertEqual(HubWorkSummary.words(tools: ["hub_use_pc"], steps: 1, only: "Used the PC"), "Used the PC")
        XCTAssertEqual(HubWorkSummary.words(tools: ["web_search", "hub_use_pc"], steps: 2), "Used the PC and searched the web · 2 steps")
        XCTAssertEqual(HubWorkSummary.words(tools: ["hub_goals", "hub_planner"], steps: 3), "Worked on it · 3 steps")
    }

    func testAFailedStepSaysWhyWithoutABareCode() throws {
        func failed(_ code: String, _ content: Any) throws -> String? {
            try event("tool/result", ["turn": 1, "error": ["name": "Error", "code": code],
                                      "message": ["content": [["type": "tool-result", "toolCallId": "c7", "isError": true, "content": content]]]]).activity?.detail
        }
        XCTAssertEqual(try failed("TOOL_ERROR", [["type": "text", "text": "Error: The window is gone."]]), "The window is gone.")
        XCTAssertEqual(try failed("The page did not open", [["type": "text", "text": "x"]]), "The page did not open")
        XCTAssertEqual(try failed("TOOL_ERROR", 3), "TOOL_ERROR")
    }

    func testAnUnknownResultShapeNeverBreaksTheEvent() throws {
        XCTAssertNil(try result("plain text").activity?.photo)
        XCTAssertNil(try result([["type": "image", "attachment": ["attachmentId": 5]], 3]).activity?.photo)
        XCTAssertEqual(try result([]).activity?.title, "Tool result")
    }
}