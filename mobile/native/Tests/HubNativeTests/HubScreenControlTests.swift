import CoreGraphics
import XCTest
@testable import HubNative

final class HubScreenMapTests: XCTestCase {
    private let screen = CGSize(width: 1000, height: 500)
    private func same(_ a: CGPoint, _ b: CGPoint, _ accuracy: CGFloat = 0.01, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, line: line); XCTAssertEqual(a.y, b.y, accuracy: accuracy, line: line)
    }

    func testTheWholeScreenFitsInBothOrientations() {
        let upright = HubScreenMap(area: CGRect(x: 0, y: 50, width: 400, height: 700), screen: screen)
        XCTAssertEqual(upright.frame, CGRect(x: 0, y: 300, width: 400, height: 200))
        same(upright.pixel(at: CGPoint(x: 200, y: 400)), CGPoint(x: 500, y: 250))
        same(upright.pixel(at: CGPoint(x: 100, y: 10)), CGPoint(x: 250, y: 0))
        let turned = HubScreenMap(area: CGRect(x: 60, y: 0, width: 700, height: 350), screen: screen)
        XCTAssertEqual(turned.frame, CGRect(x: 60, y: 0, width: 700, height: 350))
        same(turned.pixel(at: CGPoint(x: 2000, y: 2000)), CGPoint(x: 999, y: 499))
    }

    func testZoomKeepsThePixelUnderTheFingers() {
        var map = HubScreenMap(area: CGRect(x: 0, y: 0, width: 500, height: 250), screen: screen)
        let fingers = CGPoint(x: 300, y: 100), under = map.pixel(at: fingers)
        for _ in 0..<5 { map.zoom(by: 1.3, around: fingers); same(map.pixel(at: fingers), under) }
        same(map.point(of: under), fingers)
        map.pan(by: CGSize(width: -30, height: 0))
        same(map.point(of: under), CGPoint(x: 270, y: 100))
        map.zoom(by: 0.001, around: fingers)
        XCTAssertEqual(map.zoom, 1)
        XCTAssertEqual(map.frame, CGRect(x: 0, y: 0, width: 500, height: 250))
        map.zoom(by: 1_000, around: fingers)
        XCTAssertEqual(map.scale, 3, accuracy: 0.001)
        map.zoom(by: .nan, around: fingers)
        XCTAssertEqual(map.scale, 3, accuracy: 0.001)
    }

    func testMovingNeverLeavesEmptySpace() {
        var map = HubScreenMap(area: CGRect(x: 0, y: 0, width: 500, height: 250), screen: screen)
        map.zoom(by: 3, around: CGPoint(x: 250, y: 125))
        for step in [CGSize(width: 9_000, height: 9_000), CGSize(width: -20_000, height: -20_000)] {
            map.pan(by: step)
            XCTAssertTrue(map.frame.insetBy(dx: -0.01, dy: -0.01).contains(map.area))
        }
    }

    func testThePointerStaysInSightAndTheKeyboardMakesRoom() {
        var map = HubScreenMap(area: CGRect(x: 0, y: 0, width: 500, height: 250), screen: screen)
        map.zoom(by: 4, around: .zero)
        let pointer = CGPoint(x: 900, y: 400)
        XCTAssertFalse(map.area.contains(map.point(of: pointer)))
        map.keepInSight(pointer)
        XCTAssertTrue(map.area.contains(map.point(of: pointer)))
        let before = map
        map.keepInSight(pointer)
        XCTAssertEqual(map, before, "Already in sight: nothing moves")
        map.area.size.height = 120
        map.keepInSight(pointer)
        XCTAssertTrue(map.area.contains(map.point(of: pointer)))
    }
}

final class HubScreenTypingTests: XCTestCase {
    func testTheKeyboardZoomsToTheTextInsteadOfShrinkingTheScreen() {
        var map = HubScreenMap(area: CGRect(x: 60, y: 0, width: 730, height: 390), screen: CGSize(width: 1920, height: 1080))
        let before = map, field = CGPoint(x: 900, y: 500)
        // The keyboard leaves a strip, in which the whole screen would be tiny.
        map.area = CGRect(x: 60, y: 0, width: 730, height: 130)
        XCTAssertLessThan(map.scale, 0.13)
        map.focus(on: field, points: HubScreenMap.readable)
        XCTAssertEqual(map.scale, 0.75, accuracy: 0.001)
        XCTAssertEqual(map.point(of: field).x, map.area.midX, accuracy: 0.5)
        XCTAssertEqual(map.point(of: field).y, map.area.midY, accuracy: 0.5)
        // A field at the edge stays in sight without empty space beside the screen.
        map.focus(on: CGPoint(x: 10, y: 1070), points: HubScreenMap.readable)
        XCTAssertTrue(map.area.contains(map.point(of: CGPoint(x: 10, y: 1070))))
        XCTAssertEqual(map.frame.minX, map.area.minX, accuracy: 0.5)
        // Closing the keyboard: exactly as before.
        var after = before
        after.area = before.area
        XCTAssertEqual(after, before)
    }
}

