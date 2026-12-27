import XCTest
@testable import HubNative

final class HubNotePictureTests: XCTestCase {
    func testAPictureKeepsItsSizeAndWhatItIsMadeOf() throws {
        let plain = try XCTUnwrap(HubNotePicture("![Photo](attachments/a.jpg)"))
        XCTAssertNil(plain.width)
        XCTAssertEqual(plain.markdown, "![Photo](attachments/a.jpg)")
        var small = plain
        small.width = 180.4
        XCTAssertEqual(small.markdown, "![Photo|180](attachments/a.jpg)")
        XCTAssertEqual(HubNotePicture(small.markdown)?.width, 180)
        XCTAssertEqual(HubNotePicture(small.markdown)?.name, "Photo")
        XCTAssertEqual(HubNoteMarkdown.parse("Trip\n" + small.markdown).last?.object, small.markdown, "still a line of its own")

        let drawn = HubNotePicture(name: "Drawing", path: "attachments/p.jpg", width: 200, strokes: "attachments/s.drawing", photo: "attachments/a.jpg", page: 357)
        XCTAssertEqual(drawn.markdown, #"![Drawing|200](attachments/p.jpg "drawing:attachments/s.drawing on:attachments/a.jpg w:357")"#)
        XCTAssertEqual(HubNotePicture(drawn.markdown), drawn)
    }

    func testOlderAndForeignPicturesStayAsTheyAre() throws {
        let old = #"![Drawing](attachments/x.png "drawing:attachments/y.drawing")"#
        XCTAssertEqual(HubNotePicture(old)?.strokes, "attachments/y.drawing")
        XCTAssertNil(HubNotePicture(old)?.page)
        XCTAssertEqual(HubNotePicture(old)?.markdown, old)
        let other = #"![A | B](https://example.com/a.png "My title")"#
        XCTAssertNil(HubNotePicture(other)?.width)
        XCTAssertEqual(HubNotePicture(other)?.markdown, #"![A  B](https://example.com/a.png "My title")"#)
        XCTAssertNil(HubNotePicture("| a | b |"))
    }
}
