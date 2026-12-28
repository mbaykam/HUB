import Foundation
import XCTest
@testable import HubNative

final class HubThreadsTests: XCTestCase {
    private func project(_ id: String, _ name: String, parent: String? = nil, sessions: [String] = [], thread: String? = nil,
                         pinned: Bool? = nil, archived: Bool? = nil) -> HubProject {
        var value = HubProject(id: id, name: name, folder: "", instructions: "", sessionIds: sessions, note: "",
                               parentId: parent, threadSessionId: thread)
        value.pinned = pinned
        value.archived = archived
        return value
    }

    private func shelf() -> HubThreadShelf {
        HubThreadShelf(threads: [
            HubThread(sessionId: "main", title: "Main", updatedAt: 1),
            HubThread(sessionId: "soup", title: "Lentil soup", updatedAt: 40),
            HubThread(sessionId: "drill", title: "Drill bit", updatedAt: 20, pinned: true),
            HubThread(sessionId: "old", title: "Old bike", updatedAt: 60, archived: true),
            HubThread(sessionId: "outline", title: "Outline", updatedAt: 30, projectId: "thesis", unread: true),
            HubThread(sessionId: "survey", title: "Survey", updatedAt: 50, projectId: "chapter", state: .working),
            HubThread(sessionId: "lost", title: "From a removed project", updatedAt: 10, projectId: "gone"),
        ], projects: [
            project("move", "Home move"), project("thesis", "Thesis", pinned: true), project("chapter", "Chapter 2", parent: "thesis"),
            project("away", "Balcony", archived: true),
        ], mainID: "main")
    }

    func testQuickChatsAreNewestFirstWithPinnedOnesOnTop() {
        let shelf = self.shelf()
        XCTAssertEqual(shelf.main?.sessionId, "main")
        // A chat of a project that is gone is not lost.
        XCTAssertEqual(shelf.quickChats().map(\.sessionId), ["drill", "soup", "lost"])
        XCTAssertEqual(shelf.quickChats(archived: true).map(\.sessionId), ["old"])
        XCTAssertEqual(shelf.archivedProjects.map(\.id), ["away"])
    }

    func testProjectsKeepTheirOrderAndTellAboutTheirThreads() {
        let shelf = self.shelf()
        XCTAssertEqual(shelf.topProjects.map(\.id), ["thesis", "move"])
        XCTAssertEqual(shelf.inner(of: "thesis").map(\.id), ["chapter"])
        XCTAssertEqual(shelf.threads(in: "thesis").map(\.sessionId), ["outline"])
        // The project inside counts too.
        XCTAssertEqual(shelf.summary(of: "thesis").state, .working)
        XCTAssertEqual(shelf.summary(of: "thesis").unread, 1)
        XCTAssertEqual(shelf.summary(of: "move").state, .idle)
        XCTAssertEqual(shelf.places.map(\.name), ["Thesis", "Chapter 2 · Thesis", "Home move"])
    }

    func testAllChatsNameEveryPlaceNewestFirst() {
        let shelf = self.shelf()
        XCTAssertEqual(shelf.allChats.map(\.sessionId), ["survey", "soup", "outline", "drill", "lost"], "Neither Main nor what is archived")
        XCTAssertEqual(shelf.latest(in: "thesis")?.sessionId, "survey", "The project inside counts too")
        XCTAssertNil(shelf.latest(in: "move"))
    }

    func testProjectsInsideEachOtherDoNotHang() {
        let shelf = HubThreadShelf(threads: [], projects: [project("a", "A", parent: "b"), project("b", "B", parent: "a"), project("c", "C")], mainID: nil)
        XCTAssertEqual(shelf.places.map(\.name), ["C"])
        XCTAssertEqual(shelf.summary(of: "a").unread, 0)
    }

