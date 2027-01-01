import XCTest
@testable import HubNative

final class HubReplyBubblesTests: XCTestCase {
    private func paragraph(_ count: Int, _ letter: String = "a") -> String { String(repeating: letter, count: count) }

    func testAShortReplyIsOneBubble() {
        XCTAssertEqual(HubReplyBubbles.split("Yes.\n\nIt works."), [.bubble("Yes.\n\nIt works.")])
        XCTAssertEqual(HubReplyBubbles.split(""), [])
    }

    func testALongReplyBecomesAFewBubbles() {
        let text = (0..<30).map { _ in paragraph(200) }.joined(separator: "\n\n")
        let parts = HubReplyBubbles.split(text)
        XCTAssertGreaterThan(parts.count, 2)
        XCTAssertLessThan(parts.count, 8)
        XCTAssertEqual(parts.map(\.source).joined(separator: "\n\n"), text, "Nothing is lost")
    }

    func testTablesCodeAndPicturesStandAlone() {
        let text = "Here:\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet a = 1\n\nlet b = 2\n```\nAnd\n![x](https://a.example/x.png)\n![y](https://a.example/y.png)\nDone"
        XCTAssertEqual(HubReplyBubbles.split(text), [
            .bubble("Here:"), .wide("| a | b |\n|---|---|\n| 1 | 2 |"), .wide("```swift\nlet a = 1\n\nlet b = 2\n```"),
            .bubble("And"), .wide("![x](https://a.example/x.png)\n![y](https://a.example/y.png)"), .bubble("Done"),
        ])
    }

    func testAHeadingAndAnAnnouncementStayWithWhatFollows() {
        let text = paragraph(300) + "\n\n## Next\n\n" + paragraph(300) + "\n\nTwo things:\n\n- one\n- two"
        let parts = HubReplyBubbles.split(text)
        XCTAssertTrue(parts[1].source.hasPrefix("## Next\n\na"))
        XCTAssertTrue(parts.contains { $0.source.hasSuffix("Two things:\n\n- one\n- two") })
    }

    func testAListIsNotTornApart() {
        let text = (1...6).map { "\($0). " + paragraph(60) }.joined(separator: "\n\n")
        XCTAssertEqual(HubReplyBubbles.split(text).count, 1)
    }

    /// While a reply is written, finished bubbles never change.
    func testBubblesStayWhileTheRestIsWritten() {
        let text = "## Title\n\n" + (0..<8).map { _ in paragraph(180) }.joined(separator: "\n\n") + "\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n" + paragraph(500, "c")
        let whole = HubReplyBubbles.split(text)
        for end in stride(from: 1, to: text.count, by: 37) {
            let parts = HubReplyBubbles.split(String(text.prefix(end)))
            for (index, part) in parts.dropLast().enumerated() { XCTAssertEqual(part, whole[index], "after \(end)") }
        }
    }

    func testLinksExplainedAtTheEndKeepWorking() {
        XCTAssertEqual(HubReplyBubbles.split(paragraph(400) + " [a][1]\n\n" + paragraph(400) + "\n\n[1]: https://a.example").count, 1)
    }
}
