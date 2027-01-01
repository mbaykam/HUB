import XCTest
@testable import HubNative

final class HubProjectTasksTests: XCTestCase {
    private func thread(_ id: String, _ state: HubThread.State = .idle, at: Double = 0, unread: Bool = false, resolved: Bool = false, line: String? = nil) -> HubThread {
        var thread = HubThread(sessionId: id, title: "Thread \(id)", updatedAt: at, state: state, unread: unread, line: line)
        thread.resolved = resolved
        return thread
    }

    func testEveryThreadStandsInOnePlace() {
        let tasks = HubProjectTasks([
            thread("read"), thread("new", unread: true), thread("works", .working), thread("broke", .failed), thread("asks", .waiting),
            thread("closed-old", at: 1, resolved: true), thread("closed-new", at: 2, resolved: true),
        ])
        XCTAssertEqual(tasks.important.map(\.sessionId), ["asks", "broke", "new"])
        XCTAssertEqual(tasks.open.map(\.sessionId), ["works", "read"])
        XCTAssertEqual(tasks.resolved.map(\.sessionId), ["closed-new", "closed-old"])
        XCTAssertTrue(HubProjectTasks([]).isEmpty)
    }

    func testSearchLooksAtNamesAndLastLines() {
        let tasks = HubProjectTasks([thread("a", line: "Kahve makinesi İNCELEME"), thread("b", resolved: true, line: "Tea")])
        XCTAssertEqual(tasks.matching("inceleme kahve").open.map(\.sessionId), ["a"])
        XCTAssertEqual(tasks.matching("thread b").resolved.map(\.sessionId), ["b"])
        XCTAssertTrue(tasks.matching("nothing").isEmpty)
        XCTAssertEqual(tasks.matching("  "), tasks)
    }

    func testTheUserSeesTheTaskWithoutTheNoteForTheAssistant() {
        XCTAssertEqual(HubTaskBrief.shown("(Work handed out by the main chat of this project. Do it.)\n\nCompare (three) stoves"), "Compare (three) stoves")
        XCTAssertEqual(HubTaskBrief.shown("(Work) as usual"), "(Work) as usual")
        XCTAssertEqual(HubTaskBrief.shown("Hello"), "Hello")
    }

    func testClosingAThreadShowsAtOnceAndOldAnswersStillRead() throws {
        let row = try JSONDecoder().decode(HubThread.self, from: Data(#"{"sessionId":"session-a","title":"A","updatedAt":1,"state":"idle"}"#.utf8))
        XCTAssertFalse(row.resolved)
        XCTAssertNil(row.doing)
        let closed = HubThreadChange.resolve("session-a", true)
        XCTAssertTrue(closed.applied(to: [row])[0].resolved)
        XCTAssertEqual(closed.command["resolved"] as? Bool, true)
        let working = try JSONDecoder().decode(HubThread.self, from: Data(#"{"sessionId":"session-a","state":"working","doing":"hub_web_search","started":true,"resolved":false}"#.utf8))
        XCTAssertEqual(working.doing.map(HubToolWords.doing), "Searching the web")
        XCTAssertTrue(working.started)
    }
}
