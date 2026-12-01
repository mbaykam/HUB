import XCTest
@testable import HubNative

final class HubBriefingTests: XCTestCase {
    func testTheAssistantsBriefingDecodesAndOlderHUBStillWorks() throws {
        let written = #"{"topics":[{"id":"t1","title":"Bitcoin","by":"user","at":1}],"briefing":null,"refreshing":false,"stale":false,"#
            + #""written":{"at":1764658800000,"intro":"Piyasalar sakin.","by":"Vera","sections":[{"topicId":"t1","title":"Bitcoin","#
            + #""stories":[{"title":"Bitcoin yükseldi","summary":"Fiyat arttı.","source":"AA","url":"https://www.aa.com.tr/btc"}]}]},"#
            + #""writing":true,"writeFailure":null}"#
        let value = try JSONDecoder().decode(HubBriefing.self, from: Data(written.utf8))
        XCTAssertEqual(value.written?.intro, "Piyasalar sakin.")
        XCTAssertEqual(value.written?.sections.first?.stories.first?.link?.host, "www.aa.com.tr")
        XCTAssertTrue(value.writing)

        let older = #"{"topics":[],"briefing":null,"refreshing":false,"stale":false}"#
        let old = try JSONDecoder().decode(HubBriefing.self, from: Data(older.utf8))
        XCTAssertNil(old.written)
        XCTAssertFalse(old.writing)
    }

    func testSiriRouteDecodes() throws {
        let json = #"{"kind":"ask","request":"Adana'da yarın hava nasıl?","depth":"quick","mode":"fast","by":"model"}"#
        let route = try JSONDecoder().decode(HubSiriRoute.self, from: Data(json.utf8))
        XCTAssertEqual(route.kind, "ask")
        XCTAssertEqual(route.mode, "fast")
        let plain = try JSONDecoder().decode(HubSiriRoute.self, from: Data(#"{"kind":"call","request":"x","depth":"quick","by":"rules"}"#.utf8))
        XCTAssertNil(plain.mode)
    }
}
