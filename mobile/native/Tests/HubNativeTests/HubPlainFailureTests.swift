import XCTest
@testable import HubNative

final class HubPlainFailureTests: XCTestCase {
    func testSaysWhatToDo() {
        let cases: [(String, String)] = [
            (#"402 {"error":{"message":"This request requires more credits, or fewer max_tokens."}}"#, "out of credit"),
            ("Fable 5.2 requires usage credits. Switch to another model", "does not include this model"),
            ("429 Too Many Requests", "in a minute"),
            ("401 Unauthorized", "sign in"),
            (#"404 {"error":"No endpoints found for sample/model"}"#, "not offered any more"),
            ("TypeError: fetch failed", "internet"),
            ("529 Overloaded", "has a problem right now"),
            ("prompt is too long: 210000 tokens", "too long"),
            (#"{"type":"error","x":1}"#, "did not answer"),
            ("TOOL_ERROR", "did not answer"),
            ("", "Try again"),
        ]
        for (raw, expected) in cases { XCTAssertTrue(HubPlainFailure.text(raw).contains(expected), "\(raw) -> \(HubPlainFailure.text(raw))") }
        XCTAssertEqual(HubPlainFailure.text("You've hit your session limit · resets 3pm"), "You've hit your session limit · resets 3pm")
        XCTAssertEqual(HubPlainFailure.text("The photo is too large."), "The photo is too large.")
    }

    func testAModeThatWasNotSavedSaysWhy() {
        XCTAssertTrue(HubModeFailure(answer: Data(#"{"error":"mode-title-taken"}"#.utf8)).message.contains("already has this name"))
        XCTAssertTrue(HubModeFailure(answer: Data("x".utf8)).message.contains("Choose the model again"))
    }
}
