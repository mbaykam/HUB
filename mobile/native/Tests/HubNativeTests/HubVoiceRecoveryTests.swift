import XCTest
@testable import HubNative

final class HubVoiceRecoveryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testANetworkGapKeepsJoiningTheSameCall() {
        var recovery = HubCallRecovery(startedAt: start)
        for second in stride(from: 2, to: 80, by: 6) {
            XCTAssertEqual(recovery.next(after: nil, now: start.addingTimeInterval(TimeInterval(second))), .rejoin)
        }
        XCTAssertEqual(recovery.next(after: nil, now: start.addingTimeInterval(HubCallRecovery.patience)), .stop)
    }

    func testACallThatHubLetGoContinuesInTheSameChat() {
        var recovery = HubCallRecovery(startedAt: start)
        XCTAssertEqual(recovery.next(after: .callUnavailable, now: start), .resume)
        // It stays with the new call even if the next try only times out.
        XCTAssertEqual(recovery.next(after: nil, now: start), .resume)
    }

    func testRepeatedRefusalsMoveOnAndASignInProblemStops() {
        var recovery = HubCallRecovery(startedAt: start)
        XCTAssertEqual(recovery.next(after: .busy, now: start), .rejoin)
        XCTAssertEqual(recovery.next(after: .busy, now: start), .resume)
        XCTAssertEqual(recovery.next(after: .signInRequired, now: start), .stop)
    }
}
