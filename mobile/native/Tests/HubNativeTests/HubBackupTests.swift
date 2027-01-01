import XCTest
@testable import HubNative

final class HubBackupTests: XCTestCase {
    private func status(running: Bool = false, last: Double? = nil, error: String? = nil) throws -> HubBackupStatus {
        let copy = last.map { #"{"id":"a","at":\#($0),"files":3,"bytes":12,"added":4,"skipped":0}"# }
        return try JSONDecoder().decode(HubBackupStatus.self, from: Data(#"""
        {"running":\#(running),"last":\#(copy ?? "null"),"next":null,"error":\#(error.map { "\"\($0)\"" } ?? "null"),"items":[\#(copy ?? "")],"restored":null}
        """#.utf8))
    }

    func testTheCopyInICloudIsOptional() throws {
        XCTAssertNil(try status().away, "an older HUB on the PC does not know it")
        let value = #"{"running":false,"last":null,"next":null,"error":null,"items":[],"restored":null,"away":{"found":true,"on":true,"running":false,"last":1000000000,"bytes":12,"error":null}}"#
        let away = try XCTUnwrap(JSONDecoder().decode(HubBackupStatus.self, from: Data(value.utf8)).away)
        let tested = try JSONDecoder().decode(HubBackupStatus.self, from: Data(#"{"running":false,"items":[],"test":{"at":1000000,"ok":false,"files":3,"problem":"One file is damaged"}}"#.utf8)).test
        XCTAssertEqual(tested?.ok, false)
        XCTAssertEqual(tested?.problem, "One file is damaged")
        XCTAssertNil(try status().test, "A PC that does not test yet")
        XCTAssertTrue(away.found && away.on)
        XCTAssertEqual(away.date, Date(timeIntervalSince1970: 1_000_000))
    }

    func testTellsHowTheBackupIsDoing() throws {
        let now = Date(timeIntervalSince1970: 1_000_000), hour = 3_600_000.0, today = 1_000_000_000.0
        XCTAssertEqual(try status().health(now: now), .none)
        XCTAssertEqual(try status(last: today - 20 * hour).health(now: now), .fine)
        XCTAssertEqual(try status(last: today - 49 * hour).health(now: now), .late)
        XCTAssertEqual(try status(last: today, error: "No space").health(now: now), .failed("No space"))
        XCTAssertEqual(try status(running: true, error: "No space").health(now: now), .running)
        XCTAssertEqual(try status(last: today).items.first?.date, now)
    }
}
