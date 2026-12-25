import Foundation
import XCTest
@testable import HubNative

final class HubBuildsTests: XCTestCase {
    private func build(current: Int = 2) throws -> HubBuild {
        let json = """
        {"id":"b","title":"Radio box","request":"A box","sessionId":null,"createdAt":1,"updatedAt":2,"current":\(current),"size":[64,44,34],"parts":2,
         "status":{"state":"ready","text":"","tries":0},
         "versions":[{"n":1,"title":"First version","reason":"","createdAt":1000},{"n":2,"title":"Wider","reason":"","createdAt":2000},{"n":4,"title":"Rounder","reason":"","createdAt":3000}],
         "report":{"parts":[
            {"name":"Box","color":"#8FB3FF","made":"print","material":"","explode":[0,0,0],"size":[64,44,32],"low":[-32,-22,0],"volume":21,"pieces":1,"wall":2},
            {"name":"Lid","color":"#FFB38F","made":"print","material":"","explode":[0,0,25],"size":[64,44,6],"low":[-32,-22,28],"volume":7,"pieces":1,"wall":null}],
          "size":[64,44,34],"sizes":[{"name":"Inside width","value":60,"default":60,"min":20,"max":200,"step":0.5,"note":"What it must hold"}],
          "measures":[{"label":"Outside width","value":64,"wanted":64,"ok":true}],"problems":[],"warnings":[],"pairs":1,"steps":["Push the lid in."],
          "buy":[{"name":"M3 screw","count":4,"note":""}],"guesses":[],"cut":[],"files":[],"triangles":100,"printed":"","buildSeconds":1,"seconds":2}}
        """
        return try JSONDecoder().decode(HubBuild.self, from: Data(json.utf8))
    }

    func testReadsWhatTheHostSendsAndFindsUndoAndRedo() throws {
        let value = try build()
        XCTAssertEqual(value.report?.parts.map(\.name), ["Box", "Lid"])
        XCTAssertEqual(value.undoVersion, 1)
        XCTAssertEqual(value.redoVersion, 4, "numbers of removed versions are skipped")
        XCTAssertNil(try build(current: 1).undoVersion)
        XCTAssertNil(try build(current: 4).redoVersion)
    }

    func testSlidersStayOnTheirStepsAndInsideTheirLimits() throws {
        let size = try XCTUnwrap(build().report?.sizes.first)
        XCTAssertEqual(size.snapped(61.2), 61)
        XCTAssertEqual(size.snapped(61.3), 61.5)
        XCTAssertEqual(size.snapped(500), 200)
        XCTAssertEqual(size.snapped(-3), 20)
    }

    func testTakingApartMovesPartsUpInTheViewer() {
        XCTAssertEqual(HubBuildSpace.offset([0, 0, 25], amount: 1), [0, 0.025, 0])
        XCTAssertEqual(HubBuildSpace.offset([10, 20, 0], amount: 0.5), [0.005, 0, -0.01])
        XCTAssertEqual(HubBuildSpace.offset([1], amount: 1), [0, 0, 0])
    }

    func testBoundsAndTheirBoxInTheViewer() throws {
        let bounds = try XCTUnwrap(HubBuildSpace.bounds(XCTUnwrap(build().report).parts))
        XCTAssertEqual(bounds.low, [-32, -22, 0])
        XCTAssertEqual(bounds.size, [64, 44, 34])
        let box = try XCTUnwrap(HubBuildSpace.box(low: bounds.low, size: bounds.size))
        XCTAssertEqual(box.min, [-0.032, 0, -0.022])
        XCTAssertEqual(box.max, [0.032, 0.034, 0.022])
        XCTAssertNil(HubBuildSpace.bounds([]))
        // Taken apart it is taller, so the camera stands farther away; a narrow view needs more.
        let whole = HubBuildSpace.distance(size: [0.09, 0.034, 0.054], angle: 32, aspect: 1.1, room: 1.1)
        XCTAssertGreaterThan(HubBuildSpace.distance(size: [0.09, 0.074, 0.054], angle: 32, aspect: 1.1, room: 1.1), whole)
        XCTAssertGreaterThan(HubBuildSpace.distance(size: [0.09, 0.034, 0.054], angle: 32, aspect: 0.6, room: 1.1), whole)
    }

    func testTexts() {
        XCTAssertEqual(HubBuildText.size([64, 44.5, 34.126]), "64 × 44.5 × 34.13 mm")
        XCTAssertEqual(HubBuildText.size([]), "")
        XCTAssertEqual(HubBuildText.request(" A hook ", knownSize: "the shelf is 18 mm", photos: 1), "A hook\nUse the picture as the source for the shape.\nKnown size: the shelf is 18 mm")
        XCTAssertEqual(HubBuildText.change("make it rounder ", part: "Lid"), "About the part \"Lid\": make it rounder")
        XCTAssertEqual(HubBuildText.change("wider", part: nil), "wider")
    }

    func testFailuresShowHubsWordsButNoCodes() {
        XCTAssertEqual(HubBuildFailure(answer: Data(#"{"error":"Say what to build."}"#.utf8)).message, "Say what to build.")
        XCTAssertEqual(HubBuildFailure(answer: Data(#"{"error":"unknown-action"}"#.utf8)).message, "HUB could not do this right now. Try again.")
        XCTAssertEqual(HubBuildFailure(answer: Data()).message, "HUB could not do this right now. Try again.")
    }
}
