import Foundation
import XCTest
@testable import HubNative

final class HubResultCardTests: XCTestCase {
    private func activity(_ meta: [String: Any]) throws -> HubChatActivity? {
        try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self, from: JSONSerialization.data(withJSONObject: [
            "type": "tool/result", "seq": 9,
            "data": ["turn": 2, "message": ["content": [["type": "tool-result", "toolCallId": "c1", "isError": false]]], "meta": meta]])).activity
    }

    func testCardsArriveAndBadOnesAreDropped() throws {
        let entry = try XCTUnwrap(activity(["kind": "hub-results", "items": [
            ["name": "Wool jacket", "url": "https://shop.example/1", "site": "shop.example", "image": "https://cdn.example/1.jpg", "price": "£64", "before": "£95", "tag": "Best buy"],
            ["name": "Again", "url": "https://shop.example/1", "site": "shop.example"],
            ["name": "Script", "url": "javascript:alert(1)", "site": ""], ["name": 5]]]))
        XCTAssertEqual(entry.results?.map(\.name), ["Wool jacket"])
        XCTAssertEqual(entry.results?.first?.price, "£64")
        XCTAssertNil(entry.results?.first?.seller)
        XCTAssertEqual(HubResultCard.latest([entry, HubChatActivity(sequence: 10, title: "x", detail: nil, turn: 2, failed: false)])?.count, 1)
    }

    func testMalformedCardsNeverBreakTheEvent() throws {
        XCTAssertNotNil(try activity(["kind": "hub-results", "items": "nonsense"]))
        XCTAssertNil(try activity(["kind": "hub-results", "items": "nonsense"])?.results)
        XCTAssertNil(try activity(["kind": "hub-research", "queries": [], "sources": [], "failed": 0, "elapsedMs": 0, "tokens": 0])?.results)
    }
}
