import XCTest
@testable import HubNative

final class HubAnswerLayoutTests: XCTestCase {
    func testPricesAndAmountsLineUpButWordsAndDatesInWordsDoNot() {
        for text in ["₺1.250,50", "-3.4%", "12 kg", "USD 40", "08:30"] { XCTAssertTrue(HubAnswerLayout.isNumber(text), text) }
        for text in ["", "Birch", "3 days left", "Room 204 upstairs"] { XCTAssertFalse(HubAnswerLayout.isNumber(text), text) }
    }

    func testAColumnWithMissingPricesIsStillAColumnOfNumbers() {
        XCTAssertTrue(HubAnswerLayout.isNumberColumn(["10", "—", "12"]))
        XCTAssertFalse(HubAnswerLayout.isNumberColumn(["10", "about ten"]))
        XCTAssertFalse(HubAnswerLayout.isNumberColumn(["—", ""]))
    }

    func testCheckboxesInLists() {
        XCTAssertEqual(HubAnswerLayout.checkbox("[ ] Buy glue")?.done, false)
        XCTAssertEqual(HubAnswerLayout.checkbox("[x] Buy glue")?.done, true)
        XCTAssertNil(HubAnswerLayout.checkbox("[note] Buy glue"))
    }
}