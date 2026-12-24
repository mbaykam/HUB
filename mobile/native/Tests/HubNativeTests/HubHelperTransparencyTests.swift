import Foundation
import XCTest
@testable import HubNative

final class HubHelperTransparencyTests: XCTestCase {
    func testOldHostPayloadRemainsReadable() throws {
        let data = Data(#"{"sessionId":"child","title":"Helper","brief":"Read a file","running":false,"outcome":"done","entries":[]}"#.utf8)
        let work = try JSONDecoder().decode(HubHelperTransparency.self, from: data)
        XCTAssertEqual(work.statusLabel, "Done")
        XCTAssertNil(work.duration())
        XCTAssertFalse(work.canRetry)
        XCTAssertNil(work.actualRoute)
        XCTAssertNil(work.routing)
        XCTAssertEqual(HubHelperTransparency.billingLabel(nil), "Billing unknown")
    }

    func testOnePlainLineSaysModelTimeAndLatestStep() throws {
        let data = Data(#"{"sessionId":"child","title":"Helper","brief":"Compare","running":true,"outcome":"running","startedAt":1000000,"doing":"Reading example.com","actualRoute":{"provider":"claude-code","model":"claude-sonnet-5","billingBasis":"subscription","evidence":"response"},"entries":[]}"#.utf8)
        let work = try JSONDecoder().decode(HubHelperTransparency.self, from: data)
        XCTAssertEqual(work.summary(now: Date(timeIntervalSince1970: 1000 + 185)), "Working · Claude Sonnet 5 · 3 min")
        XCTAssertEqual(work.latest, "Reading example.com")
        XCTAssertFalse(work.canRetry)
    }

    func testAFailedHelperSaysWhyAndCanBeTriedAgain() throws {
        let data = Data(#"{"sessionId":"child","title":"Helper","brief":"Compare","running":false,"outcome":"failed","startedAt":0,"reason":"The connection to the model failed.","blocker":"ECONNRESET","entries":[]}"#.utf8)
        let work = try JSONDecoder().decode(HubHelperTransparency.self, from: data)
        XCTAssertEqual(work.latest, "The connection to the model failed.")
        XCTAssertTrue(work.canRetry)
    }

    func testChosenAndObservedModelsRemainDistinct() throws {
        let data = Data(#"{"sessionId":"child","title":"Helper","brief":"Inspect code","running":true,"outcome":"waiting","currentOperation":"Waiting to retry model request","blocker":"Rate limited","routing":{"preset":"auto","provider":"claude-code","model":"opus","billingBasis":"subscription","reason":"Configured subscription route"},"actualRoute":{"provider":"openai-codex","model":"gpt-5","billingBasis":"subscription","evidence":"response"},"routeChanges":[{"provider":"openai-codex","model":"gpt-5","billingBasis":"subscription","at":10}],"entries":[{"kind":"event","title":"Waiting to retry model request","at":10}]}"#.utf8)
        let work = try JSONDecoder().decode(HubHelperTransparency.self, from: data)
        XCTAssertEqual(work.statusLabel, "Waiting")
        XCTAssertEqual(work.routing?.model, "opus")
        XCTAssertEqual(work.actualRoute?.model, "gpt-5")
        XCTAssertEqual(work.blocker, "Rate limited")
        XCTAssertEqual(work.routeChanges?.count, 1)
        XCTAssertEqual(HubHelperTransparency.billingLabel("api"), "Metered API")
    }
}
