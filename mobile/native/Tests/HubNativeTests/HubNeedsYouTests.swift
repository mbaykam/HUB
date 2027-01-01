import XCTest
@testable import HubNative

final class HubNeedsYouTests: XCTestCase {
    func testAnUnknownKindOrABadIdDoesNotHideTheOthers() throws {
        let list = try JSONDecoder().decode(HubNeedsYouList.self, from: Data(#"""
        {"items":[
          {"id":"chat:session-a","kind":"question","title":"Shelf","detail":"Oak or birch?","at":5,"project":"Garden","sessionId":"session-a"},
          {"id":"x","kind":"later","title":"New","detail":"","at":4},
          {"id":"chat:session-a","kind":"question","title":"Twice","detail":"","at":3},
          {"id":"goal:g:a","kind":"approval","title":"Site","detail":"Publish it","at":2,"goalId":"g","approvalId":"a","revision":3},
          {"id":"script:j:b","kind":"script","title":"Scan","detail":"C:\\Jobs\\b.ps1","at":1,"jobId":"j","path":"C:\\Jobs\\b.ps1"}
        ],"missing":["mail"]}
        """#.utf8))
        XCTAssertEqual(list.items.map(\.title), ["Shelf", "Site", "Scan"])
        XCTAssertEqual(list.items[2].script?.path, "C:\\Jobs\\b.ps1")
        XCTAssertEqual(list.items.map(\.canDecide), [false, true, true])
        XCTAssertNil(list.items[0].decision)
        XCTAssertEqual(list.items[1].decision?.revision, 3)
    }
}
