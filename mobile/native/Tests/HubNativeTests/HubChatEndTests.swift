import XCTest
@testable import HubNative

final class HubChatEndTests: XCTestCase {
    private func offset(_ now: CGFloat, content: CGFloat = 1000, viewport: CGFloat = 600, top: CGFloat = 0, bottom: CGFloat = 0) -> CGFloat? {
        HubChatEnd.offset(from: now, content: content, viewport: viewport, top: top, bottom: bottom)
    }

    func testAnywhereAtTheEndIsGoodEnough() {
        XCTAssertNil(offset(384))
        XCTAssertNil(offset(392))
        XCTAssertNil(offset(400))
    }

    func testGoesToTheNewestLineAndBackFromPastTheEnd() {
        XCTAssertEqual(offset(0), 384)
        XCTAssertEqual(offset(520), 384)
        XCTAssertEqual(offset(300, bottom: 50), 434)
    }

    func testAShortChatStaysAtItsTop() {
        XCTAssertNil(offset(0, content: 200))
        XCTAssertEqual(offset(90, content: 200), 0)
        XCTAssertEqual(offset(0, content: 200, top: 40), -40)
    }

    func testGoingThereOnceIsEnough() {
        for content in stride(from: CGFloat(100), through: 3000, by: 37) {
            guard let place = offset(0, content: content) else { continue }
            XCTAssertNil(offset(place, content: content))
        }
    }

    func testNothingToDoBeforeTheFirstLayout() { XCTAssertNil(offset(0, viewport: 0)) }
}
