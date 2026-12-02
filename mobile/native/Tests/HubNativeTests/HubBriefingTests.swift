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

    func testKnowledgeActivityReadsAsWhatLinkedWhereAndWhy() throws {
        let json = #"{"id":"a","status":"done","outcome":"organized","updatedAt":1,"warnings":["Saved organization is awaiting its Obsidian projection."],"changes":["#
            + #"{"kind":"tag","action":"saved","title":"OCR"},"#
            + #"{"kind":"assignment","action":"changed","title":"Notları sürekli düzenlemesini istemiyor → Assistant Preferences","id":"m1"},"#
            + #"{"kind":"link","action":"saved evidence","title":"Notları sürekli düzenlemesini istemiyor → Helper Kullanımı · aynı tercih","id":"m1","targetId":"c1"},"#
            + #"{"kind":"reflection","action":"saved","title":"Seyrek otomasyon istiyor."}]}"#
        let entry = try JSONDecoder().decode(HubKnowledgeActivity.Entry.self, from: Data(json.utf8))
        let summary = entry.summary
        XCTAssertEqual(summary.subject, "Notları sürekli düzenlemesini istemiyor")
        XCTAssertEqual(summary.links, [.init(target: "Helper Kullanımı", why: "aynı tercih", targetId: "c1")])
        XCTAssertEqual(summary.placedIn, ["Assistant Preferences"])
        XCTAssertEqual(summary.tags, ["OCR"])
        XCTAssertEqual(summary.insight, "Seyrek otomasyon istiyor.")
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
