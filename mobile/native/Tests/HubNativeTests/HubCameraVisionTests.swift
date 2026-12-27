import XCTest
@testable import HubNative

final class HubCameraVisionTests: XCTestCase {
    func testSceneHeaderIsCompactBase64urlJSON() throws {
        let scene = HubVisionScene(marks: [
            .init(id: 1, label: "Router", text: "AX55", x: 0.51234, y: 0.3, width: 0.2, height: 0.1),
            .init(id: 2, label: String(repeating: "x", count: 90), text: nil, x: -1, y: 2, width: .nan, height: 0.1),
        ])
        let header = scene.headerValue
        XCTAssertFalse(header.contains("+") || header.contains("/") || header.contains("="))
        var base64 = header.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(Data(base64Encoded: base64))) as? [String: Any])
        let marks = try XCTUnwrap(object["marks"] as? [[String: Any]])
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(marks[0]["x"] as? Double, 0.512)
        XCTAssertEqual((marks[1]["label"] as? String)?.count, 40)
        XCTAssertEqual(marks[1]["x"] as? Double, 0)
        XCTAssertEqual(marks[1]["y"] as? Double, 1)
        XCTAssertEqual(marks[1]["width"] as? Double, 0)
    }

    func testEveryNameOnThePictureShowsOnceAndNeverOverAnother() {
        func thing(_ id: Int, _ label: String, _ text: String? = nil, x: CGFloat, y: CGFloat) -> HubCameraNames.Thing {
            .init(id: id, label: label, text: text, box: CGRect(x: x, y: y, width: 80, height: 40))
        }
        let area = CGRect(x: 0, y: 100, width: 400, height: 500)
        let things = [thing(1, "Text", "Kitchen", x: 100, y: 200), thing(2, "Text", "KITCHEN", x: 100, y: 400),
                      thing(3, "Object", x: 200, y: 300), thing(4, "Lamp", x: 104, y: 204), thing(5, "Cup", x: 250, y: 450),
                      thing(6, "Router", x: 20, y: 500), thing(7, "Door", x: 10, y: 20)]
        let placed = HubCameraNames.place(things, in: area, taken: [CGRect(x: 230, y: 455, width: 120, height: 34)],
                                          pointed: [CGPoint(x: 50, y: 510)], said: ["router"])
        XCTAssertEqual(placed.map(\.name), ["Kitchen", "Lamp", "Cup"], "no repeat, no nameless shape, nothing the assistant already points at, nothing under the top bar")
        for (index, first) in placed.enumerated() {
            for second in placed.dropFirst(index + 1) { XCTAssertFalse(first.box.intersects(second.box), "\(first.name) and \(second.name)") }
            XCTAssertFalse(first.box.intersects(CGRect(x: 230, y: 455, width: 120, height: 34)))
        }
        XCTAssertEqual(HubCameraNames.place((1...20).map { thing($0, "Thing \($0)", x: CGFloat($0 % 4) * 95, y: 100 + CGFloat($0) * 22) }, in: area).count, 6)
    }

    func testStatusCarriesCameraOverlays() throws {
        let data = Data(#"""
        {"sharing":true,"hasFrame":true,"maxAgeMs":5000,"overlay":{"id":"o1","note":"Plug it here","sequence":7,"clear":true,
         "items":[{"mark":3,"style":"arrow","label":"WAN port"},{"x":0.4,"y":0.5,"style":"step","step":2},
                  {"x":0.9,"y":0.9,"width":0.3,"height":0.3,"style":"box"},{"x":0.2,"y":0.2,"style":"sparkle"}]}}
        """#.utf8)
        let status = try JSONDecoder().decode(HubScreenStatus.self, from: data)
        let overlay = try XCTUnwrap(status.overlay)
        XCTAssertEqual(overlay.sequence, 7)
        XCTAssertTrue(overlay.clear)
        XCTAssertEqual(overlay.items.count, 4)
        XCTAssertEqual(overlay.items[3].style, .circle, "An unknown style still draws as a ring")
        XCTAssertEqual(overlay.drawable.map(\.style), [.arrow, .step, .circle], "A box running off the frame is left out")
        XCTAssertNil(try JSONDecoder().decode(HubScreenStatus.self, from: Data(#"{"sharing":true,"hasFrame":true,"maxAgeMs":5000}"#.utf8)).overlay)
    }

    func testTextPathsAndAreasNeedWhatTheyShow() throws {
        let items = try JSONDecoder().decode([HubCameraOverlay.Item].self, from: Data(#"""
        [{"mark":1,"style":"text","text":"Hold 10 s"},{"mark":1,"style":"text"},{"x":0.3,"y":0.3,"style":"path","points":[[0.2,0.2],[0.4,0.4]]},
         {"x":0.3,"y":0.3,"style":"area","points":[[0.2,0.2],[0.4,0.4]]},{"x":0.3,"y":0.3,"style":"path","points":[[0.2,0.2],[1.4,0.4]]},
         {"x":0.3,"y":0.3,"style":"path","points":[[0.2],[0.4,0.4]]},{"x":0.3,"y":0.3,"style":"cross"}]
        """#.utf8))
        XCTAssertEqual(items.map(\.isDrawable), [true, false, true, false, false, false, true])
        XCTAssertEqual(items[2].points, [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.4, y: 0.4)])
        XCTAssertEqual(items[0].text, "Hold 10 s")
    }
}
