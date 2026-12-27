import Foundation
import CoreGraphics
import XCTest
@testable import HubNative

final class HubLiveScreenTests: XCTestCase {
    private func number(_ value: Int, bytes: Int) -> Data { Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
    private func picture(areas: [(CGRect, Data)] = [], kind: UInt8 = 1, x: Int = 12, y: Int = -3) -> Data {
        var data = Data([1]) + number(7, bytes: 4) + Data([areas.isEmpty ? 0 : 1])
        for value in [1368, 768, 640, 359, x, y] { data += number(value, bytes: 2) }
        data += Data([kind, UInt8(areas.count)])
        for (rect, jpeg) in areas {
            for value in [rect.minX, rect.minY, rect.width, rect.height] { data += number(Int(value), bytes: 2) }
            data += number(jpeg.count, bytes: 4) + jpeg
        }
        return data
    }

    func testPicturesAreReadExactlyAndBrokenOnesRefused() throws {
        let area = (CGRect(x: 32, y: 64, width: 96, height: 32), Data([0xff, 0xd8, 1]))
        let whole = picture(areas: [area, (CGRect(x: 0, y: 0, width: 640, height: 359), Data([9]))])
        let read = try XCTUnwrap(HubLivePicture(whole))
        XCTAssertEqual(read.sequence, 7)
        XCTAssertTrue(read.whole)
        XCTAssertEqual(read.screen, CGSize(width: 1368, height: 768))
        XCTAssertEqual(read.size, CGSize(width: 640, height: 359))
        XCTAssertEqual(read.pointerAt, CGPoint(x: 12, y: -3))
        XCTAssertEqual(read.areas.map(\.rect), [area.0, CGRect(x: 0, y: 0, width: 640, height: 359)])
        XCTAssertEqual(read.areas[0].jpeg, area.1)
        // Data cut out of a longer message does not start at zero.
        XCTAssertEqual(HubLivePicture((Data([5, 5]) + whole).dropFirst(2)), read)
        XCTAssertEqual(HubLivePicture(picture())?.areas.count, 0, "Still current, nothing changed")
        XCTAssertEqual(HubLivePicture(picture(kind: 99))?.pointer, .arrow, "A pointer from a newer HUB")
        for length in 0..<whole.count { XCTAssertNil(HubLivePicture(whole.prefix(length))) }
        XCTAssertNil(HubLivePicture(picture(areas: [(CGRect(x: 600, y: 0, width: 96, height: 32), Data([1]))])), "Outside the picture")
    }

    func testMessagesFromThisAndANewerHub() throws {
        XCTAssertEqual(HubLiveMessage(#"{"t":"hello","v":1,"key":"abc","control":true}"#), .hello(key: "abc"))
        XCTAssertEqual(HubLiveMessage(#"{"t":"control","on":true,"id":"c1"}"#), .control(id: "c1"))
        XCTAssertEqual(HubLiveMessage(#"{"t":"control","on":false,"why":"moved"}"#), .controlEnded(why: "moved", text: nil))
        XCTAssertEqual(HubLiveMessage(#"{"t":"dropped","n":4,"why":"late"}"#), .inputDropped(late: true))
        XCTAssertEqual(HubLiveMessage(#"{"t":"later-idea","n":4}"#), .unknown)
        XCTAssertNil(HubLiveMessage("{"))
        let message = HubLiveMessage(#"""
        {"t":"work","owner":true,"items":[
          {"id":"pc:1","kind":"pc","sessionId":"s","text":"Clicking","startedAt":1,"updatedAt":2},
          {"id":"x","kind":"hologram","sessionId":"s","text":"New","startedAt":1,"updatedAt":2},
          {"id":"browser:2","kind":"browser","sessionId":"s","text":"Done","startedAt":1,"updatedAt":2,"endedAt":3}]}
        """#)
        guard case .work(let work, let owner)? = message else { return XCTFail("Not work") }
        XCTAssertTrue(owner)
        XCTAssertEqual(work.map(\.id), ["pc:1", "browser:2"], "Unknown kinds are left out, the rest stays")
        XCTAssertEqual(work.map(\.ended), [false, true])
    }

    func testControlSaysWhyItEndedOnlyWhenTheOwnerDidNotEndIt() {
        XCTAssertNil(HubLiveMessage.words(forEnd: "released", text: nil))
        XCTAssertNil(HubLiveMessage.words(forEnd: "closed", text: nil))
        XCTAssertNotNil(HubLiveMessage.words(forEnd: "idle", text: nil))
        XCTAssertNotNil(HubLiveMessage.words(forEnd: "something-new", text: nil))
        XCTAssertEqual(HubLiveMessage.words(forEnd: "unavailable", text: "Windows is locked."), "Windows is locked.")
    }

    private func sent(_ message: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
    }
    func testInputIsJoinedNumberedAndKeptInOrder() throws {
        var box = HubLiveOutbox()
        box.add([.move(CGPoint(x: 1, y: 1)), .move(CGPoint(x: 9.6, y: 4))])
        box.add([.down(.left), .move(CGPoint(x: 20, y: 5)), .up(.left), .wheel(30, horizontal: false), .wheel(-50, horizontal: false), .wheel(5, horizontal: true)])
        let messages = box.take(control: "c", at: 1234.5)
        XCTAssertEqual(messages.count, 1)
        let first = try sent(messages[0])
        XCTAssertEqual(first["id"] as? String, "c")
        XCTAssertEqual(first["n"] as? Int, 1)
        XCTAssertEqual(first["at"] as? Double, 1234.5)
        let events = try XCTUnwrap(first["e"] as? [[Any]])
        XCTAssertEqual(events.map { $0[0] as? String }, ["m", "d", "m", "u", "w", "w"])
        XCTAssertEqual(events[0][1] as? Int, 10)
        XCTAssertEqual(events[4][1] as? Int, -20)
        XCTAssertTrue(box.isEmpty)
        box.add([.keys("ctrl+c")])
        XCTAssertEqual(try sent(box.take(control: "c", at: 1)[0])["n"] as? Int, 2, "Numbers go on rising")
    }

    func testLongTextIsSplitWithoutBreakingCharacters() throws {
        let text = String(repeating: "ığüşöçİ😀", count: 400)
        var box = HubLiveOutbox()
        box.add([.text(text)])
        let messages = box.take(control: "c", at: 1)
        XCTAssertGreaterThan(messages.count, 1)
        var joined = ""
        for message in messages {
            XCTAssertLessThan(message.utf8.count, 16 * 1_024)
            for event in try XCTUnwrap(sent(message)["e"] as? [[Any]]) { joined += event[1] as? String ?? "" }
        }
        XCTAssertEqual(joined, text)
    }

    func testDroppingInputStillLetsGoOfTheButton() throws {
        var box = HubLiveOutbox()
        box.add([.down(.left), .move(CGPoint(x: 3, y: 3)), .up(.left), .text("late")])
        box.drop()
        XCTAssertEqual(try XCTUnwrap(sent(box.take(control: "c", at: 1)[0])["e"] as? [[Any]]).map { $0[0] as? String }, ["u"])
    }

    func testRequests() throws {
        XCTAssertEqual(try sent(HubLiveRequest.watch(.browser(sessionID: "chat"), full: false).text) as? [String: String],
                       ["t": "watch", "source": "browser", "size": "small", "sessionId": "chat"])
        XCTAssertEqual(try sent(HubLiveRequest.watch(.pc, full: true).text) as? [String: String], ["t": "watch", "source": "pc", "size": "full"])
        XCTAssertEqual(try sent(HubLiveRequest.drawn(9).text)["n"] as? Int, 9)
    }

    func testTheOwnerSeesWhenThePictureIsOld() {
        XCTAssertNil(HubLiveHealth.note(connected: true, pictureAge: 1.2))
        XCTAssertNotNil(HubLiveHealth.note(connected: true, pictureAge: 5))
        XCTAssertNotNil(HubLiveHealth.note(connected: false, pictureAge: 0.5))
        XCTAssertTrue(HubLiveHealth.note(connected: false, pictureAge: 130)?.contains("2 min") == true)
        let delays = (1...9).map { HubLiveHealth.delay(afterFailures: $0) }
        XCTAssertEqual(delays, delays.sorted())
        XCTAssertLessThan(delays[0], 0.5)
        XCTAssertEqual(delays.last, 15)
    }
}

final class HubFloatingWorkTests: XCTestCase {
    private func work(_ id: String, _ kind: HubLiveWork.Kind = .pc, ended: Bool = false) -> HubLiveWork { HubLiveWork(id: id, kind: kind, text: id, ended: ended) }

    func testTheNewestIsShownAndTheOwnerCanSwitch() {
        var window = HubFloatingWork()
        window.update([work("b"), work("a")], at: 0)
        XCTAssertEqual(window.shown?.id, "b")
        window.pick("a", at: 1)
        window.update([work("c"), work("b"), work("a")], at: 2)
        XCTAssertEqual(window.shown?.id, "a", "A choice stays")
        window.update([work("c"), work("b"), work("a", ended: true)], at: 3)
        XCTAssertEqual(window.shown?.id, "c", "Until it is over")
    }

    func testSwipedAwayItOnlyComesBackForNewWork() {
        var window = HubFloatingWork()
        window.update([work("a"), work("b")], at: 0)
        window.sendAway()
        window.update([work("a"), work("b")], at: 1)
        XCTAssertNil(window.shown)
        XCTAssertEqual(window.tucked?.id, "a", "A small button stays")
        var again = window
        again.bringBack(at: 1.5)
        XCTAssertEqual(again.shown?.id, "a")
        XCTAssertNil(again.tucked)
        again.sendAway()
        again.update([work("a", ended: true), work("b", ended: true)], at: 2)
        XCTAssertNil(again.tucked, "Nothing to come back to")
        XCTAssertNil(again.shown)
        window.update([work("c"), work("a")], at: 2)
        XCTAssertEqual(window.shown?.id, "c")
        XCTAssertEqual(window.choices.map(\.id), ["c"])
    }

    func testItSaysDoneAndLeaves() {
        var window = HubFloatingWork()
        window.update([work("a", ended: true)], at: 0)
        XCTAssertNil(window.shown, "Work that was over before the app opened")
        window.update([work("b")], at: 1)
        window.update([work("b", ended: true)], at: 2)
        XCTAssertEqual(window.shown?.ended, true)
        window.tick(at: 4)
        XCTAssertNotNil(window.shown)
        window.tick(at: 5.1)
        XCTAssertNil(window.shown)
        window.update([work("b", ended: true)], at: 5.2)
        XCTAssertNil(window.shown)
        window.update([work("c")], at: 6)
        window.update([], at: 7)
        XCTAssertEqual(window.shown?.ended, true, "Gone from the list without a word")
    }

    private let phone = CGRect(x: 0, y: 50, width: 390, height: 760), size = CGSize(width: 180, height: 140)
    func testItNeverCoversTheMessageFieldKeyboardOrCallBar() {
        let field = CGRect(x: 10, y: 720, width: 370, height: 60), keyboard = CGRect(x: 0, y: 500, width: 390, height: 344), above = CGRect(x: 10, y: 430, width: 370, height: 60)
        for avoid in [[], [field], [keyboard], [above, keyboard]] {
            for corner in HubFloatingPlace.Corner.allCases {
                let frame = HubFloatingPlace.frame(corner, size: size, area: phone, avoid: avoid)
                XCTAssertTrue(phone.contains(frame))
                for taken in avoid { XCTAssertFalse(frame.intersects(taken), "\(corner) \(avoid)") }
            }
        }
    }
    func testWithLittleRoomItBecomesALine() {
        let landscape = CGRect(x: 50, y: 0, width: 740, height: 390), keyboard = CGRect(x: 0, y: 200, width: 844, height: 190), field = CGRect(x: 60, y: 140, width: 700, height: 50)
        XCTAssertTrue(HubFloatingPlace.needsPill(height: 140, area: landscape, avoid: [keyboard, field]))
        let pill = HubFloatingPlace.frame(.bottomRight, size: CGSize(width: 180, height: 44), area: landscape, avoid: [keyboard, field])
        XCTAssertFalse(pill.intersects(field))
        XCTAssertFalse(HubFloatingPlace.needsPill(height: 140, area: phone, avoid: []))
    }
    func testLettingGoSnapsToACornerOrSendsItAway() {
        func drop(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat = 0, _ dy: CGFloat = 0) -> HubFloatingPlace.Drop {
            HubFloatingPlace.drop(center: CGPoint(x: x, y: y), speed: CGSize(width: dx, height: dy), size: size, area: phone)
        }
        XCTAssertEqual(drop(100, 200), .corner(.topLeft))
        XCTAssertEqual(drop(300, 700), .corner(.bottomRight))
        XCTAssertEqual(drop(290, 200, -900, 0), .corner(.topLeft), "A flick across")
        XCTAssertEqual(drop(290, 200, 1_500, 100), .away)
        XCTAssertEqual(drop(395, 400), .away)
        XCTAssertEqual(drop(100, 200, 0, 3_000), .corner(.bottomLeft))
    }
}
