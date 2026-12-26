import Foundation
import XCTest
@testable import HubNative

final class HubResearchProgressTests: XCTestCase {
    private func live(_ extra: String = "") throws -> HubResearchProgress? {
        let json = """
        {"live":{"version":1,"id":"job-1","sessionId":"chat-1","kind":"background","question":"q","phase":"reading","text":"Reading, 2 pages so far",
        "startedAt":1000000,"updatedAt":1005000,"seq":7,"searches":[{"query":"a","state":"done","results":3}],
        "pages":[{"title":"One","site":"a.example","url":"https://a.example/1","state":"used"},
                 {"title":"Two","site":"b.example","url":"javascript:alert(1)","state":"skipped","reason":"asks for a human check"}],
        "counts":{"found":3,"read":2,"used":1,"skipped":1,"claimsChecked":1}\(extra)}}
        """
        return try JSONDecoder().decode(HubResearchProgress.Answer.self, from: Data(json.utf8)).live
    }

    func testProgressReadsAndIgnoresWhatItDoesNotKnow() throws {
        let value = try XCTUnwrap(try live(",\"later\":{\"x\":1}"))
        XCTAssertTrue(value.running)
        XCTAssertEqual(value.summary(now: Date(timeIntervalSince1970: 1_042)), "1 skipped · 1 claim checked · 42 s",
                       "The line above already says how many pages were read")
        XCTAssertEqual(value.summary(now: Date(timeIntervalSince1970: 900_000_000)), "1 skipped · 1 claim checked", "Never an impossible time")
        XCTAssertEqual(value.pages[0].link?.host, "a.example")
        XCTAssertNil(value.pages[1].link, "Only web addresses may be opened")
        XCTAssertEqual(value.pages[1].note, "Skipped: asks for a human check")
    }

    func testTheLiveViewShowsThePageBeingReadAndNeverASkippedOne() throws {
        func current(_ states: [String]) throws -> String? {
            let pages = states.enumerated().map { #"{"title":"","site":"s","url":"https://s.example/\#($0.offset)","state":"\#($0.element)"}"# }
            let json = #"{"live":{"id":"r","sessionId":"c","kind":"quick","question":"q","phase":"reading","text":"","startedAt":1,"seq":1,"pages":[\#(pages.joined(separator: ","))],"counts":{"found":0,"read":0,"used":0,"skipped":0,"claimsChecked":0}}}"#
            return try JSONDecoder().decode(HubResearchProgress.Answer.self, from: Data(json.utf8)).live?.current?.url
        }
        XCTAssertEqual(try current(["reading", "used", "searching"]), "https://s.example/0")
        XCTAssertEqual(try current(["used", "used", "skipped"]), "https://s.example/1")
        XCTAssertEqual(try current(["searching", "searching", "skipped"]), "https://s.example/1")
        XCTAssertNil(try current(["skipped"]))
        XCTAssertNil(try current([]))
    }

    func testAFinishedRunKeepsItsOwnTime() throws {
        let value = try XCTUnwrap(try live(",\"endedAt\":1180000"))
        XCTAssertFalse(value.running)
        XCTAssertTrue(value.summary(now: Date()).hasSuffix("3 min"))
    }

    func testNoResearchAndAnOlderHubMeanNothingToShow() throws {
        XCTAssertNil(try JSONDecoder().decode(HubResearchProgress.Answer.self, from: Data("{\"live\":null}".utf8)).live)
        XCTAssertNil(try JSONDecoder().decode(HubResearchProgress.Answer.self, from: Data("{\"jobs\":[],\"characters\":[]}".utf8)).live)
    }

    func testStatusIsSaidInWordsAndOnlyOpenJobsCanBeSteered() throws {
        func job(_ state: String, _ status: String) throws -> HubResearchJob {
            let json = "{\"id\":\"j\",\"title\":\"t\",\"state\":\"\(state)\",\"status\":\"\(status)\",\"revision\":1,\"rounds\":0}"
            return try JSONDecoder().decode(HubResearchJob.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try job("paused", "needs-input").statusText, "Stopped before it was finished")
        XCTAssertEqual(try job("active", "something-new").statusText, "Something New")
        XCTAssertTrue(try job("active", "working").canSteer)
        XCTAssertFalse(try job("completed", "completed").canSteer)
    }
}
