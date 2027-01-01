import XCTest
@testable import HubNative

final class HubSkillLibraryTests: XCTestCase {
    private func catalog(_ skills: String) throws -> HubKnowledgeSkillCatalog {
        try JSONDecoder().decode(HubKnowledgeSkillCatalog.self, from: Data(#"{"skills":[\#(skills)],"issues":[]}"#.utf8))
    }

    private func skill(_ name: String, _ title: String, _ more: String = "") -> String {
        #"{"id":"\#(name)","name":"\#(name)","title":"\#(title)","description":"Use when the user plans","requiredTools":[],"hash":"\#(String(repeating: "a", count: 64))"\#(more)}"#
    }

    func testSkillsStandInTheirGroupsAndAreFoundByAnyWord() throws {
        let value = try catalog([
            skill("tiles", "Tile layout", #","group":"learned","enabled":false"#), skill("bread", "bread day", #","group":"yours","enabled":true"#),
            skill("trip", "Trip plan", #","group":"yours","enabled":true,"summary":"Plans a trip day by day.""#),
            skill("learn", "Learn", #","group":"default","enabled":true,"original":true,"icon":"graduationcap""#),
            skill("canvas-design", "Canvas design", #","group":"default","enabled":true,"original":false"#),
        ].joined(separator: ","))
        let library = HubSkillLibrary(value)
        XCTAssertTrue(library.hasSwitches)
        XCTAssertEqual(library.sections.map(\.group), [.builtin, .yours, .learned])
        XCTAssertEqual(library.sections.map { $0.skills.map(\.name) }, [["learn", "canvas-design"], ["bread", "trip"], ["tiles"]])
        XCTAssertFalse(library.sections[2].skills[0].isOn)
        XCTAssertEqual(HubSkillLibrary(value, search: " day  TRIP ").sections.flatMap(\.skills).map(\.name), ["trip"])
        XCTAssertTrue(HubSkillLibrary(value, search: "zeppelin").isEmpty)
        XCTAssertEqual(value.skills[2].line, "Plans a trip day by day.")
        XCTAssertEqual(value.skills[0].line, "When the user plans")
    }

    func testAnOlderHUBShowsItsSkillsWithoutSwitches() throws {
        let library = HubSkillLibrary(try catalog(skill("trip", "") + "," + skill("other", "Other", #","group":"something-new""#)))
        XCTAssertFalse(library.hasSwitches)
        XCTAssertEqual(library.sections.map(\.group), [.saved])
        XCTAssertEqual(library.sections[0].skills.map(\.shownTitle), ["Other", "trip"])
        XCTAssertTrue(library.sections[0].skills.allSatisfy(\.isOn))
    }

    func testAShortNameKeepsTurkishLettersReadable() {
        XCTAssertEqual(HubKnowledgeSkillDraft.slug("Işık ve gölge: Çizim!"), "isik-ve-golge-cizim")
        XCTAssertEqual(HubKnowledgeSkillDraft.slug("  Trip   plan "), "trip-plan")
    }

    func testASkillSaysWhyItCannotBeSaved() throws {
        var draft = HubKnowledgeSkillDraft()
        XCTAssertEqual(draft.problem, .noTitle)
        draft.title = "Bread day"
        draft.name = "bread-day"
        XCTAssertEqual(draft.problem, .noWhen)
        // HUB takes 2,000 characters here, with line breaks.
        draft.description = String(repeating: "When I bake\n", count: 166) + "12345678"
        XCTAssertEqual(draft.description.utf16.count, 2_000)
        XCTAssertEqual(draft.problem, .noContent)
        draft.content = "Start in the morning."
        XCTAssertTrue(draft.isValid)
        draft.description += "ab"
        XCTAssertEqual(draft.problem, .longWhen(2))
        XCTAssertEqual(draft.problem?.words, "“When to use it” is 2 characters too long. It can have 2,000.")
        draft.description = "When I bake"
        draft.content = String(repeating: "a", count: 30_001)
        XCTAssertEqual(draft.problem, .longContent(1))
        draft.content = "Start"
        draft.summary = String(repeating: "a", count: 201)
        XCTAssertEqual(draft.problem, .longSummary(1))
        draft.summary = ""
        draft.name = ""
        XCTAssertEqual(draft.problem, .shortName)
        draft.name = "bread-day"
        draft.requiredTools = ["web search"]
        XCTAssertEqual(draft.problem, .tools)
    }

    func testARefusalFromHUBIsSaidInWords() {
        func reason(_ detail: String) -> String {
            HubSkillFailure(answer: (try? JSONSerialization.data(withJSONObject: ["error": "skill-operation-failed", "detail": detail])) ?? Data()).reason
        }
        XCTAssertTrue(reason("Skill changed; read its current version before saving").contains("changed somewhere else"))
        XCTAssertTrue(reason("Do not save credentials in a skill").contains("password"))
        XCTAssertTrue(reason("This skill is over 40 KB with its description. Make the instructions shorter").hasSuffix("Make the instructions shorter"))
        XCTAssertFalse(HubSkillFailure(answer: Data()).reason.isEmpty)
    }

    private func result(_ meta: [String: Any], failed: Bool = false) throws -> HubChatActivity? {
        var data: [String: Any] = ["turn": 2, "message": ["content": [["type": "tool-result", "toolCallId": "c1", "isError": failed]]], "meta": meta]
        if failed { data["error"] = ["name": "ToolError", "code": "TOOL_ERROR"] }
        return try JSONDecoder().decode(HubChatStreamFrame.Entry.Event.self,
                                        from: JSONSerialization.data(withJSONObject: ["type": "tool/result", "seq": 9, "data": data])).activity
    }

    func testALoadedSkillMarksItsReply() throws {
        let used = try XCTUnwrap(try result(["kind": "hub-skill", "name": "learn", "title": "Learn"]))
        XCTAssertEqual(used.skill, HubUsedSkill(name: "learn", title: "Learn"))
        XCTAssertNil(try result(["kind": "hub-skill", "name": "learn", "title": "Learn"], failed: true)?.skill)
        XCTAssertNil(try result(["kind": "hub-skill", "name": "../x", "title": "X"])?.skill)
        XCTAssertNil(try result(["kind": "hub-skill"])?.skill)
        // Loaded twice in a turn, it is still one skill; a kept chat keeps it.
        XCTAssertEqual(HubUsedSkill.used(in: [used, used]).map(\.name), ["learn"])
        XCTAssertEqual(try JSONDecoder().decode(HubChatActivity.self, from: JSONEncoder().encode(used)).skill, used.skill)
        let before = Data(#"{"sequence":1,"title":"Tool result","turn":1,"failed":false}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(HubChatActivity.self, from: before).skill)
    }
}
