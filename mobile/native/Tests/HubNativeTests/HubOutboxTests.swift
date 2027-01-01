import XCTest
@testable import HubNative

@MainActor
final class HubOutboxTests: XCTestCase {
    private var suite = "", defaults: UserDefaults!

    override func setUp() async throws {
        suite = "outbox-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func item(_ text: String, origin: String = "https://hub.example") -> HubOutboxItem {
        HubOutboxItem(origin: origin, sessionID: "chat", text: text, delivery: "queue")
    }

    func testMessagesGoOutOnceInOrderAndSurviveARestart() async {
        let first = HubOutbox(defaults: defaults)
        first.add(item("one")); first.add(item("two"))
        let again = HubOutbox(defaults: defaults)
        XCTAssertEqual(again.items.map(\.text), ["one", "two"])
        var sent: [String] = []
        await again.flush(origin: "https://hub.example") { sent.append($0.text) }
        await again.flush(origin: "https://hub.example") { sent.append($0.text) }
        XCTAssertEqual(sent, ["one", "two"])
        XCTAssertTrue(HubOutbox(defaults: defaults).items.isEmpty)
    }

    func testALostConnectionKeepsTheOrderAndTheIdentity() async {
        let outbox = HubOutbox(defaults: defaults)
        outbox.add(item("one")); outbox.add(item("two"))
        var tried: [UUID] = []
        await outbox.flush(origin: "https://hub.example") { tried.append($0.id); throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(tried.count, 1)
        XCTAssertEqual(outbox.items.map(\.text), ["one", "two"])
        await outbox.flush(origin: "https://hub.example") { tried.append($0.id) }
        XCTAssertEqual(tried[0], tried[1])
        XCTAssertTrue(outbox.items.isEmpty)
    }

    func testARefusedMessageStaysWithItsReasonAndDoesNotHoldUpTheRest() async {
        let outbox = HubOutbox(defaults: defaults)
        outbox.add(item("one")); outbox.add(item("two"))
        await outbox.flush(origin: "https://hub.example") { if $0.text == "one" { throw HubSendFailure(reason: "No such chat") } }
        XCTAssertEqual(outbox.items.map(\.refused), ["No such chat"])
    }

    func testAnotherHubNeverGetsTheMessage() async {
        let outbox = HubOutbox(defaults: defaults)
        outbox.add(item("one", origin: "https://other.example"))
        await outbox.flush(origin: "https://hub.example") { _ in XCTFail("Sent to another HUB") }
        XCTAssertEqual(outbox.items.count, 1)
    }
}
