import XCTest
@testable import HubNative

final class HubToolListTests: XCTestCase {
    private func catalog() throws -> HubToolCatalog {
        func tool(_ name: String, _ text: String, host: Bool = true) -> String {
            #"{"name":"\#(name)","description":"\#(text)","hostRegistered":\#(host),"contexts":0,"characterContexts":[]}"#
        }
        let tools = [tool("web_search", "Searches the web. Returns links."), tool("planner", "Reads and changes to-dos."),
                     tool("hub_find_chat", "Finds a chat."), tool("browser_open", "Opens a page."),
                     tool("mcp__hub_memory__search", "Old."), tool("gone", "Not here.", host: false)]
        let json = #"{"tools":[\#(tools.joined(separator: ","))],"characters":[],"meaning":""}"#
        return try JSONDecoder().decode(HubToolCatalog.self, from: Data(json.utf8))
    }

    func testToolsAreGroupedWithPlainNames() throws {
        let list = HubToolList(try catalog())
        XCTAssertEqual(list.sections.map(\.area), [.web, .plans, .chats])
        XCTAssertEqual(list.sections.first?.tools.map(\.title), ["Browser open", "Web search"])
        XCTAssertEqual(list.sections.last?.tools.first?.title, "Find chat")
        XCTAssertEqual(list.count, 4)
    }

    func testTheSummaryIsOneSentenceAndSearchLooksInTheText() throws {
        let list = HubToolList(try catalog(), search: "links")
        XCTAssertEqual(list.sections.flatMap(\.tools).map(\.name), ["web_search"])
        XCTAssertEqual(list.sections.first?.tools.first?.summary, "Searches the web.")
        XCTAssertTrue(HubToolList(try catalog(), search: "zebra").sections.isEmpty)
    }
}