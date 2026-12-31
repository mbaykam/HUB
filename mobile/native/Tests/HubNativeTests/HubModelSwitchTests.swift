import XCTest
@testable import HubNative

@MainActor
final class HubModelSwitchTests: XCTestCase {
    private var calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return value
    }()

    private func timeline(_ events: [String]) throws -> HubChatSnapshot {
        var timeline = HubChatTimeline()
        for source in events { timeline.apply(try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self, from: Data(source.utf8))) }
        return timeline.snapshot
    }

    func testAReplyOfTheSecondModelSaysWhoWroteItAndWhy() throws {
        let snapshot = try timeline([
            #"{"type":"turn/start","seq":1,"data":{"turn":1}}"#,
            #"{"type":"assistant/chunk","seq":2,"data":{"turn":1,"chunk":{"type":"text-delta","index":0,"text":"Half"}}}"#,
            #"{"type":"llm/retry","seq":3,"data":{"turn":1,"step":1,"retry":1,"maxRetries":1,"delayMs":0,"policyKey":"hub-fallback:{\"from\":\"Opus\",\"to\":\"GPT\",\"why\":\"limit\",\"mode\":\"Smart\",\"until\":1798722000000}","failure":{"code":"subscription-limit","message":"Used up."}}}"#,
            #"{"type":"llm/retry-started","seq":4,"data":{"turn":1,"step":1,"retry":1}}"#,
            #"{"type":"assistant/message","seq":5,"data":{"turn":1,"message":{"content":[{"type":"text","text":"Whole."}]}}}"#,
        ])
        XCTAssertEqual(snapshot.partial, "", "the half answer is gone")
        let change = try XCTUnwrap(HubModelSwitch.last(in: snapshot.activity))
        XCTAssertEqual([change.from, change.to, change.why, change.mode], ["Opus", "GPT", "limit", "Smart"])
        XCTAssertEqual(HubModelSwitch.tidy(snapshot.activity).count, 1, "a switch is one step, not two")
        // The saved copy of a chat keeps it.
        let kept = try JSONDecoder().decode([HubChatActivity].self, from: JSONEncoder().encode(snapshot.activity))
        XCTAssertEqual(HubModelSwitch.last(in: kept), change)
    }

    func testAnOrdinaryRetryOrAnOddKeyIsNoSwitch() throws {
        let snapshot = try timeline([
            #"{"type":"llm/retry","seq":1,"data":{"turn":1,"retry":1,"maxRetries":5,"delayMs":500,"policyKey":"[\"normal\"]","failure":{"code":"SERVER"}}}"#,
            #"{"type":"llm/retry-started","seq":2,"data":{"turn":1,"retry":1}}"#,
            #"{"type":"llm/retry","seq":3,"data":{"turn":1,"retry":1,"policyKey":"hub-fallback:not json","failure":{"code":"SERVER"}}}"#,
        ])
        XCTAssertNil(HubModelSwitch.last(in: snapshot.activity))
        XCTAssertEqual(HubModelSwitch.tidy(snapshot.activity).count, 3)
    }

    func testWhenNeitherModelAnsweredTheReplyHasNoMark() throws {
        let snapshot = try timeline([
            #"{"type":"llm/retry","seq":1,"data":{"turn":1,"retry":1,"policyKey":"hub-fallback:{\"from\":\"Opus\",\"to\":\"GPT\",\"why\":\"limit\"}","failure":{"code":"x","message":"y"}}}"#,
            #"{"type":"llm/retry","seq":2,"data":{"turn":1,"retry":1,"policyKey":"hub-return","failure":{"code":"x","message":"y"}}}"#,
        ])
        XCTAssertNil(HubModelSwitch.last(in: snapshot.activity))
    }

    func testTheReasonIsInPlainWords() {
        let now = Date(timeIntervalSince1970: 1_798_707_600), english = Locale(identifier: "en_GB")
        func words(_ why: String, _ until: Double? = nil) -> String { HubModelSwitch(from: "Opus", to: "GPT", why: why, until: until).reason(now: now, calendar: calendar, locale: english) }
        XCTAssertEqual(words("limit", (now.timeIntervalSince1970 + 3_600) * 1_000), "Opus has reached its limit until 13:00")
        XCTAssertTrue(words("limit", (now.timeIntervalSince1970 + 86_400) * 1_000).contains("Fri"))
        XCTAssertEqual(words("limit", (now.timeIntervalSince1970 - 60) * 1_000), "Opus has reached its limit")
        XCTAssertEqual(words("unreachable"), "Opus could not be reached")
        XCTAssertEqual(words("something new"), "Opus did not work")
    }

    func testAModeKnowsItsSecondModelAndAnOlderOneDoesNot() throws {
        let modes = try JSONDecoder().decode([HubMode].self, from: Data(#"[{"id":"a","title":"Smart","icon":"brain","unrestricted":false,"made":false,"fallback":{"provider":"codex","model":"gpt"}},{"id":"b","title":"Fast","icon":"bolt","unrestricted":false,"made":false}]"#.utf8))
        XCTAssertEqual(modes[0].fallback?.model, "gpt")
        XCTAssertNil(modes[1].fallback)
    }

    // MARK: - Trying again without a word

    private struct Lost: Error {}

    func testALoadIsTriedAFewTimesBeforeAnyoneHearsOfIt() async throws {
        var tries = 0, waited: [Double] = [], heard: [Int] = []
        let value = try await HubQuietRetry.run(sleep: { waited.append($0) }, failed: { attempt, _ in heard.append(attempt) }) { () async throws -> String in
            tries += 1
            if tries < 3 { throw Lost() }
            return "here"
        }
        XCTAssertEqual(value, "here")
        XCTAssertEqual(waited, [1, 3])
        XCTAssertEqual(heard, [1, 2])
    }

    func testItGivesUpInTheEnd() async {
        var tries = 0
        do {
            _ = try await HubQuietRetry.run(sleep: { _ in }) { () async throws -> String in tries += 1; throw Lost() }
            XCTFail("must fail")
        } catch { XCTAssertTrue(error is Lost) }
        XCTAssertEqual(tries, HubQuietRetry.waits.count + 1)
        // Slow failures do not keep the page waiting for minutes.
        var time = 0.0
        tries = 0
        _ = try? await HubQuietRetry.run(clock: { time += 30; return time }, sleep: { _ in }) { () async throws -> String in tries += 1; throw Lost() }
        XCTAssertEqual(tries, 2)
    }

    func testSigningInOrLeavingIsNotTriedAgain() async {
        for error in [HubAttachmentError.signInRequired as Error, CancellationError(), URLError(.cancelled)] {
            var tries = 0
            _ = try? await HubQuietRetry.run(sleep: { _ in }) { () async throws -> String in tries += 1; throw error }
            XCTAssertEqual(tries, 1)
        }
        XCTAssertEqual(HubQuietRetry.reason(URLError(.timedOut)), "network -1001")
        XCTAssertEqual(HubQuietRetry.reason(HubAttachmentError.invalidResponse), "invalidResponse")
        XCTAssertEqual(HubDiagnosticNote(area: "app", step: "load-\(HubHomeData.graph.rawValue)-failed", build: "63").step, "load-graph-failed")
    }
}
