import Foundation
import XCTest
@testable import HubNative

final class HubSavedFilesTests: XCTestCase {
    private func file(_ name: String, _ date: Date, bytes: Int = 1) -> HubSavedFile {
        HubSavedFile(id: name, name: name, mediaType: "text/plain", bytes: bytes, kind: .document, added: Int(date.timeIntervalSince1970 * 1_000), by: nil, chat: nil, removed: nil)
    }

    func testTheListOfFilesIsReadAlsoWithKindsOfALaterHUB() throws {
        let value = try JSONDecoder().decode(HubSavedFiles.self, from: Data(#"""
        {"files":[{"id":"a","name":"Garden.heic","mediaType":"image/heic","bytes":5,"kind":"picture","added":1000,"by":"user","chat":{"id":"s","title":"Plants"}},
         {"id":"b","name":"x.zzz","mediaType":"application/octet-stream","bytes":5,"kind":"hologram","added":2000}],"removed":[],"keptDays":30}
        """#.utf8))
        XCTAssertEqual(value.files[0].chat?.title, "Plants")
        XCTAssertEqual(value.files[0].date, Date(timeIntervalSince1970: 1))
        XCTAssertEqual(value.files[1].kind, .other)
        XCTAssertEqual(try JSONDecoder().decode(HubSavedFiles.self, from: JSONEncoder().encode(value)), value)
    }

    func testFilesStandUnderTheirTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))! }
        let now = at(2026, 12, 27, 9)
        let files = [file("november", at(2026, 11, 30, 23)), file("today", at(2026, 12, 27, 0)), file("late yesterday", at(2026, 12, 26, 23)), file("monday", at(2026, 12, 21, 1)),
                     file("december", at(2026, 12, 20, 23)), file("last year", at(2025, 11, 3, 5)), file("this morning", at(2026, 12, 27, 8))]
        let found = HubSavedFiles.stretches(files, now: now, calendar: calendar)
        XCTAssertEqual(found.map { $0.files.map(\.name) }, [["this morning", "today"], ["late yesterday"], ["monday"], ["december"], ["november"], ["last year"]])
        XCTAssertEqual(found.map(\.time), [.today, .yesterday, .week, .month(at(2026, 12, 1, 0)), .month(at(2026, 11, 1, 0)), .month(at(2025, 11, 1, 0))])
        XCTAssertTrue(HubSavedFiles.stretches([]).isEmpty)
    }

    func testOtherOrders() {
        let now = Date(), files = [file("part 10", now, bytes: 3), file("part 9", now.addingTimeInterval(-5), bytes: 9), file("Apple", now.addingTimeInterval(-9), bytes: 1)]
        XCTAssertEqual(HubSavedFiles.sorted(files, by: .name).map(\.name), ["Apple", "part 9", "part 10"])
        XCTAssertEqual(HubSavedFiles.sorted(files, by: .size).map(\.name), ["part 9", "part 10", "Apple"])
        XCTAssertEqual(HubSavedFiles.sorted(files.reversed(), by: .newest).map(\.name), ["part 10", "part 9", "Apple"])
    }

    func testADeletedFileSaysHowLongItStays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var gone = file("a", now)
        XCTAssertEqual(gone.daysLeft(of: 30, now: now), 30)
        gone.removed = Int(now.timeIntervalSince1970 * 1_000)
        XCTAssertEqual(gone.daysLeft(of: 30, now: now), 30)
        XCTAssertEqual(gone.daysLeft(of: 30, now: now.addingTimeInterval(29.5 * 86_400)), 1)
        XCTAssertEqual(gone.daysLeft(of: 30, now: now.addingTimeInterval(40 * 86_400)), 0)
    }
}
