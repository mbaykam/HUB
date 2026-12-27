import Foundation
import XCTest
@testable import HubNative

final class HubLinksTests: XCTestCase {
    private func links(_ text: String) -> [String] { HubLinks.find(in: text).map(\.url.absoluteString) }

    func testEveryKindOfAddressCanBeTapped() {
        XCTAssertEqual(links("See https://example.com/a?b=1, then http://example.org."), ["https://example.com/a?b=1", "http://example.org"])
        XCTAssertEqual(links("Look at www.example.com and example.org/page"), ["https://www.example.com", "https://example.org/page"])
        XCTAssertEqual(links("Şuraya bak: https://example.com/sayfa"), ["https://example.com/sayfa"])
        XCTAssertEqual(links("Write to someone@example.com"), ["mailto:someone@example.com"])
    }

    func testFilesAndPlainWordsStayWords() {
        XCTAssertEqual(links("Open notes.md and run build.py. Then wait... it is 12.30."), [])
        XCTAssertEqual(links("Nothing here"), [])
        XCTAssertEqual(links("https://user:secret@example.com"), [], "An address that hides a password is not opened")
        XCTAssertFalse(HubLinks.opens(URL(string: "javascript:alert(1)")!))
        XCTAssertFalse(HubLinks.opens(URL(string: "file:///C:/a.txt")!))
    }

    func testTheWordsStayTheSame() {
        let text = "Önce https://example.com/a, sonra www.example.org 👍 bitti."
        let linked = HubLinks.linked(text)
        XCTAssertEqual(String(linked.characters), text)
        XCTAssertEqual(linked.runs.compactMap(\.link).map(\.absoluteString), ["https://example.com/a", "https://www.example.org"])
        XCTAssertTrue(HubLinks.find(in: text)[0].full)
        XCTAssertFalse(HubLinks.find(in: text)[1].full)
    }
}
