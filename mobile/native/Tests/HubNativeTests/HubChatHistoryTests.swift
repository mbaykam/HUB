import Foundation
import XCTest
@testable import HubNative

final class HubChatHistoryTests: XCTestCase {
    private func snapshot(cursor: Int, first: Int, hasMore: Bool = true) throws -> HubChatSnapshot {
        let frame = try JSONDecoder().decode(HubChatStreamFrame.Value.self, from: Data("""
        {"type":"snapshot","cursor":\(cursor),"hasMore":\(hasMore),"records":[
          {"event":{"type":"assistant/message","seq":\(first),"data":{"turn":1,
            "message":{"content":[{"type":"text","text":"Response \(first)"}]}}}}
        ]}
        """.utf8))
        var timeline = HubChatTimeline()
        timeline.start(frame)
        return timeline.snapshot
    }

    private func page(first: Int?, hasMore: Bool = true, visible: Bool = true) -> HubChatHistoryPage {
        HubChatHistoryPage(messages: visible ? [HubChatMessage(id: String(first!), role: "user", text: "Earlier", turn: 1, photos: [])] : [],
                           hasMore: hasMore, firstSequence: first, activity: [], usageByTurn: [:])
    }

    func testReconnectRepagesPreviouslyVisibleExtentAgainstNewCursorWithoutDuplicates() throws {
        var history = HubChatHistoryWindow()
        history.follow(try snapshot(cursor: 100, first: 90))
        let first = try XCTUnwrap(history.begin())
        XCTAssertEqual(first.cursor, 100)
        XCTAssertEqual(first.before, 90)
        XCTAssertTrue(history.receive(page(first: 60), for: first))
        let stale = try XCTUnwrap(history.begin())

        history.follow(try snapshot(cursor: 150, first: 120))
        XCTAssertTrue(history.restoring)
        XCTAssertTrue(history.messages.isEmpty)
        XCTAssertFalse(history.receive(page(first: 30), for: stale))
        let replacement = try XCTUnwrap(history.begin())
        XCTAssertEqual(replacement.cursor, 150)
        XCTAssertEqual(replacement.before, 120)
        XCTAssertTrue(history.receive(page(first: 90), for: replacement))
        XCTAssertTrue(history.restoring)
        XCTAssertFalse(history.receive(page(first: 90), for: replacement))
        let older = try XCTUnwrap(history.begin())
        XCTAssertTrue(history.receive(page(first: 60), for: older))
        XCTAssertFalse(history.restoring)
        XCTAssertEqual(history.messages.map(\.id), ["60", "90"])
        XCTAssertTrue(history.hasMore)
    }

    func testLiveUpdatesAtSameOpeningCursorKeepLoadedPagesAndPendingRequest() throws {
        var history = HubChatHistoryWindow()
        let opening = try snapshot(cursor: 100, first: 90)
        history.follow(opening)
        let first = try XCTUnwrap(history.begin())
        XCTAssertTrue(history.receive(page(first: 60), for: first))
        let pending = try XCTUnwrap(history.begin())
        history.follow(opening)
        XCTAssertEqual(history.messages.map(\.id), ["60"])
        XCTAssertEqual(history.loading, pending)
        XCTAssertTrue(history.receive(page(first: 30, hasMore: false), for: pending))
        XCTAssertNil(history.begin())
    }

    func testHiddenOnlyPagesAdvanceAndEmptyTerminalPageStops() throws {
        var history = HubChatHistoryWindow()
        history.follow(try snapshot(cursor: 100, first: 90))
        let first = try XCTUnwrap(history.begin())
        XCTAssertTrue(history.receive(page(first: 60, visible: false), for: first))
        let next = try XCTUnwrap(history.begin())
        XCTAssertEqual(next.before, 60)
        XCTAssertTrue(history.receive(page(first: nil, hasMore: false, visible: false), for: next))
        XCTAssertNil(history.begin())
        XCTAssertFalse(history.hasMore)
    }

    func testNonProgressingPagesFailAndRetriesRejectCancelledResponses() throws {
        var history = HubChatHistoryWindow()
        history.follow(try snapshot(cursor: 100, first: 90))
        let first = try XCTUnwrap(history.begin())
        XCTAssertFalse(history.receive(page(first: 90), for: first))
        XCTAssertTrue(history.failed)
        let retry = try XCTUnwrap(history.begin())
        XCTAssertFalse(history.failed)
        history.cancel(retry)
        let replacement = try XCTUnwrap(history.begin())
        XCTAssertNotEqual(retry, replacement)
        XCTAssertFalse(history.receive(page(first: 60), for: retry))
        XCTAssertEqual(history.loading, replacement)
        history.fail(replacement)
        XCTAssertNil(history.loading)
        XCTAssertTrue(history.failed)
    }

    func testNewViewHasNoOtherConversationsHistoryAndOlderOpeningNeedsNoRefill() throws {
        var history = HubChatHistoryWindow()
        history.follow(try snapshot(cursor: 100, first: 90))
        let request = try XCTUnwrap(history.begin())
        XCTAssertTrue(history.receive(page(first: 60), for: request))
        history.follow(try snapshot(cursor: 110, first: 30))
        XCTAssertFalse(history.restoring)
        XCTAssertTrue(history.messages.isEmpty)
        let otherConversation = HubChatHistoryWindow()
        XCTAssertTrue(otherConversation.messages.isEmpty)
        XCTAssertFalse(otherConversation.hasMore)
    }
}
