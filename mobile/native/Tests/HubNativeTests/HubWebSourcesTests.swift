import Foundation
import XCTest
@testable import HubNative

final class HubWebSourcesTests: XCTestCase {
    private func result(_ meta: [String: Any]) throws -> HubChatStreamFrame.Entry.Event {
        try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self, from: JSONSerialization.data(withJSONObject: [
            "type": "tool/result", "seq": 9,
            "data": ["turn": 2, "message": ["content": [["type": "tool-result", "toolCallId": "c1", "isError": false]]], "meta": meta]]))
    }

    func testResearchResultBecomesSourcesOnTheActivity() throws {
        let event = try result(["kind": "hub-research", "queries": ["saylor crash"], "failed": 2, "elapsedMs": 14_200, "tokens": 3_100,
                                "sources": [["n": 1, "title": "Saylor on the drop", "url": "https://www.coindesk.com/x", "site": "coindesk.com"],
                                            ["n": 2, "title": "bad", "url": "javascript:alert(1)", "site": ""]]])
        let web = try XCTUnwrap(event.activity?.web)
        XCTAssertEqual(web.sources.map(\.site), ["coindesk.com"], "Only web links are kept")
        XCTAssertEqual(event.activity?.detail, "Read 1 page in 14 s · 2 not readable · about 3.1k tokens")
    }

    func testMalformedResearchMetaNeverBreaksTheEvent() throws {
        let event = try result(["kind": "hub-research", "sources": "nonsense"])
        XCTAssertEqual(event.activity?.title, "Tool result")
        XCTAssertNil(event.activity?.web)
    }

    func testATurnCombinesPagesReadAndPrefersThemOverSearchLists() {
        let read = HubWebSources(queries: ["a"], sources: [.init(n: 1, title: "A", url: "https://a.example", site: "a.example")],
                                 failed: 1, elapsedMs: 9_000, tokens: 2_000)
        let search = HubWebSources(queries: ["b"], sources: [.init(n: 1, title: "B", url: "https://b.example", site: "b.example")],
                                   failed: 0, elapsedMs: 0, tokens: 300, search: true)
        let activity = [HubChatActivity(sequence: 1, title: "Tool result", detail: nil, turn: 1, failed: false, web: search),
                        HubChatActivity(sequence: 2, title: "Tool result", detail: nil, turn: 1, failed: false, web: read)]
        let combined = try? XCTUnwrap(HubWebSources.combined(activity))
        XCTAssertEqual(combined?.sources.map(\.site), ["a.example"])
        XCTAssertEqual(combined?.queries, ["b", "a"])
        XCTAssertEqual(combined?.tokens, 2_300)
        XCTAssertNil(HubWebSources.combined([HubChatActivity(sequence: 3, title: "x", detail: nil, turn: 1, failed: false)]))
    }
}
