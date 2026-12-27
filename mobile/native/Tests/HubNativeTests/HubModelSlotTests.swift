import XCTest
@testable import HubNative

final class HubModelSlotTests: XCTestCase {
    func testPickerKnowsWhenTheChatIsUnlocked() throws {
        let json = #"{"revision":3,"currentId":"b","selectedId":"b","pending":false,"canSelect":true,"mainId":"a","voiceId":"v","unrestrictedId":"b","characters":[]}"#
        let picker = try JSONDecoder().decode(HubChatCharacterPicker.self, from: Data(json.utf8))
        XCTAssertTrue(picker.unlocked)
        XCTAssertEqual(picker.mainId, "a")
    }

    func testAnEarlierHubStillOffersItsThreeModes() throws {
        func picker(_ selected: String) throws -> HubChatCharacterPicker {
            let json = #"{"revision":3,"selectedId":"\#(selected)","pending":false,"canSelect":true,"mainId":"a","voiceId":"v","unrestrictedId":"b","characters":[]}"#
            return try JSONDecoder().decode(HubChatCharacterPicker.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try picker("a").choices.map(\.title), ["Smart", "Fast", "Unrestricted"])
        XCTAssertEqual(try picker("a").current?.title, "Smart")
        XCTAssertEqual(try picker("v").current?.title, "Fast")
        XCTAssertEqual(try picker("b").current?.title, "Unrestricted")
        XCTAssertEqual(try picker("a").retry?.id, "b")
        XCTAssertNil(try picker("b").retry)
    }

    func testAChatOffersTheUsersOwnModes() throws {
        let json = #"{"revision":3,"selectedId":"s","currentId":"v","pending":true,"canSelect":true,"mainId":"a","voiceId":"v","unrestrictedId":"r","defaultId":"s","characters":[],"modes":[{"id":"s","title":"Study","icon":"book","unrestricted":false,"made":true},{"id":"a","title":"Everyday","icon":"sparkles","unrestricted":false,"made":false},{"id":"v","title":"Talk","icon":"bolt","unrestricted":false,"made":true},{"id":"r","title":"Raw","icon":"flame","unrestricted":true,"made":true}]}"#
        let picker = try JSONDecoder().decode(HubChatCharacterPicker.self, from: Data(json.utf8))
        XCTAssertEqual(picker.choices.map(\.title), ["Study", "Everyday", "Talk", "Raw"])
        XCTAssertEqual(picker.current?.title, "Talk", "The one answering now")
        XCTAssertEqual(picker.retry?.title, "Raw")
        func siri(_ extra: String) throws -> HubMode? {
            picker.mode(for: try JSONDecoder().decode(HubSiriRoute.self, from: Data(#"{"kind":"ask","request":"x","depth":"quick","by":"model"\#(extra)}"#.utf8)))
        }
        XCTAssertEqual(try siri(#","modeId":"s""#)?.title, "Study")
        XCTAssertEqual(try siri(#","mode":"smart""#)?.title, "Everyday")
        XCTAssertNil(try siri(""))
    }

    func testTheModelForThePCCanBeChosenAndGivenBack() throws {
        let json = #"{"revision":3,"mainId":"a","voiceId":"a","characters":[],"computer":{"route":{"provider":"sample","model":"quick","reasoningEffort":"low"},"chosen":true}}"#
        let settings = try JSONDecoder().decode(HubCharacterSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.computer?.route.model, "quick")
        XCTAssertEqual(settings.computer?.chosen, true)
        let chosen = HubModeChange.computer(.init(provider: "sample", model: "quick")).command
        XCTAssertEqual(chosen["action"] as? String, "computer-model")
        XCTAssertEqual((chosen["route"] as? [String: Any])?["model"] as? String, "quick")
        XCTAssertTrue(HubModeChange.computer(nil).command["route"] is NSNull)
    }

    func testModeNamesAreShortAndDifferent() {
        let modes = [HubMode(id: "a", title: "Smart", icon: "sparkles"), HubMode(id: "s", title: "Study", icon: "book")]
        XCTAssertTrue(HubMode.canName("Cooking", id: nil, in: modes))
        XCTAssertTrue(HubMode.canName("study", id: "s", in: modes), "Its own name")
        XCTAssertFalse(HubMode.canName(" STUDY ", id: nil, in: modes))
        XCTAssertFalse(HubMode.canName("  ", id: nil, in: modes))
        XCTAssertFalse(HubMode.canName(String(repeating: "a", count: 41), id: nil, in: modes))
        XCTAssertEqual(Set(HubMode.icons).count, HubMode.icons.count)
    }

    func testOlderHostsWithoutSlotsStillDecode() throws {
        let json = #"{"revision":1,"selectedId":"a","pending":false,"canSelect":true,"characters":[]}"#
        let picker = try JSONDecoder().decode(HubChatCharacterPicker.self, from: Data(json.utf8))
        XCTAssertNil(picker.unrestrictedId)
        XCTAssertFalse(picker.unlocked)
    }

    func testRefusalsAreRecognisedInEnglishAndTurkish() {
        XCTAssertTrue(HubChatCharacterPicker.looksLikeRefusal("I'm sorry, but I can't help with that request."))
        XCTAssertTrue(HubChatCharacterPicker.looksLikeRefusal("Maalesef bu konuda yardımcı olamam."))
        XCTAssertFalse(HubChatCharacterPicker.looksLikeRefusal("Here are three noodle stand layouts to compare."))
    }
    func testAChatListsOnlyItsOwnHelpersNewestFirst() throws {
        let json = #"{"byId":{"h1":{"title":"Compare cookers","running":false,"completed":true,"failed":false,"stopped":false,"origin":"subagent","updatedAt":10,"parentId":"chat-a"},"h2":{"title":"Find permits","running":true,"completed":false,"failed":false,"stopped":false,"origin":"subagent","updatedAt":20,"parentId":"chat-a"},"h3":{"title":"Other","running":true,"completed":false,"failed":false,"stopped":false,"origin":"subagent","updatedAt":30,"parentId":"chat-b"},"chat-a":{"running":false,"completed":false,"failed":false,"stopped":false,"updatedAt":5}},"at":40}"#
        let work = try JSONDecoder().decode(HubHomeWork.self, from: Data(json.utf8))
        let helpers = work.helpers(of: "chat-a")
        XCTAssertEqual(helpers.map(\.id), ["h2", "h1"])
        XCTAssertEqual(helpers.map(\.state), [.running, .done])
    }

    func testTheModelPageKeepsTheLongestReplyAndRefusesImpossibleNumbers() throws {
        let json = #"{"provider":"sample","id":"sample-large","name":"Sample Large","maxTokens":4000,"input":["text"],"tools":true,"reasoning":true,"enabled":true}"#
        let model = try JSONDecoder().decode(HubModelCatalog.Model.self, from: Data(json.utf8))
        let route = try XCTUnwrap(model.route(effort: "high", longestReply: " 2000 ", temperature: "0,7"))
        XCTAssertEqual(route, .init(provider: "sample", model: "sample-large", reasoningEffort: "high", temperature: 0.7, maxTokens: 2000))
        let plain = try XCTUnwrap(model.route(effort: "", longestReply: "", temperature: ""))
        XCTAssertNil(plain.maxTokens)
        XCTAssertNil(plain.reasoningEffort)
        XCTAssertNil(model.route(effort: "", longestReply: "4001", temperature: ""))
        XCTAssertNil(model.route(effort: "", longestReply: "many", temperature: ""))
        XCTAssertNil(model.route(effort: "", longestReply: "", temperature: "3"))
    }

    func testHelperWorkDecodes() throws {
        let json = #"{"sessionId":"h1","title":"Compare cookers","brief":"Compare three cookers","running":false,"outcome":"done","entries":[{"kind":"step","title":"web_search","detail":"pasta cooker","failed":true,"at":1},{"kind":"text","text":"Pick the 4-basket one.","at":2}]}"#
        let work = try JSONDecoder().decode(HubHelperWork.self, from: Data(json.utf8))
        XCTAssertEqual(work.entries.count, 2)
        XCTAssertEqual(work.entries.first?.failed, true)
    }
}