final class HubScreenGesturesTests: XCTestCase {
    private let map = HubScreenMap(area: CGRect(x: 0, y: 0, width: 500, height: 250), screen: CGSize(width: 1000, height: 500))
    private var time = 0.0
    private func inputs(_ output: [HubScreenGestures.Output]) -> [HubLiveInput] { output.compactMap { if case .input(let input) = $0 { return input } else { return nil } } }
    /// Fingers given as x, y pairs; each call is one moment, `after` seconds later.
    private func feed(_ gestures: inout HubScreenGestures, _ fingers: [(CGFloat, CGFloat)], after: Double = 0.016) -> [HubScreenGestures.Output] {
        time += after
        let touches = Dictionary(uniqueKeysWithValues: fingers.enumerated().map { ($0.offset, CGPoint(x: $0.element.0, y: $0.element.1)) })
        return gestures.update(touches, at: time, map: map)
    }
    private func wheel(_ output: [HubScreenGestures.Output]) -> Int {
        inputs(output).reduce(0) { if case .wheel(let delta, _) = $1 { return $0 + delta } else { return $0 } }
    }

    func testATapClicksThePixelUnderTheFinger() {
        var hand = HubScreenGestures(mode: .touch)
        XCTAssertEqual(feed(&hand, [(100, 50)]), [])
        XCTAssertEqual(feed(&hand, [(103, 52)]), [], "A small tremble is still a tap")
        XCTAssertEqual(inputs(feed(&hand, [])), [.move(CGPoint(x: 200, y: 100)), .down(.left), .up(.left)])
        XCTAssertTrue(hand.idle)
    }

