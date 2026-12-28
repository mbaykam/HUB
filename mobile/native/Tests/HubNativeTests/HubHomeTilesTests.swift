import XCTest
@testable import HubNative

final class HubHomeTilesTests: XCTestCase {
    private func tile(_ id: String, extra: String = "") throws -> HubHomeTiles.Tile {
        try JSONDecoder().decode(HubHomeTiles.Tile.self, from: Data(#"""
        {"id":"\#(id)","kind":"countdown","title":"Exam","tint":"lilac","icon":"clock","wide":false,"by":"assistant",
         "createdAt":1,"updatedAt":1\#(extra)}
        """#.utf8))
    }

    func testReadsTheSharedLayoutAndTilesTheAssistantMade() throws {
        let value = try JSONDecoder().decode(HubHomeTiles.self, from: Data(#"""
        {"revision":4,"order":["todo","c-0a1b2c3d","stocks","news","todo"],"hidden":["stocks"],"canUndo":true,"removed":[],
         "tiles":[{"id":"c-0a1b2c3d","kind":"progress","title":"Shelf","tint":"warm","icon":"hammer","wide":true,"progress":0.4,
                   "detail":"Sanding","open":{"type":"calendar"},"by":"assistant","createdAt":1,"updatedAt":2}]}
        """#.utf8))
        XCTAssertEqual(value.known, ["todo", "c-0a1b2c3d", "stocks", "coming", "usage", "work", "pc", "steps", "notes"])
        XCTAssertEqual(value.shown.prefix(3), ["todo", "c-0a1b2c3d", "coming"])
        XCTAssertEqual(value.tile("c-0a1b2c3d")?.progress, 0.4)
        XCTAssertEqual(try JSONDecoder().decode(HubHomeTiles.self, from: JSONEncoder().encode(value)), value)
    }

    func testMovesShowsAndHides() {
        XCTAssertEqual(HubHomeTiles().shown, ["stocks", "coming", "todo", "usage", "work"], "The rest waits in the menu")
        var value = HubHomeTiles(hidden: [])
        XCTAssertEqual(value.move("notes", to: "stocks"), 0)
        XCTAssertEqual(value.order.first, "notes")
        XCTAssertEqual(value.move("notes", to: "coming"), 2)
        XCTAssertEqual(Array(value.order.prefix(4)), ["stocks", "coming", "notes", "todo"])
        XCTAssertNil(value.move("notes", to: "notes"))
        value.show("stocks", false)
        value.show("stocks", false)
        XCTAssertEqual(value.hidden, ["stocks"])
        value.show("stocks", true)
        XCTAssertEqual(value.hidden, [])
    }

    func testKeepsTheSizeTheUserChose() throws {
        var value = HubHomeTiles()
        XCTAssertNil(value.size("stocks"), "A tile has its own size until one is chosen")
        value.resize("stocks", .large)
        XCTAssertEqual(value.size("stocks"), .large)
        XCTAssertEqual(try JSONDecoder().decode(HubHomeTiles.self, from: JSONEncoder().encode(value)).size("stocks"), .large)
        value.sizes?["todo"] = "enormous"
        XCTAssertNil(value.size("todo"))
        XCTAssertEqual(HubHomeTilesChange.size("todo", .wide).command as? [String: String], ["action": "size", "id": "todo", "size": "wide"])
    }

    func testRowsKeepWideTilesAlone() {
        XCTAssertEqual(HubHomeTiles.rows(["a", "W", "b", "c", "d"]) { $0 == "W" }, [["a"], ["W"], ["b", "c"], ["d"]])
    }

    func testCountsWholeDays() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC")), now = Date(timeIntervalSince1970: 1_798_070_400 + 80_000)
        // 1,798,070,400 is 24 December 2026, 00:00 UTC.
        XCTAssertEqual(try tile("c-1", extra: #","date":"2026-12-24""#).days(from: now, timeZone: utc), 0)
        XCTAssertEqual(try tile("c-1", extra: #","date":"2026-12-31""#).days(from: now, timeZone: utc), 7)
        XCTAssertEqual(try tile("c-1", extra: #","date":"2026-12-23""#).days(from: now, timeZone: utc), -1)
        XCTAssertNil(try tile("c-1").days(from: now, timeZone: utc))
    }

    func testOnlyPlainHttpsLinksOpen() throws {
        XCTAssertEqual(try tile("c-1", extra: #","open":{"type":"link","url":"https://example.com/a"}"#).link?.host, "example.com")
        for url in ["http://example.com", "tel:123", "https://user:pw@example.com", ""] {
            XCTAssertNil(try tile("c-1", extra: #","open":{"type":"link","url":"\#(url)"}"#).link, url)
        }
        XCTAssertNil(try tile("c-1", extra: #","open":{"type":"app","url":"https://example.com"}"#).link)
    }
}
