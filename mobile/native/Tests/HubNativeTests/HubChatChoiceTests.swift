import XCTest
@testable import HubNative

final class HubChatChoiceTests: XCTestCase {
    private func call(_ sequence: Int, _ arguments: String, title: String = "hub_ask_choice", failed: Bool = false) -> HubChatActivity {
        HubChatActivity(sequence: sequence, title: title, detail: arguments, turn: 1, failed: failed)
    }

    func testNewestChoiceAfterTheUsersLastMessageShows() {
        let activity = [
            call(4, #"{"question":"Old?","options":["A","B"]}"#),
            call(9, #"{"question":"  Send this photo   to Hugging Face? ","options":[{"label":"Yes","detail":"Uses today's free quota"},{"label":"No"}],"other":false}"#),
        ]
        let choice = HubChatChoice.pending(in: activity, afterUserMessage: "6")
        XCTAssertEqual(choice?.sequence, 9)
        XCTAssertEqual(choice?.question, "Send this photo to Hugging Face?")
        XCTAssertEqual(choice?.options.map(\.label), ["Yes", "No"])
        XCTAssertEqual(choice?.options.first?.detail, "Uses today's free quota")
        XCTAssertEqual(choice?.other, false)
    }

    func testAnsweredOrInvalidChoicesDoNotShow() {
        let asked = call(4, #"{"question":"Q?","options":["A","B"]}"#)
        XCTAssertNil(HubChatChoice.pending(in: [asked], afterUserMessage: "5"))
        XCTAssertNil(HubChatChoice.pending(in: [call(9, #"{"question":"Q?","options":["A"]}"#)], afterUserMessage: nil))
        XCTAssertNil(HubChatChoice.pending(in: [call(9, #"{"question":"Q?","options":["Yes","yes"]}"#)], afterUserMessage: nil))
        XCTAssertNil(HubChatChoice.pending(in: [call(9, #"{"options":["A","B"]}"#)], afterUserMessage: nil))
        XCTAssertNil(HubChatChoice.pending(in: [call(9, #"{"question":"Q?","options":["A","B"]}"#, failed: true)], afterUserMessage: nil))
        XCTAssertNil(HubChatChoice.pending(in: [call(9, #"{"question":"Q?","options":["A","B"]}"#, title: "hub_find_chat")], afterUserMessage: nil))
        XCTAssertEqual(HubChatChoice.pending(in: [call(9, #"{"question":"Q?","options":["A","B"]}"#)], afterUserMessage: nil)?.other, true)
    }
}
