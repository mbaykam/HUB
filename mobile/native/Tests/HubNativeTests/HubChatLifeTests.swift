import XCTest
@testable import HubNative

/// What a chat shows between sending and the answer: the message just sent,
/// and the light at the bottom.
final class HubChatLifeTests: XCTestCase {
    private func queue(_ texts: String...) throws -> [HubQueuedChatMessage] {
        let items = texts.enumerated().map { index, text in
            ["id": "q\(index)", "placement": "queued", "message": ["content": [["type": "text", "text": text]]]] as [String: Any]
        }
        return try JSONDecoder().decode([HubQueuedChatMessage].self, from: JSONSerialization.data(withJSONObject: items))
    }

    func testTheFirstMessageStaysUntilItsCopyIsInTheChat() throws {
        var sent = HubSentEcho(text: " Hello \n", attachments: 0, isNext: true, after: "")
        let waiting = try queue("Hello")
        // In the queue it is one bubble, and after HUB took it out it is still there.
        XCTAssertTrue(sent.stands(beside: waiting))
        XCTAssertTrue(sent.rest(of: waiting).isEmpty)
        XCTAssertFalse(sent.arrived(latest: nil, queue: waiting))
        XCTAssertTrue(sent.stands(beside: []))
        XCTAssertFalse(sent.arrived(latest: nil, queue: []))
        XCTAssertTrue(sent.arrived(latest: "4", queue: []))
    }

    func testAMessageSentWhileHUBWorksWaitsItsTurn() throws {
        var sent = HubSentEcho(text: "Second", attachments: 0, isNext: false, after: "3")
        let both = try queue("First", "Second"), own = try queue("Second")
        XCTAssertFalse(sent.stands(beside: both), "The queue shows it, with its menu")
        XCTAssertEqual(sent.rest(of: both).count, 2)
        // The one before it arrives; this one is not gone when its turn comes.
        XCTAssertFalse(sent.arrived(latest: "9", queue: own))
        XCTAssertEqual(sent.after, "9")
        XCTAssertFalse(sent.arrived(latest: "9", queue: []))
        XCTAssertTrue(sent.stands(beside: []))
        XCTAssertTrue(sent.arrived(latest: "14", queue: []))
    }

    func testAMessageWithFilesIsFoundInTheQueue() throws {
        let marker = "{HUB_ATTACHMENT:0f8fad5b-d9cb-469f-a165-70867728950e}"
        let queued = try queue("Look\n\nUser attachment: plan.pdf\n\(marker)")
        XCTAssertTrue(HubSentEcho(text: "Look", attachments: 1, isNext: true, after: "").waits(in: queued))
        XCTAssertFalse(HubSentEcho(text: "Look", attachments: 0, isNext: true, after: "").waits(in: queued))
        XCTAssertFalse(HubSentEcho(text: "Loo", attachments: 1, isNext: true, after: "").waits(in: queued))
        XCTAssertTrue(HubSentEcho(text: "", attachments: 1, isNext: true, after: "").waits(in: try queue("User attachment: plan.pdf\n\(marker)")))
    }

    func testTheLightNeverJumpsWhenItsSpeedChanges() {
        var clock = HubGlowClock()
        XCTAssertEqual(clock.phase(at: 100), 100, accuracy: 0.0001)
        var time = 100.0
        for speed in HubGlowClock.steps(from: 1, to: 3.2, count: 14) {
            let before = clock.phase(at: time)
            clock.run(at: speed, from: time)
            XCTAssertEqual(clock.phase(at: time), before, accuracy: 0.0001)
            time += 0.07
        }
        XCTAssertEqual(clock.speed, 3.2, accuracy: 0.0001)
        XCTAssertEqual(clock.phase(at: time + 10) - clock.phase(at: time), 32, accuracy: 0.0001)
        let down = HubGlowClock.steps(from: 3.2, to: 1, count: 14)
        XCTAssertEqual(down, down.sorted(by: >))
        XCTAssertEqual(down.last ?? 0, 1, accuracy: 0.0001)
    }
}