    func testSearchFindsNamesAnywhereAndAddsWhatHubFound() {
        let shelf = self.shelf()
        XCTAssertEqual(shelf.search("BIKE").threads.map(\.sessionId), ["old"])
        XCTAssertEqual(shelf.search("chapter").projects.map(\.id), ["chapter"])
        let found = [HubThread(sessionId: "old", title: "Old bike", updatedAt: 60), HubThread(sessionId: "soup", title: "Lentil soup", updatedAt: 40, snippet: "fix the bike first")]
        XCTAssertEqual(shelf.search("bike", found: found).threads.map(\.sessionId), ["old", "soup"])
        XCTAssertTrue(shelf.search("  ").threads.isEmpty)
        let words = "At the end add the rest of the salt, stir well and squeeze a lemon over it."
        let cut = HubSearchMatch.excerpt(words, query: "LEMON")
        XCTAssertEqual(cut.first { $0.hit }?.text, "lemon")
        XCTAssertTrue(cut[0].text.hasPrefix("…"), "It starts just before the word that was found")
        XCTAssertLessThan(cut[0].text.count, 30)
        XCTAssertEqual(HubSearchMatch.pieces("Kısa Çalışma", query: "calisma kisa").filter(\.hit).map(\.text), ["Kısa", "Çalışma"])
        XCTAssertTrue(HubSearchMatch.finds("cinar", in: "Çınar dalı.txt") && HubSearchMatch.finds("DALI", in: "Çınar dalı.txt"))
        XCTAssertFalse(HubSearchMatch.finds(" ", in: "Anything") || HubSearchMatch.finds("oak", in: "Çınar"))
        XCTAssertEqual(HubSearchMatch.excerpt("Nothing here", query: "x"), [HubSearchMatch.Piece(text: "Nothing here", hit: false)])
        let turkish = HubThreadShelf(threads: [HubThread(sessionId: "a", title: "Çalışma ISLAKLIĞI", updatedAt: 1)], projects: [], mainID: nil)
        XCTAssertEqual(turkish.search("calisma").threads.count, 1)
    }

    func testAChangeShowsAtOnce() {
        let threads = shelf().threads
        XCTAssertEqual(HubThreadChange.archive("soup", true).applied(to: threads).first { $0.id == "soup" }?.archived, true)
        XCTAssertNil(HubThreadChange.move("outline", nil).applied(to: threads).first { $0.id == "outline" }?.projectId)
        XCTAssertEqual(HubThreadChange.stop("survey").applied(to: threads), threads)
        XCTAssertTrue(HubThreadChange.move("outline", nil).command["projectId"] is NSNull)
    }

    func testAnAnswerWithUnknownOrBrokenRowsStillShows() throws {
        let json = #"""
        {"revision":4,"partial":true,"threads":[
         {"sessionId":"a","title":"One","updatedAt":5,"state":"waiting","unread":true,"pinned":false,"archived":false,"line":"Yes","lineRole":"user"},
         {"sessionId":"b","title":"Two","updatedAt":4,"state":"dreaming"},
         {"title":"No id"},
         {"sessionId":"a","title":"Twice","updatedAt":1}]}
        """#
        let list = try JSONDecoder().decode(HubThreadList.self, from: Data(json.utf8))
        XCTAssertEqual(list.threads.map(\.sessionId), ["a", "b"])
        XCTAssertEqual(list.threads.map(\.state), [.waiting, .idle])
        XCTAssertTrue(list.partial)
    }

    func testAnOlderHubStillGivesOneList() {
        let snapshot = HubProjectsSnapshot(revision: 1, projects: [project("thesis", "Thesis", sessions: ["plan"], thread: "outline")],
                                           main: HubMainChannel(threadSessionId: "main"))
        func chat(_ id: String) -> HubConversationChoice { HubConversationChoice(sessionId: id, title: id, updatedAt: 1) }
        let titles = Dictionary(uniqueKeysWithValues: ["plan", "outline", "main", "away", "unlisted"].map { ($0, chat($0)) })
        let rows = HubThreadShelf.older(recent: [chat("soup"), chat("plan")], titles: titles, snapshot: snapshot, pinned: ["soup"], archived: ["away"], work: nil)
        XCTAssertEqual(Set(rows.map(\.sessionId)), ["soup", "plan", "outline", "main", "away"])
        XCTAssertEqual(Set(rows.filter { $0.projectId == "thesis" }.map(\.sessionId)), ["plan", "outline"])
        XCTAssertEqual(rows.filter(\.pinned).map(\.sessionId), ["soup"])
        XCTAssertEqual(rows.filter(\.archived).map(\.sessionId), ["away"])
    }

    func testAnUnusedChatIsOpenedAgainUntilItIsUsed() throws {
        let name = "hub-threads-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let chats = HubUnusedChats(defaults: defaults)
        let first = chats.open(in: nil), thread = chats.open(in: "thesis")
        XCTAssertNotEqual(first, thread)
        XCTAssertEqual(chats.open(in: nil), first)
        // Also after the app started again.
        let later = HubUnusedChats(defaults: defaults)
        XCTAssertEqual(later.open(in: nil), first)
        XCTAssertEqual(later.projectID(of: thread), "thesis")
        later.used(first)
        XCTAssertFalse(later.isUnused(first))
        XCTAssertNotEqual(later.open(in: nil), first)
        XCTAssertEqual(later.open(in: "thesis"), thread)
        // One that starts with words in it leaves the waiting one alone.
        let written = later.open(in: "thesis", fresh: true)
        XCTAssertNotEqual(written, thread)
        XCTAssertEqual(later.projectID(of: written), "thesis")
        XCTAssertEqual(later.open(in: "thesis"), thread)
    }
}
