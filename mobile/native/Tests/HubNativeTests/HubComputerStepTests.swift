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

    func testAnUnknownResultShapeNeverBreaksTheEvent() throws {
        XCTAssertNil(try result("plain text").activity?.photo)
        XCTAssertNil(try result([["type": "image", "attachment": ["attachmentId": 5]], 3]).activity?.photo)
        XCTAssertEqual(try result([]).activity?.title, "Tool result")
    }
}