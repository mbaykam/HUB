import XCTest
@testable import HubNative

final class HubProjectWorkTests: XCTestCase {
    private func message(_ id: Int, _ role: String, _ text: String = "", turn: Int? = nil) -> HubChatMessage {
        HubChatMessage(id: String(id), role: role, text: text, turn: turn, photos: [])
    }

    func testRepliesKnowTheThreadTheyPresent() {
        XCTAssertEqual(HubThreadOrigins.sessionID(in: "HUB_BACKGROUND_RESULT session-a\nThe result"), "session-a")
        XCTAssertNil(HubThreadOrigins.sessionID(in: "HUB_CHECK_IN\nSay hello"))
        let origins = HubThreadOrigins.byTurn([
            message(1, "user", "Design a clip"), message(2, "assistant", "Started.", turn: 1),
            message(3, HubThreadOrigins.role, "session-a"), message(4, "assistant", "Here", turn: 2), message(5, "assistant", "it is", turn: 2),
            message(6, "assistant", "Good morning", turn: 3),
            message(7, HubThreadOrigins.role, "session-b"), message(8, "user", "Wait"), message(9, "assistant", "Sure", turn: 4),
        ])
        XCTAssertEqual(origins, [2: "session-a"])
    }

    func testAnUnreadableEntryDoesNotHideTheOthers() throws {
        let work = try JSONDecoder().decode(HubProjectWork.self, from: Data(#"""
        {"files":3,"made":[{"id":"a","kind":"app","title":"Planner","at":2,"icon":"P"},{"id":"b","kind":"hologram","title":"?","at":1},
          {"id":"p/x.PNG","kind":"file","title":"x.PNG","at":1,"path":"x.PNG","bytes":10}],
         "found":[{"title":"Desk","url":"https://shop.example/a","site":"shop.example","at":1,"price":"310 EUR"},{"title":"Bad","url":"file:///c","site":"","at":1}]}
        """#.utf8))
        XCTAssertEqual(work.made.map(\.title), ["Planner", "x.PNG"])
        XCTAssertTrue(work.made[1].isPicture)
        XCTAssertEqual(work.found.map(\.title), ["Desk"])
        XCTAssertEqual(work.files, 3)
    }

    func testProjectsInsideFollowTheirParentAndTheLeadingChatIsNoTask() {
        func project(_ id: String, in parent: String? = nil, thread: String? = nil) -> HubProject {
            HubProject(id: id, name: id, folder: "", instructions: "", sessionIds: [], note: "", parentId: parent, threadSessionId: thread)
        }
        let home = project("home", thread: "session-lead")
        let shelf = HubThreadShelf(threads: [HubThread(sessionId: "session-lead", title: "", updatedAt: 2, projectId: "home"),
                                             HubThread(sessionId: "session-work", title: "", updatedAt: 1, projectId: "home")],
                                   projects: [home, project("garden", in: "home"), project("kitchen", in: "home"), project("pond", in: "garden")], mainID: nil)
        XCTAssertEqual(shelf.below("home").map { "\($0.id) \($0.depth)" }, ["garden 1", "pond 2", "kitchen 1"])
        XCTAssertEqual(shelf.work(in: home).map(\.sessionId), ["session-work"])
    }
}