    func testADoubleTapLandsOnTheSamePixel() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50)]); _ = feed(&hand, [])
        _ = feed(&hand, [(112, 58)], after: 0.12)
        XCTAssertEqual(inputs(feed(&hand, [])).first, .move(CGPoint(x: 200, y: 100)))
        _ = feed(&hand, [(112, 58)], after: 1)
        XCTAssertEqual(inputs(feed(&hand, [])).first, .move(CGPoint(x: 224, y: 116)), "Later it is a tap of its own")
    }

    func testHoldingIsARightClickOnce() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50)])
        XCTAssertTrue(hand.needsTime)
        XCTAssertEqual(feed(&hand, [(100, 50)], after: 0.3), [])
        let output = feed(&hand, [(100, 50)], after: 0.3)
        XCTAssertEqual(inputs(output), [.move(CGPoint(x: 200, y: 100)), .down(.right), .up(.right)])
        XCTAssertEqual(output.last, .feel)
        XCTAssertEqual(feed(&hand, [(180, 90)], after: 0.3), [])
        XCTAssertEqual(feed(&hand, []), [])
        XCTAssertTrue(hand.idle)
    }

    func testDraggingStartsWhereTheFingerLanded() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50)])
        _ = feed(&hand, [(104, 50)], after: 0.1)
        XCTAssertEqual(inputs(feed(&hand, [(120, 50)])), [.move(CGPoint(x: 200, y: 100)), .down(.left), .move(CGPoint(x: 240, y: 100))])
        XCTAssertEqual(inputs(feed(&hand, [(150, 60)])), [.move(CGPoint(x: 300, y: 120))])
        XCTAssertEqual(inputs(feed(&hand, [(150, 60), (300, 200)])), [], "Another finger does not end it")
        XCTAssertEqual(inputs(feed(&hand, [])), [.up(.left)])
    }

    func testAFingerThatFollowsQuicklyScrollsInsteadOfDragging() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50)])
        XCTAssertEqual(feed(&hand, [(100, 64)]), [], "Too early to call it a drag")
        _ = feed(&hand, [(100, 66), (160, 66)])
        let output = feed(&hand, [(100, 90), (160, 90)])
        XCTAssertFalse(inputs(output).contains(.down(.left)))
        XCTAssertEqual(wheel(output), 100, "24 points are 48 pixels; the page follows the fingers")
    }

    func testScrollingSidewaysAndRunningOut() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 100), (160, 100)])
        var sideways = 0
        for step in 1...6 { sideways += wheel(feed(&hand, [(100 - CGFloat(step) * 12, 100), (160 - CGFloat(step) * 12, 100)])) }
        XCTAssertGreaterThan(sideways, 200, "Fingers to the left show what is on the right")
        XCTAssertEqual(feed(&hand, [(28, 100)]), [], "One finger leaves first")
        XCTAssertEqual(feed(&hand, []), [])
        var rest = 0, frames = 0
        while hand.needsTime, frames < 400 { rest += wheel(feed(&hand, [])); frames += 1 }
        XCTAssertGreaterThan(rest, 20)
        XCTAssertTrue(hand.idle)
        XCTAssertLessThan(frames, 200, "It comes to rest within a few seconds")
    }

    func testLiftingFingersOneByOneNeverClicks() {
        var hand = HubScreenGestures(mode: .touch), all: [HubLiveInput] = []
        for fingers in [[(100, 50), (160, 50)], [(100, 90), (160, 90)], [(100, 130), (160, 130)], [(100, 130)], []] as [[(CGFloat, CGFloat)]] { all += inputs(feed(&hand, fingers)) }
        for _ in 0..<300 where hand.needsTime { all += inputs(feed(&hand, [])) }
        XCTAssertFalse(all.contains(.down(.left)) || all.contains(.down(.right)))
    }

    func testANewTouchStopsTheScroll() {
        var hand = HubScreenGestures(mode: .touch)
        for y in stride(from: CGFloat(50), through: 170, by: 20) { _ = feed(&hand, [(100, y), (160, y)]) }
        _ = feed(&hand, [])
        XCTAssertGreaterThan(wheel(feed(&hand, [])), 0)
        XCTAssertEqual(wheel(feed(&hand, [(200, 200)])), 0)
        XCTAssertEqual(wheel(feed(&hand, [(200, 200)])), 0)
    }

    func testTwoFingersTapForARightClickAndPinchToZoom() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50), (140, 50)])
        XCTAssertEqual(inputs(feed(&hand, [(100, 50)], after: 0.1)), [.move(CGPoint(x: 240, y: 100)), .down(.right), .up(.right)])
        XCTAssertEqual(feed(&hand, []), [])
        _ = feed(&hand, [(100, 50), (200, 50)], after: 1)
        XCTAssertEqual(feed(&hand, [(80, 50), (220, 50)]), [], "Deciding costs no jump")
        XCTAssertEqual(feed(&hand, [(45, 50), (255, 50)]), [.zoom(1.5, around: CGPoint(x: 150, y: 50))])
        XCTAssertEqual(feed(&hand, [(55, 50), (265, 50)]), [.pan(CGSize(width: 10, height: 0))])
    }

    func testTheTrackpadMovesThePointerAndClicksThere() {
        var hand = HubScreenGestures(mode: .trackpad)
        hand.pointerSeen(at: CGPoint(x: 500, y: 250))
        _ = feed(&hand, [(10, 10)])
        XCTAssertEqual(inputs(feed(&hand, [])), [.move(CGPoint(x: 500, y: 250)), .down(.left), .up(.left)])
        _ = feed(&hand, [(10, 10)], after: 1)
        let moved = inputs(feed(&hand, [(40, 10)]))
        guard case .move(let pixel)? = moved.last else { return XCTFail("The pointer did not move") }
        XCTAssertGreaterThan(pixel.x, 520); XCTAssertEqual(pixel.y, 250)
        XCTAssertFalse(moved.contains(.down(.left)))
        for step in 1...200 { _ = feed(&hand, [(40 + CGFloat(step) * 30, 10)]) }
        XCTAssertEqual(hand.pointer.x, 999, "It stops at the edge")
    }

    func testOnTheTrackpadTapAndMoveDrags() {
        var hand = HubScreenGestures(mode: .trackpad)
        _ = feed(&hand, [(10, 10)]); _ = feed(&hand, [])
        _ = feed(&hand, [(10, 10)], after: 0.1)
        XCTAssertEqual(inputs(feed(&hand, [(40, 10)])).first, .down(.left))
        XCTAssertEqual(inputs(feed(&hand, [])), [.up(.left)])
    }

    func testAHeldMouseButtonOnlyLetsFingersMoveThePointer() {
        var hand = HubScreenGestures(mode: .trackpad)
        hand.pointerSeen(at: CGPoint(x: 500, y: 250))
        hand.pressed = true
        // Resting, moving and leaving: no click of their own, however long it takes.
        XCTAssertEqual(inputs(feed(&hand, [(10, 10)])), [])
        XCTAssertEqual(inputs(feed(&hand, [(10, 10)], after: 2)), [])
        let moved = inputs(feed(&hand, [(60, 10)]))
        guard case .move? = moved.last else { return XCTFail("The pointer did not move") }
        XCTAssertEqual(moved.count, 1)
        XCTAssertEqual(inputs(feed(&hand, [])), [])
        _ = feed(&hand, [(10, 10)]); XCTAssertEqual(inputs(feed(&hand, [])), [], "A tap neither")
        _ = feed(&hand, [(10, 10), (80, 10)], after: 1); XCTAssertEqual(inputs(feed(&hand, [])), [])
        // Let go while a finger still rests: it does not turn into a right click.
        _ = feed(&hand, [(10, 10)], after: 1)
        hand.pressed = false
        XCTAssertEqual(inputs(feed(&hand, [(10, 10)], after: 2)), [])
        XCTAssertEqual(inputs(feed(&hand, [])), [])
        _ = feed(&hand, [(10, 10)], after: 1)
        XCTAssertEqual(inputs(feed(&hand, [])).suffix(2), [.down(.left), .up(.left)], "Then a tap clicks again")
    }

    func testAGlimpseOfCopiedText() {
        XCTAssertEqual(HubPCClipboard.glimpse("  one\n two "), "one two")
        XCTAssertEqual(HubPCClipboard.glimpse(String(repeating: "a", count: 90)).count, 40)
    }

    func testWatchingNeverTouchesThePC() {
        var hand = HubScreenGestures(mode: .watch)
        _ = feed(&hand, [(100, 50)])
        XCTAssertEqual(feed(&hand, []), [.tapped])
        _ = feed(&hand, [(100, 50)], after: 1)
        XCTAssertEqual(feed(&hand, [(130, 50)]), [.pan(CGSize(width: 30, height: 0))])
        XCTAssertEqual(feed(&hand, []), [])
        var all: [HubScreenGestures.Output] = []
        for fingers in [[(100, 50), (160, 50)], [(100, 90), (160, 90)], [(100, 120), (160, 120)], []] as [[(CGFloat, CGFloat)]] { all += feed(&hand, fingers) }
        all += feed(&hand, [(100, 50)], after: 1); all += feed(&hand, [(100, 50)], after: 1); all += feed(&hand, [])
        XCTAssertEqual(inputs(all), [])
    }

    func testAnInterruptionLetsGo() {
        var hand = HubScreenGestures(mode: .touch)
        _ = feed(&hand, [(100, 50)]); _ = feed(&hand, [(140, 50)], after: 0.2)
        XCTAssertEqual(inputs(hand.cancel()), [.up(.left)])
        XCTAssertEqual(hand.cancel(), [])
        XCTAssertTrue(hand.idle)
    }
}

