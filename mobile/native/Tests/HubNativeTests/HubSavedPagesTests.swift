import Foundation
import XCTest
@testable import HubNative

final class HubSavedPagesTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hub-pages-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func pages(_ address: String = "https://hub.example.com") throws -> HubSavedPages {
        HubSavedPages(origin: try HubServer(address: address).origin, folder: folder)
    }

    func testOnlyAWholePageIsRecognised() {
        func page(_ path: String, _ query: [String: String] = [:], change: Bool = false) -> HubSavedPage? {
            HubSavedPage.page(path: path, query: query.map { URLQueryItem(name: $0.key, value: $0.value) }, isChange: change)
        }
        XCTAssertEqual(page("api/hub/memory", ["view": "graph"]), .knowledge)
        XCTAssertEqual(page("api/hub/memory"), .knowledgeSettings)
        XCTAssertNil(page("api/hub/memory", ["view": "note", "id": "a"]))
        XCTAssertEqual(page("api/hub/mail"), .mail)
        XCTAssertEqual(page("api/hub/apps"), .apps)
        // One chat's drafts are not the Email page.
        XCTAssertNil(page("api/hub/mail", ["sessionId": "chat"]))
        // What is running now is never kept.
        XCTAssertNil(page("api/hub/activity"))
    }

    func testAChangeIsKeptOnlyWhereTheAnswerIsTheWholePage() {
        XCTAssertEqual(HubSavedPage.page(path: "api/hub/planner", query: [], isChange: true), .planner)
        XCTAssertEqual(HubSavedPage.page(path: "hub/bookmarks", query: [], isChange: true), .bookmarks)
        XCTAssertEqual(HubSavedPage.page(path: "api/hub/threads", query: [], isChange: true), .threads)
        XCTAssertNil(HubSavedPage.page(path: "api/hub/models", query: [], isChange: true))
    }

    func testAPageComesBackForItsOwnServerOnly() throws {
        let first = try pages(), second = try pages("https://other.example.com")
        first.write(Data("first".utf8), for: .planner)
        HubSavedPages.settle()
        XCTAssertEqual(first.read(.planner), Data("first".utf8))
        XCTAssertNil(first.read(.usage))
        XCTAssertNil(second.read(.planner))
        first.write(Data("newer".utf8), for: .planner)
        HubSavedPages.settle()
        XCTAssertEqual(first.read(.planner), Data("newer".utf8))
    }

    func testSampleDataAndVeryLargePagesAreNotKept() throws {
        let sample = try pages("https://hub-workspace-fixture.invalid"), real = try pages()
        sample.write(Data("sample".utf8), for: .planner)
        real.write(Data(count: HubSavedPages.maxBytes + 1), for: .knowledge)
        HubSavedPages.settle()
        XCTAssertNil(sample.read(.planner))
        XCTAssertNil(real.read(.knowledge))
    }

    func testForgettingRemovesEveryPage() throws {
        let pages = try pages()
        pages.write(Data("a".utf8), for: .planner)
        pages.write(Data("b".utf8), for: .usage)
        pages.clear()
        HubSavedPages.settle()
        XCTAssertNil(pages.read(.planner))
        XCTAssertNil(pages.read(.usage))
    }

    func testPinnedChatsComeFirstInTheOrderTheyWerePinned() {
        let chats = ["a", "b", "c", "d"].map { HubConversationChoice(sessionId: $0, title: $0, updatedAt: 0) }
        XCTAssertEqual(HubConversationAPI.pinnedFirst(chats, pinned: ["d", "gone", "b"]).map(\.sessionId), ["d", "b", "a", "c"])
        XCTAssertEqual(HubConversationAPI.pinnedFirst(chats, pinned: []).map(\.sessionId), ["a", "b", "c", "d"])
    }
}
