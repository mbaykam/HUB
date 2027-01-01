import XCTest
@testable import HubNative

final class HubScheduleHistoryTests: XCTestCase {
    func testARunSaysWhatItDidAndWhatCameOfIt() throws {
        let history = try JSONDecoder().decode(HubScheduleHistory.self, from: Data(#"""
        {"runs":[
          {"id":"c","at":3,"status":"running"},
          {"id":"b","at":2,"seconds":4,"status":"failed","error":"No sign-in"},
          {"id":"a","at":1,"seconds":61,"status":"completed","quiet":true,"did":["web_fetch 2","hub_run_script","camofox_open","camofox_snapshot 3"]}
        ]}
        """#.utf8))
        XCTAssertEqual(history.runs.map(\.outcome), ["Working on it now", "No sign-in", "Nothing new"])
        XCTAssertEqual(history.runs[2].work, "Reading a page (2), Running a script, Using a website (4)")
        XCTAssertEqual(history.runs[0].work, "")
    }

    func testAScriptIsNamedByItsFile() throws {
        let script = try JSONDecoder().decode(HubSchedule.Script.self, from: Data(#"{"path":"C:\\My Jobs\\scan.ps1"}"#.utf8))
        XCTAssertEqual(script.name, "scan.ps1")
        XCTAssertTrue(script.waits)
    }
}
