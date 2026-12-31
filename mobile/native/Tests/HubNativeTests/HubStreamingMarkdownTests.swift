import XCTest
@testable import HubNative

final class HubStreamingMarkdownTests: XCTestCase {
    private func shown(_ text: String) -> String { HubStreamingMarkdown(text).blocks.joined(separator: "\n\n") }

    func testMarksWithoutTheirOtherHalfAreClosedOrHeldBack() {
        let lines = [
            "Oat milk is **fine": "Oat milk is **fine**",
            "Oat milk is **": "Oat milk is",
            "Oat milk is *": "Oat milk is",
            "Oat milk is **fine*": "Oat milk is **fine**",
            "Oat milk is **fine**": "Oat milk is **fine**",
            "Oat milk is **fine ": "Oat milk is **fine**",
            "Oat milk is *fine": "Oat milk is *fine*",
            "**Bold and *both": "**Bold and *both***",
            "***All of it": "***All of it***",
            "It is ~~wrong": "It is ~~wrong~~",
            "Run `npm": "Run `npm`",
            "Run `": "Run",
            "Run **`": "Run",
            "Run **`npm": "Run **`npm`**",
            "In code `a * b ** c": "In code `a * b ** c`",
            "2 * 3 and 2*3 are 6": "2 * 3 and 2*3 are 6",
            "A star \\* stays": "A star \\* stays",
            "See [the ma": "See the ma",
            "See [the map](https://exam": "See the map",
            "See [the map](https://example.com)": "See [the map](https://example.com)",
            "See **[the map](https://exam": "See **the map**",
            "snake_case_name stays": "snake_case_name stays",
        ]
        for (written, expected) in lines { XCTAssertEqual(shown(written), expected, written) }
    }

    func testALineShowsOnceItHasWords() {
        XCTAssertTrue(HubStreamingMarkdown("").isEmpty)
        for mark in ["#", "## ", "-", "- ", "3.", "- [ ] ", "- [x", "- **", ">", "```", "![A cat](https://example.com/c"] {
            XCTAssertEqual(shown("Words\n\n" + mark), mark == "```" ? "Words\n\n```" : "Words", mark)
        }
        // Under a line of words, a lone hyphen would make them a heading.
        XCTAssertEqual(shown("Three things:\n-"), "Three things:")
        XCTAssertEqual(shown("Three things:\n- one"), "Three things:\n- one")
        XCTAssertEqual(shown("![A cat](https://example.com/c.png)"), "![A cat](https://example.com/c.png)")
        // A long rule is looked at only once.
        XCTAssertEqual(shown(String(repeating: "-", count: 4_000) + " x"), String(repeating: "-", count: 4_000) + " x")
    }

    func testATableAppearsAsATableAndGrowsByRows() {
        let head = "Compare:\n\n| Milk | Cup |\n"
        XCTAssertEqual(shown("Compare:\n\n| Mil"), "Compare:")
        XCTAssertEqual(shown(head), "Compare:")
        XCTAssertEqual(shown(head + "|---|"), "Compare:")
        XCTAssertEqual(shown(head + "|---|---|\n"), "Compare:\n\n| Milk | Cup |\n|---|---|")
        XCTAssertEqual(shown(head + "|---|---|\n| Oat | 1"), "Compare:\n\n| Milk | Cup |\n|---|---|")
        XCTAssertEqual(shown(head + "|---|---|\n| Oat | 120 |\n"), "Compare:\n\n| Milk | Cup |\n|---|---|\n| Oat | 120 |")
    }

    func testFinishedPartsStayAsTheyAre() {
        let text = "# Title\n\nFirst part.\n\n1. one\n\n   more\n\n2. two\n\nAfter the list.\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n\nThe **end"
        XCTAssertEqual(HubStreamingMarkdown(text).blocks,
                       ["# Title", "First part.", "1. one\n\n   more\n\n2. two", "After the list.", "```swift\nlet a = 1\n\nlet b = 2\n```", "The **end**"])
        // Letter by letter: a part that has been left behind never changes again.
        var before: [String] = []
        for end in text.indices {
            let now = HubStreamingMarkdown(String(text[...end])).blocks
            let kept = before.dropLast()
            XCTAssertEqual(Array(now.prefix(kept.count)), Array(kept), String(text[...end]))
            before = now
        }
    }

    func testCodeGrowsAndADrawingWaits() {
        XCTAssertEqual(shown("So:\n\n```sh\nls *\n``"), "So:\n\n```sh\nls *")
        XCTAssertEqual(shown("So:\n\n```sh\nls **a"), "So:\n\n```sh\nls **a")
        let drawing = HubStreamingMarkdown("Look:\n\n```svg\n<svg viewBox=\"0 0")
        XCTAssertEqual(drawing.blocks, ["Look:"])
        XCTAssertTrue(drawing.drawing)
        XCTAssertFalse(HubStreamingMarkdown("```svg\n").isEmpty)
        let done = HubStreamingMarkdown("Look:\n\n```svg\n<svg></svg>\n```\n\nThere.")
        XCTAssertFalse(done.drawing)
        XCTAssertEqual(done.blocks, ["Look:", "```svg\n<svg></svg>\n```", "There."])
    }

    func testAnyBeginningOfAnAnswerIsTakenIn() {
        let text = "## Yes 🎉\r\n\n> *Note*: `a|b` [x](y)\n\n* **A**: b\n  1) c ~~d~~\n\n|a|\n|-|\n|**b**|\n\n~~~\n*\n~~~\n![p](https://e.x/p.png)\n---\n\\"
        for end in text.indices { _ = HubStreamingMarkdown(String(text[...end])) }
        for start in text.indices { _ = HubStreamingMarkdown(String(text[start...])) }
    }
}
