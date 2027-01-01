import XCTest
@testable import HubNative

final class HubNeedsYouTests: XCTestCase {
    func testAnUnknownKindOrABadIdDoesNotHideTheOthers() throws {
        let list = try JSONDecoder().decode(HubNeedsYouList.self, from: Data(#"""
        {"items":[
          {"id":"chat:session-a","kind":"question","title":"Shelf","detail":"Oak or birch?","at":5,"project":"Garden","sessionId":"session-a"},
          {"id":"x","kind":"later","title":"New","detail":"","at":4},
          {"id":"chat:session-a","kind":"question","title":"Twice","detail":"","at":3},
          {"id":"goal:g:a","kind":"approval","title":"Site","detail":"Publish it","at":2,"goalId":"g","approvalId":"a","revision":3}
        ],"missing":["mail"]}
        """#.utf8))
        XCTAssertEqual(list.items.map(\.title), ["Shelf", "Site"])
        XCTAssertNil(list.items[0].decision)
        XCTAssertEqual(list.items[1].decision?.revision, 3)
    }
}
