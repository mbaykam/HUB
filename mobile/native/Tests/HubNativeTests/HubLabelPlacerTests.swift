import XCTest
@testable import HubNative

final class HubLabelPlacerTests: XCTestCase {
    func testANameAtTheEdgeDoesNotCoverItsOwnDot() {
        var placer = HubLabelPlacer(bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        let dot = CGPoint(x: 330, y: 200)
        let place = placer.place(CGSize(width: 150, height: 16), at: dot, gap: 10, last: .right, needed: true)
        XCTAssertEqual(place?.spot, .below)
        XCTAssertFalse(place?.box.contains(dot) ?? true)
        // Pushed in from the left, the end of the name would lie under the edge of its dot.
        XCTAssertEqual(placer.place(CGSize(width: 80, height: 16), at: CGPoint(x: 90, y: 60), gap: 12, last: .left, needed: true)?.spot, .below)
    }

    private let size = CGSize(width: 60, height: 14)

    func testANameMovesAwayFromADotUnderIt() {
        var placer = HubLabelPlacer(bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        placer.add(dot: CGPoint(x: 200, y: 200), radius: 5)
        placer.add(dot: CGPoint(x: 205, y: 215), radius: 5)
        XCTAssertEqual(placer.place(size, at: CGPoint(x: 200, y: 200), gap: 8, last: nil, needed: false)?.spot, .above)
    }

    func testNamesNeverLieOverEachOtherAndStayWhereTheyWere() {
        var placer = HubLabelPlacer(bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        let first = placer.place(size, at: CGPoint(x: 200, y: 200), gap: 8, last: nil, needed: true)
        let second = placer.place(size, at: CGPoint(x: 210, y: 200), gap: 8, last: nil, needed: true)
        XCTAssertEqual(first?.spot, .below)
        XCTAssertFalse(first!.box.intersects(second!.box))
        XCTAssertEqual(placer.place(size, at: CGPoint(x: 60, y: 60), gap: 8, last: .right, needed: false)?.spot, .right)
    }

    func testACrowdedNameWaitsUnlessItIsNeeded() {
        var placer = HubLabelPlacer(bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        for x in stride(from: 100, through: 300, by: 10) {
            for y in stride(from: 150, through: 250, by: 10) { placer.add(dot: CGPoint(x: CGFloat(x), y: CGFloat(y)), radius: 5) }
        }
        XCTAssertNil(placer.place(size, at: CGPoint(x: 200, y: 200), gap: 8, last: nil, needed: false))
        XCTAssertNotNil(placer.place(size, at: CGPoint(x: 200, y: 200), gap: 8, last: nil, needed: true))
    }

    func testANameAtTheEdgeIsNotCutOff() {
        var placer = HubLabelPlacer(bounds: CGRect(x: 0, y: 0, width: 400, height: 400))
        XCTAssertEqual(placer.place(size, at: CGPoint(x: 2, y: 100), gap: 8, last: nil, needed: true)?.box.minX, 6)
    }
}