import CoreVideo
import XCTest
@testable import HubNative

final class HubObjectFollowerTests: XCTestCase {
    /// A made-up camera picture: a quiet speckled wall and a patterned thing on it.
    private func picture(thingAt middle: CGPoint?, width: Int = 960, height: Int = 720, side: Int = 150) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        let pixels = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        func speckle(_ x: Int, _ y: Int, _ seed: Int) -> Int { ((x / 12 * 73_856_093) ^ (y / 12 * 19_349_663) ^ seed) & 31 }
        let light = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let left = middle.map { Int($0.x) - side / 2 } ?? -1_000, top = middle.map { Int($0.y) - side / 2 } ?? -1_000
        for y in 0..<height {
            for x in 0..<width {
                let u = x - left, v = y - top
                if u >= 0, v >= 0, u < side, v < side {
                    let ring = hypot(Double(u - side / 2), Double(v - side / 2)) < Double(side) * 0.3
                    light[y * row + x] = ring ? 245 : ((u / 25 + v / 25) % 2 == 0 ? 15 : 200)
                } else {
                    light[y * row + x] = UInt8(95 + speckle(x, y, 7))
                }
            }
        }
        let colour = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1))
        memset(colour, 128, CVPixelBufferGetBytesPerRowOfPlane(pixels, 1) * CVPixelBufferGetHeightOfPlane(pixels, 1))
        return pixels
    }

    private func box(_ middle: CGPoint, side: CGFloat = 160) -> CGRect {
        CGRect(x: (middle.x - side / 2) / 960, y: (middle.y - side / 2) / 720, width: side / 960, height: side / 720)
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [HubObjectFollower.Sighting] = []
        func add(_ more: [HubObjectFollower.Sighting]) { lock.lock(); all += more; lock.unlock() }
        func last(_ id: String) -> HubObjectFollower.Sighting? { lock.lock(); defer { lock.unlock() }; return all.last { $0.id == id } }
    }

    private func wait(_ seconds: TimeInterval = 20, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// The assistant answers about a picture that is seconds old. Meanwhile the
    /// thing was carried across the table: the pin has to end up on it.
    func testAThingPointedAtOnAnOldPictureIsFoundWhereItIsNow() throws {
        let follower = HubObjectFollower(), seen = Seen()
        follower.found = { seen.add($0) }
        func place(_ i: Int) -> CGPoint { CGPoint(x: 240 + CGFloat(max(0, i - 10)) * 9, y: 300 + CGFloat(max(0, i - 10)) * 3) }
        for i in 0...50 { follower.see(try picture(thingAt: place(i)), at: Double(i) * 0.1) }
        follower.follow("cup", box: box(place(5)), from: 0.5)
        wait { (seen.last("cup")?.time ?? 0) >= 4.9 }
        let last = try XCTUnwrap(seen.last("cup")), now = place(50)
        XCTAssertGreaterThan(last.confidence, 0.45)
        XCTAssertLessThan(hypot(last.box.midX * 960 - now.x, last.box.midY * 720 - now.y), 45, "\(last)")
        // It keeps following from there.
        for i in 51...70 { follower.see(try picture(thingAt: place(i)), at: Double(i) * 0.1) }
        wait { (seen.last("cup")?.time ?? 0) >= 6.9 }
        let later = try XCTUnwrap(seen.last("cup"))
        XCTAssertLessThan(hypot(later.box.midX * 960 - place(70).x, later.box.midY * 720 - place(70).y), 45, "\(later)")
        follower.leave("cup")
        follower.see(try picture(thingAt: place(71)), at: 7.1)
        wait(0.4) { false }
        XCTAssertEqual(seen.last("cup")?.time, later.time, "nothing more about it")
    }

    func testAThingThatStaysIsSeenWhereItIs() throws {
        let follower = HubObjectFollower(), seen = Seen(), place = CGPoint(x: 500, y: 350)
        follower.found = { seen.add($0) }
        follower.follow("lamp", box: box(place), from: 0)
        for i in 0...30 { follower.see(try picture(thingAt: place), at: Double(i) * 0.1) }
        wait { (seen.last("lamp")?.time ?? 0) >= 2.9 }
        let last = try XCTUnwrap(seen.last("lamp"))
        XCTAssertLessThan(hypot(last.box.midX * 960 - place.x, last.box.midY * 720 - place.y), 25, "\(last)")
    }

    func testAPinHoldsItsPlaceUntilTheThingReallyMoves() {
        var pin = HubAnchorFollow()
        let home = CGPoint(x: 500, y: 500)
        XCTAssertFalse(pin.update(seen: CGPoint(x: 510, y: 505), confidence: 0.9, expected: home, size: 100, at: 0), "a wobble is not a move")
        XCTAssertFalse(pin.update(seen: CGPoint(x: 600, y: 500), confidence: 0.9, expected: home, size: 100, at: 0.1), "one odd look is not a move")
        XCTAssertFalse(pin.update(seen: CGPoint(x: 502, y: 500), confidence: 0.9, expected: home, size: 100, at: 0.2))
        XCTAssertFalse(pin.update(seen: CGPoint(x: 600, y: 500), confidence: 0.9, expected: home, size: 100, at: 0.3))
        XCTAssertTrue(pin.update(seen: CGPoint(x: 640, y: 500), confidence: 0.9, expected: home, size: 100, at: 0.6))
        XCTAssertEqual(pin.state, .moving)
        XCTAssertFalse(pin.update(seen: home, confidence: 0.1, expected: home, size: 100, at: 0.7), "covered for a moment")
        XCTAssertEqual(pin.state, .moving)
        XCTAssertTrue(pin.update(seen: home, confidence: 0.8, expected: nil, size: 100, at: 0.8))
        pin.settle()
        XCTAssertEqual(pin.state, .still)
        XCTAssertFalse(pin.update(seen: home, confidence: 0, expected: home, size: 100, at: 0.9))
        XCTAssertEqual(pin.state, .still, "out of sight, its place in the room still holds")
    }

    func testAMovingThingThatIsGoneIsLostAndCanBeFoundAgain() {
        var pin = HubAnchorFollow()
        pin.again()
        XCTAssertFalse(pin.update(seen: .zero, confidence: 0.2, expected: nil, size: 100, at: 1))
        XCTAssertFalse(pin.update(seen: .zero, confidence: 0.2, expected: nil, size: 100, at: 1.7))
        XCTAssertEqual(pin.state, .lost)
        XCTAssertFalse(pin.update(seen: .zero, confidence: 0.9, expected: nil, size: 100, at: 1.8))
        pin.again()
        XCTAssertTrue(pin.update(seen: .zero, confidence: 0.9, expected: nil, size: 100, at: 1.9))
    }
}
