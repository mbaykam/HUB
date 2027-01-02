import XCTest
@testable import HubNative

final class HubPlannerRepeatTests: XCTestCase {
    private func item(_ date: String, repeats: String?) throws -> HubHomePlanner.Item {
        var json: [String: Any] = ["id": UUID().uuidString.lowercased(), "title": "Doğum günü", "kind": "event", "state": "open",
                                   "deleted": false, "date": date, "version": 1, "timeZone": "Europe/Istanbul"]
        if let repeats { json["repeat"] = repeats }
        return try JSONDecoder().decode(HubHomePlanner.Item.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testBirthdaysComeBackEveryYear() throws {
        let birthday = try item("2026-11-29", repeats: "yearly")
        XCTAssertTrue(birthday.occurs(on: day(2026, 11, 29)))
        XCTAssertTrue(birthday.occurs(on: day(2030, 11, 29)))
        XCTAssertFalse(birthday.occurs(on: day(2025, 11, 29)), "nothing before the first day")
        XCTAssertFalse(birthday.occurs(on: day(2027, 11, 28)))
        XCTAssertEqual(birthday.nextOccurrence(from: day(2026, 12, 2)), Calendar(identifier: .gregorian).startOfDay(for: day(2027, 11, 29)))
        XCTAssertTrue(try item("2028-02-29", repeats: "yearly").occurs(on: day(2029, 2, 28)))
    }

    func testPlacesOpenInGoogleMaps() {
        let links = HubPlannerDraft.mapsLinks(for: " Ankara Merkez Park ")
        XCTAssertEqual(links.app?.absoluteString, "comgooglemaps://?daddr=Ankara%20Merkez%20Park&directionsmode=driving")
        XCTAssertEqual(links.web?.absoluteString, "https://www.google.com/maps/dir/?api=1&destination=Ankara%20Merkez%20Park")
        XCTAssertNil(HubPlannerDraft.mapsLinks(for: "  ").web)
    }

    func testMonthlyWeeklyAndOnce() throws {
        XCTAssertTrue(try item("2026-01-31", repeats: "monthly").occurs(on: day(2026, 2, 28)))
        XCTAssertTrue(try item("2026-12-02", repeats: "weekly").occurs(on: day(2026, 12, 16)))
        XCTAssertFalse(try item("2026-12-02", repeats: "weekly").occurs(on: day(2026, 12, 15)))
        let once = try item("2026-12-02", repeats: nil)
        XCTAssertFalse(once.occurs(on: day(2027, 12, 2)))
        XCTAssertNil(once.nextOccurrence(from: day(2026, 12, 3)))
    }
}
