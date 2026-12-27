import XCTest
@testable import HubNative

final class HubBrainWalkTests: XCTestCase {
    private func graph() throws -> HubHomeKnowledge {
        try JSONDecoder().decode(HubHomeKnowledge.self, from: Data("""
        {"nodes":[{"id":"a","title":"Bench","kind":"note"},{"id":"b","title":"Oil","kind":"note"},{"id":"c","title":"A chat","kind":"conversation"},
                  {"id":"d","title":"Shelf","kind":"note"},{"id":"e","title":"Bread","kind":"note"}],
         "edges":[{"source":"c","target":"a"},{"source":"a","target":"b"},{"source":"b","target":"a"},{"source":"a","target":"gone"}],
         "domains":[{"id":"wood","title":"Woodwork","status":"active"},{"id":"finish","title":"Finishes","parentId":"wood","status":"active"}],
         "memberships":[{"nodeId":"a","domainId":"wood"},{"nodeId":"b","domainId":"wood"},{"nodeId":"b","domainId":"finish"}],
         "similarities":[{"source":"e","target":"a","score":0.4},{"source":"a","target":"d","score":0.9},{"source":"a","target":"b","score":0.95}]}
        """.utf8))
    }

    func testConnectedOnesComeWithTheirReasonAndOnlyOnce() throws {
        let graph = try graph(), near = graph.neighbors(of: "a")
        XCTAssertEqual(near.map(\.id), ["b", "c", "d", "e"], "linked notes, chats, then similar ones, best first")
        XCTAssertEqual(near.map(\.why), [.linked, .linked, .similar, .similar])
        XCTAssertEqual(near.map(\.isChat), [false, true, false, false])
        XCTAssertEqual(graph.neighbors(of: "a", limit: 2).count, 2)
        XCTAssertEqual(graph.neighbors(of: "hub:wood").map(\.id), ["a", "b"], "a domain holds what its subdomains hold")
        XCTAssertEqual(graph.domain(of: "b")?.title, "Finishes")
        XCTAssertEqual(graph.domain(of: "a")?.title, "Woodwork")
        XCTAssertNil(graph.domain(of: "e"))
        XCTAssertEqual(graph.listed(["d", "gone"]).map(\.title), ["Shelf"])
    }

    func testWalkingLeadsOnAndBack() throws {
        let nodes = try graph().nodes
        var walk = HubBrainWalk()
        XCTAssertTrue(walk.isIdle)
        walk.show([nodes[0], nodes[3]])
        XCTAssertNil(walk.focus, "first all found ones together")
        XCTAssertTrue(walk.amongFound)
        walk.turn(to: "d")
        XCTAssertEqual(walk.place, 1)
        walk.turn(to: "e")
        XCTAssertEqual(walk.focus, "d", "only between found ones")
        walk.step(to: "a")
        XCTAssertFalse(walk.amongFound, "walked on, although it was found too")
        walk.step(to: "b"); walk.step(to: "a")
        XCTAssertEqual(walk.trail, ["d"], "going where they came from is going back")
        walk.back()
        XCTAssertEqual(walk.focus, "d")
        XCTAssertTrue(walk.amongFound)
        walk.back()
        XCTAssertTrue(walk.isIdle)
        walk.step(to: "b")
        XCTAssertEqual(walk.trail, [], "a tap on the graph starts a walk")
        walk.back()
        XCTAssertTrue(walk.isIdle)
    }

    func testAnExcerptShowsTheWordsThatWereSearched() {
        let note = "---\ntags: x\n---\n# Bench\n\n- **Top** of [[beech|beech wood]], see [plan](https://example.com)\n\nSource: abc\n" + String(repeating: "Plain filler words here. ", count: 20) + "Finished with Hardwax oil twice. " + String(repeating: "More words. ", count: 20)
        XCTAssertTrue(HubBrainExcerpt.text(note).hasPrefix("Bench · Top of beech wood, see plan · Plain filler"))
        let found = HubBrainExcerpt.text(note, around: "hardwax finish")
        XCTAssertTrue(found.contains("Hardwax oil"), found)
        XCTAssertTrue(found.hasPrefix("…") && found.hasSuffix("…"))
        XCTAssertLessThanOrEqual(found.count, 172)
        XCTAssertEqual(HubBrainExcerpt.text("Short."), "Short.")
        XCTAssertEqual(HubBrainExcerpt.text("It is quiet now.\n\n## Next time\n\n- Write it down\n- Take a picture"), "It is quiet now. Next time · Write it down · Take a picture")
        XCTAssertEqual(HubBrainExcerpt.body("---\ntags: x\n---\n\n# Bench\n\nMade of beech.\n\n## Bench", title: "Bench"), "Made of beech.\n\n## Bench")
        XCTAssertEqual(HubBrainExcerpt.body("# Other\n\nText", title: "Bench"), "# Other\n\nText")
        XCTAssertEqual(HubBrainExcerpt.text("# Bench\n\nMade of beech.", title: "Bench"), "Made of beech.")
        XCTAssertTrue(HubBrainExcerpt.text(String(repeating: "abc ", count: 90) + "Çınar dalı", around: "cinar").contains("Çınar"))
    }
}
