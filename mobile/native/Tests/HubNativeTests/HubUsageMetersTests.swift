import XCTest
@testable import HubNative

final class HubUsageMetersTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func usage(claude: String, codex: String = #"{"state":"ready"}"#, router: String = #"{"state":"ready"}"#) throws -> HubUsageSnapshot {
        try JSONDecoder().decode(HubUsageSnapshot.self, from: Data(#"""
        {"updatedAt":"2026-12-24T00:00:00.000Z","codex":\#(codex),"openRouter":\#(router),
         "unlid":{"state":"not-configured"},"soniox":{"state":"not-configured"},"claudeCode":\#(claude)}
        """#.utf8))
    }

    func testShowsEachServicesFullestLimit() throws {
        let value = try usage(
            claude: #"{"state":"ready","windows":[{"id":"five_hour","usedPercent":34,"resetsAt":1798003600},{"id":"seven_day","usedPercent":86,"resetsAt":1798100000}]}"#,
            codex: #"{"state":"ready","rateLimits":[{"id":"codex","windows":[{"remainingPercent":42,"windowSeconds":18000},{"remainingPercent":90,"windowSeconds":604800}]}]}"#,
            router: #"{"state":"ready","limit":{"amount":8,"remaining":6}}"#)
        XCTAssertEqual(value.meters(now: now), [.init(id: "claude", used: 86, seconds: 604_800), .init(id: "codex", used: 58, seconds: 18_000),
                                                .init(id: "openrouter", used: 25, seconds: nil)])
    }

    func testAnOldReadingIsNotShownAsZero() throws {
        let value = try usage(claude: #"{"state":"ready","windows":[{"id":"five_hour","usedPercent":97,"resetsAt":1797999999}]}"#)
        XCTAssertEqual(value.meters(now: now), [.init(id: "claude", used: nil, seconds: nil)])
    }

    func testARenewedLimitIsLeftOut() throws {
        let value = try usage(claude: #"{"state":"ready","windows":[{"id":"five_hour","usedPercent":97,"resetsAt":1797999999},{"id":"seven_day","usedPercent":12,"resetsAt":1798100000}]}"#)
        XCTAssertEqual(value.meters(now: now), [.init(id: "claude", used: 12, seconds: 604_800)])
    }

    func testServicesWithoutALimitAreLeftOut() throws {
        let value = try usage(claude: #"{"state":"waiting"}"#, codex: #"{"state":"error","rateLimits":[]}"#, router: #"{"state":"ready","limit":{"amount":0,"remaining":0}}"#)
        XCTAssertEqual(value.meters(now: now), [])
    }
}
