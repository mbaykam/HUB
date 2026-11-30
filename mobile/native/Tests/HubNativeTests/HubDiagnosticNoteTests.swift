import XCTest
@testable import HubNative

final class HubDiagnosticNoteTests: XCTestCase {
    func testNotesEncodeShortFieldsWithMillisecondTimes() throws {
        let note = HubDiagnosticNote(area: "screen", step: "picker-failed", detail: String(repeating: "x", count: 400),
                                     at: Date(timeIntervalSince1970: 1_800_000_000.25), build: "39")
        XCTAssertEqual(note.detail?.count, 300)
        XCTAssertEqual(note.at, 1_800_000_000_250)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(["notes": [note]])) as? [String: [[String: Any]]]
        XCTAssertEqual(object?["notes"]?.first?["step"] as? String, "picker-failed")
        XCTAssertEqual(object?["notes"]?.first?["build"] as? String, "39")
    }
}
