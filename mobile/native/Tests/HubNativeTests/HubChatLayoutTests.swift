import XCTest
@testable import HubNative

final class HubChatLayoutTests: XCTestCase {
    private func reply(_ seq: Int, turn: Int) -> HubChatMessage {
        HubChatMessage(id: String(seq), role: "assistant", text: "m\(seq)", turn: turn, photos: [])
    }

    func testEveryPictureStandsInExactlyOnePlace() {
        let messages = [HubChatMessage(id: "1", role: "user", text: "Show it", turn: 1, photos: []),
                        reply(3, turn: 1), reply(9, turn: 1), reply(20, turn: 2)]
        let shots = [HubChatScreenshot(id: "early", name: "a", turn: 1, seq: 2), HubChatScreenshot(id: "middle", name: "b", turn: 1, seq: 7),
                     HubChatScreenshot(id: "end", name: "c", turn: 2), HubChatScreenshot(id: "running", name: "d", turn: 3, seq: 25),
                     HubChatScreenshot(id: "unloaded", name: "e", turn: 0, seq: 0)]
        let layout = HubChatLayout(messages: messages, screenshots: shots, files: [])
        XCTAssertEqual(layout.first, [1: "3", 2: "20"])
        XCTAssertEqual(layout.last, [1: "9", 2: "20"])
        XCTAssertEqual(layout.screenshotsBefore[1]?.map(\.id), ["early"])
        XCTAssertEqual(layout.screenshotsAfter["3"]?.map(\.id), ["middle"])
        XCTAssertEqual(layout.screenshotsAfter["20"]?.map(\.id), ["end"])
        XCTAssertEqual(layout.waitingScreenshots.map(\.id), ["running"])
    }

    func testAnEmptyChatStillShowsWhatIsComing() {
        let layout = HubChatLayout(messages: [], screenshots: [HubChatScreenshot(id: "a", name: "a", turn: 1)], files: [])
        XCTAssertEqual(layout.waitingScreenshots.map(\.id), ["a"])
    }

    func testTheEdgeSwipeLeavesScrollingAlone() {
        XCTAssertTrue(HubEdgeSwipe.begins(at: 8, dx: 20, dy: 4))
        XCTAssertFalse(HubEdgeSwipe.begins(at: 20, dx: 14, dy: 2), "A tap on Back that slides a little")
        XCTAssertTrue(HubEdgeSwipe.wasBack(from: CGPoint(x: 24, y: 80), dx: 30, predicted: 40), "Slid on the Back button")
        XCTAssertFalse(HubEdgeSwipe.wasBack(from: CGPoint(x: 24, y: 400), dx: 30, predicted: 40), "Elsewhere at the edge")
        XCTAssertFalse(HubEdgeSwipe.wasBack(from: CGPoint(x: 24, y: 80), dx: 30, predicted: -20), "Pulled back")
        XCTAssertFalse(HubEdgeSwipe.begins(at: 8, dx: 14, dy: 30), "Scrolling")
        XCTAssertFalse(HubEdgeSwipe.begins(at: 90, dx: 40, dy: 0), "Not from the edge")
        XCTAssertFalse(HubEdgeSwipe.begins(at: 8, dx: -20, dy: 0), "To the left")
        XCTAssertTrue(HubEdgeSwipe.leaves(dx: 60, predicted: 260, width: 390), "A quick flick")
        XCTAssertTrue(HubEdgeSwipe.leaves(dx: 180, predicted: 190, width: 390))
        XCTAssertFalse(HubEdgeSwipe.leaves(dx: 60, predicted: 80, width: 390))
        XCTAssertFalse(HubEdgeSwipe.leaves(dx: 200, predicted: -40, width: 390), "Flicked back")
    }

    func testRetriesGetSlowerAndNeverStop() {
        XCTAssertEqual((0...5).map { HubConversationAPI.retryDelay(after: $0) }, [3, 6, 12, 24, 30, 30])
    }

    func testTheDrawerGoesWhereTheFingerWasGoing() {
        XCTAssertTrue(HubDrawerMove.opens(up: 60, predicted: 300), "A short flick")
        XCTAssertTrue(HubDrawerMove.opens(up: 320, predicted: 320), "Let go halfway")
        XCTAssertFalse(HubDrawerMove.opens(up: 40, predicted: 45), "Hardly moved")
        XCTAssertFalse(HubDrawerMove.opens(up: 400, predicted: 200), "On the way down again")
        XCTAssertTrue(HubDrawerMove.closes(down: 40, predicted: 400))
        XCTAssertFalse(HubDrawerMove.closes(down: 120, predicted: 20), "Pushed back up")
        XCTAssertFalse(HubDrawerMove.closes(down: 30, predicted: 40))
    }

    func testThePlaceIsKeptForAnHour() {
        let left = Date(timeIntervalSince1970: 1_000)
        let place = HubLastPlace(tab: "brain", chatID: "session-a", leftAt: left)
        XCTAssertTrue(place.isFresh(at: left.addingTimeInterval(1_800)))
        XCTAssertFalse(place.isFresh(at: left.addingTimeInterval(7_200)))
        XCTAssertFalse(place.isFresh(at: left.addingTimeInterval(-5)), "The clock was moved")
    }
}
