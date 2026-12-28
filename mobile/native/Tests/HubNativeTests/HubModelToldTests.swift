import XCTest
@testable import HubNative

final class HubModelToldTests: XCTestCase {
    func testInstructionsAreCutAtHeadings() throws {
        let told = try XCTUnwrap(HubModelTold(json: ##"{"model":"m-1","system":"You are Nova.\n\n# How you work\nAnswer first.\n```\n# not a heading\n```\n# User\nLikes tea.","tools":[{"name":"a"},{"name":"b"}],"messages":[{}]}"##))
        XCTAssertEqual(told.parts.map(\.title), ["", "How you work", "User"])
        XCTAssertTrue(told.parts[1].text.contains("# not a heading"))
        XCTAssertEqual(told.toolCount, 2)
        XCTAssertEqual(told.messageCount, 1)
        XCTAssertEqual(HubModelTold.tokens(9), 3)
    }

    func testBlocksAreJoinedAndNonsenseGivesNothing() {
        XCTAssertEqual(HubModelTold(json: ##"{"system":[{"type":"text","text":"# A\nx"},{"type":"text","text":"# B\ny"}]}"##)?.parts.map(\.title), ["A", "B"])
        XCTAssertNil(HubModelTold(json: "[]"))
    }
}
