import XCTest
@testable import HubNative

final class HubNoteToolsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)

    func testUndoTakesBackAPhraseAndRedoBringsItBack() {
        var history = HubNoteHistory(.init(markdown: "", caret: 0))
        XCTAssertFalse(history.canUndo)
        for (index, text) in ["M", "Mi", "Milk"].enumerated() {
            history.add(.init(markdown: text, caret: text.count), typing: true, at: start.addingTimeInterval(Double(index) * 0.2))
        }
        history.add(.init(markdown: "- [ ] Milk", caret: 6), typing: false, at: start.addingTimeInterval(1))
        history.add(.init(markdown: "- [ ] Milk and", caret: 10), typing: true, at: start.addingTimeInterval(1.2))
        XCTAssertEqual(history.undo()?.markdown, "- [ ] Milk")
        XCTAssertEqual(history.undo(), .init(markdown: "Milk", caret: 4))
        XCTAssertEqual(history.undo()?.markdown, "")
        XCTAssertNil(history.undo())
        XCTAssertEqual(history.redo()?.markdown, "Milk")
        history.add(.init(markdown: "Milk!", caret: 5), typing: true, at: start.addingTimeInterval(9))
        XCTAssertFalse(history.canRedo, "Writing on ends what could be redone")
        XCTAssertEqual(history.undo()?.markdown, "Milk")
    }

    func testAPauseOrALongStretchStartsANewStep() {
        var history = HubNoteHistory(.init(markdown: "", caret: 0))
        history.add(.init(markdown: "One", caret: 3), typing: true, at: start)
        history.add(.init(markdown: "One two", caret: 7), typing: true, at: start.addingTimeInterval(5))
        XCTAssertEqual(history.undo()?.markdown, "One")
        let long = String(repeating: "a", count: 100)
        history.add(.init(markdown: "Onea", caret: 4), typing: true, at: start.addingTimeInterval(6))
        history.add(.init(markdown: "One" + long, caret: 103), typing: true, at: start.addingTimeInterval(6.2))
        XCTAssertEqual(history.undo()?.markdown, "Onea")
        history.add(.init(markdown: "Onea", caret: 1), typing: false, at: start.addingTimeInterval(7))
        XCTAssertTrue(history.canRedo, "Moving the caret is no change")
    }

    func testTickedItemsMoveDownOrGoAway() {
        let note = "Shopping\n- [x] Milk\n  - [ ] Oat\n- [ ] Bread\n  - [x] Rye\n- [ ] Eggs\nLater\n- [x] Soap"
        let lines = HubNoteMarkdown.parse(note)
        XCTAssertEqual(HubNoteMarkdown.render(HubNoteMarkdown.tickedLast(lines)),
                       "Shopping\n- [ ] Bread\n  - [x] Rye\n- [ ] Eggs\n- [x] Milk\n  - [ ] Oat\nLater\n- [x] Soap")
        XCTAssertEqual(HubNoteMarkdown.render(HubNoteMarkdown.withoutTicked(lines)), "Shopping\n- [ ] Oat\n- [ ] Bread\n- [ ] Eggs\nLater")
    }

    func testThingsAreGroupedByTheirDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 1))!
        let daysAgo: [Double] = [40, 0, 0.5, 7, 8, 400, 45, -1]
        let groups = HubDayGroup.groups(daysAgo, now: now, calendar: calendar) { (now.timeIntervalSince1970 - $0 * 86_400) * 1_000 }
        XCTAssertEqual(groups.map(\.id), [.today, .yesterday, .week, .thirtyDays, .month(11), .year(2025)])
        XCTAssertEqual(groups.map(\.items), [[-1, 0], [0.5], [7], [8], [40, 45], [400]])
    }
}