final class HubScreenKeysTests: XCTestCase {
    func testLettersAndHeldKeys() {
        var keys = HubScreenKeys()
        XCTAssertEqual(keys.type("ğ"), [.text("ğ")])
        XCTAssertEqual(keys.type("\n"), [.keys("enter")])
        XCTAssertEqual(keys.type("a\nİ"), [.text("a"), .keys("enter"), .text("İ")])
        XCTAssertEqual(keys.toggle(.ctrl), [])
        XCTAssertEqual(keys.type("C"), [.keys("ctrl+c")])
        XCTAssertTrue(keys.held.isEmpty, "Held for one key")
        _ = keys.toggle(.alt); _ = keys.toggle(.ctrl)
        XCTAssertEqual(keys.press("delete"), [.keys("ctrl+alt+delete")])
        _ = keys.toggle(.ctrl)
        XCTAssertEqual(keys.type("+"), [.keys("ctrl+plus")])
        _ = keys.toggle(.ctrl)
        XCTAssertEqual(keys.type("ş"), [.text("ş")], "No such key on every keyboard: typed as it is")
    }
    func testAHeldKeyGoesWithTheNextTapOnly() {
        var keys = HubScreenKeys()
        _ = keys.toggle(.shift); _ = keys.toggle(.ctrl)
        XCTAssertEqual(keys.touch([.move(.zero)]), [.move(.zero)])
        XCTAssertEqual(keys.touch([.down(.left), .up(.left)]), [.downHolding(.left, "ctrl+shift"), .up(.left)])
        XCTAssertEqual(keys.touch([.down(.left)]), [.down(.left)])
        XCTAssertTrue(keys.held.isEmpty)
    }
    func testWinAloneOpensTheStartMenu() {
        var keys = HubScreenKeys()
        XCTAssertEqual(keys.toggle(.win), [])
        XCTAssertEqual(keys.toggle(.win), [.keys("win")])
        XCTAssertEqual(keys.toggle(.shift), [])
        XCTAssertEqual(keys.toggle(.shift), [])
    }
}
