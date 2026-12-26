import XCTest
@testable import HubNative

final class HubMarketsTests: XCTestCase {
    func testReadsPricesAndKeepsAnEntryWithoutOne() throws {
        let data = Data(#"""
        {"entries":[
          {"symbol":"XU100.IS","name":"BIST 100","by":"user","at":1,"quote":{"symbol":"XU100.IS","name":"BIST 100","currency":"TRY",
           "price":10250.5,"previousClose":10169.1,"changePercent":0.8,"decimals":2,"at":1794500000000,"open":true,"kind":"index","points":[1,2,3]}},
          {"symbol":"NOPE","name":"Nope","by":"assistant","at":2,"failed":true}],"updatedAt":1794500000000}
        """#.utf8)
        let value = try JSONDecoder().decode(HubMarkets.self, from: data)
        XCTAssertEqual(value.entries.map(\.id), ["XU100.IS", "NOPE"])
        let quote = try XCTUnwrap(value.entries[0].quote)
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(quote.text(quote.price, locale: english), "10,250.50")
        XCTAssertEqual(quote.changeText(locale: english), "+0.8%")
        XCTAssertNil(value.entries[1].quote)
        XCTAssertEqual(value.entries[1].failed, true)
    }

    func testAddsUpWhatIsOwned() throws {
        let value = try JSONDecoder().decode(HubMarkets.self, from: Data(#"""
        {"entries":[{"symbol":"AAPL","name":"Apple","by":"user","at":1,"amount":2.5,"quote":{"symbol":"AAPL","name":"Apple","currency":"USD",
          "price":200,"decimals":2,"at":1794500000000,"open":false,"kind":"equity","points":[]}}],
         "totals":[{"currency":"USD","value":500,"change":-25,"missing":0}],"updatedAt":1794500000000}
        """#.utf8))
        XCTAssertEqual(value.entries[0].worth, 500)
        let total = try XCTUnwrap(value.totals?.first), english = Locale(identifier: "en_US")
        XCTAssertEqual(try XCTUnwrap(total.changePercent), -25.0 / 525, accuracy: 0.0001)
        XCTAssertEqual(HubMarkets.money(1234.5, "USD", locale: english), "$1,234.50")
        XCTAssertEqual(HubMarkets.money(25, "USD", signed: true, locale: english), "+$25.00")
        XCTAssertEqual(HubMarkets.amount(from: " 12,5 "), 12.5)
        XCTAssertEqual(HubMarkets.amount(from: "0"), 0)
        for wrong in ["", "-1", "many", "nan", "inf"] { XCTAssertNil(HubMarkets.amount(from: wrong), wrong) }
    }

    func testReadsTheCheckInSwitch() throws {
        let value = try JSONDecoder().decode(HubCheckIn.self, from: Data(#"{"enabled":true,"perDay":2,"said":[],"lastCheckAt":null,"lastError":null}"#.utf8))
        XCTAssertEqual(value, HubCheckIn(enabled: true, perDay: 2))
    }
}
