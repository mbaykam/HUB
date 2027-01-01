import Foundation
import XCTest
@testable import HubNative

final class HubVisualTests: XCTestCase {
    private func activity(_ seq: Int, _ meta: [String: Any]) throws -> HubChatActivity? {
        try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self, from: JSONSerialization.data(withJSONObject: [
            "type": "tool/result", "seq": seq,
            "data": ["turn": 2, "message": ["content": [["type": "tool-result", "toolCallId": "c1", "isError": false]]], "meta": meta]])).activity
    }

    func testAVisualArrivesWithoutItsBadItems() throws {
        let entry = try XCTUnwrap(activity(9, ["kind": "hub-visual", "type": "sizes", "title": "Cartridges", "unit": "mm", "source": "javascript:x", "items": [
            ["name": "9 mm", "width": 9.93, "height": 29.69, "shape": "cartridge", "part": 19.15], ["name": "No size"], 5]]))
        XCTAssertEqual(entry.visual?.items.map(\.name), ["9 mm"])
        XCTAssertNil(entry.visual?.source)
        XCTAssertNotNil(try activity(9, ["kind": "hub-visual", "type": "hologram", "items": "x"]))
        XCTAssertNil(try activity(9, ["kind": "hub-visual", "type": "hologram", "items": "x"])?.visual)
    }

    func testTheSameTitleReplacesAnEarlierVisual() throws {
        func steps(_ seq: Int, _ title: String, _ name: String) throws -> HubChatActivity {
            try XCTUnwrap(activity(seq, ["kind": "hub-visual", "type": "steps", "title": title, "items": [["name": name]]]))
        }
        let shown = HubVisual.shown([try steps(1, "A", "old"), try steps(2, "B", "other"), try steps(3, "A", "new")])
        XCTAssertEqual(shown.map { $0.items[0].name }, ["new", "other"])
    }

    func testSizesShareOneScaleAndFit() {
        let layout = HubSizeLayout([(10, 30), (5.7, 25), (50, 60)], space: (300, 200), slot: 60)
        XCTAssertEqual(layout.widths[0] / layout.widths[2], 0.2, accuracy: 0.0001)
        XCTAssertEqual(layout.heights[0] / layout.heights[2], 0.5, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(layout.heights.max() ?? 999, 200.001)
        XCTAssertLessThanOrEqual(layout.widths.reduce(0) { $0 + max(60, $1) } + 24, 300.001)
        let many = HubSizeLayout(Array(repeating: (1, 2), count: 9), space: (300, 200), slot: 60)
        XCTAssertGreaterThan(many.scale, 0)
        XCTAssertEqual(HubSizeLayout([(10, 100)], space: (300, 200), slot: 60).ruler(atMost: 90), 20, accuracy: 0.0001)
    }

    func testChartLinesStandOnRoundNumbers() {
        XCTAssertEqual(HubChartScale([3, 47], fromZero: true).marks, [0, 20, 40, 60])
        let high = HubChartScale([1012, 1019], fromZero: false)
        XCTAssertGreaterThan(high.low, 1000)
        XCTAssertEqual(high.place(high.high), 1, accuracy: 0.0001)
        XCTAssertEqual(HubChartScale([-5, 5], fromZero: true).low, -5, accuracy: 0.0001)
        XCTAssertLessThan(HubChartScale([7, 7], fromZero: false).low, 7)
        XCTAssertGreaterThan(HubChartScale([0, 0], fromZero: true).high, 0)
    }

    func testPlacesOpenInBothMapApps() throws {
        let places = [("A", 41.0, 29.0), ("Side street", 41.01, 29.01), ("B", 41.02, 29.02)].map { HubVisual.Item(name: $0.0, lat: $0.1, lon: $0.2) }
        XCTAssertEqual(HubMapLinks.apple(places, route: true, fromHere: false, mode: "walking")?.absoluteString,
                       "https://maps.apple.com/?saddr=41.000000,29.000000&daddr=41.020000,29.020000&dirflg=w")
        let google = try XCTUnwrap(HubMapLinks.google(places, route: true, fromHere: false, mode: "walking")?.absoluteString)
        XCTAssertTrue(google.contains("origin=41.000000,29.000000") && google.contains("waypoints=41.010000,29.010000") && google.contains("travelmode=walking"), google)
        XCTAssertFalse(try XCTUnwrap(HubMapLinks.google(places, route: true, fromHere: true, mode: nil)?.absoluteString).contains("origin"))
        XCTAssertEqual(HubMapLinks.apple([places[0]], route: false, fromHere: false, mode: nil)?.absoluteString, "https://maps.apple.com/?ll=41.000000,29.000000&q=A")
        XCTAssertNil(HubMapLinks.apple([HubVisual.Item(name: "Nowhere")], route: false, fromHere: false, mode: nil))
    }

    func testDaysAndNumbers() {
        XCTAssertEqual(HubVisualDay("2027-01-31T14:30")?.hasTime, true)
        XCTAssertEqual(HubVisualDay("2027-01-31")?.hasTime, false)
        XCTAssertNil(HubVisualDay("2027-02-30"))
        XCTAssertEqual(HubVisual.number(40, unit: "%"), "40%")
        XCTAssertTrue(HubVisual.number(9.93, unit: "mm").hasSuffix(" mm"))
    }
}
