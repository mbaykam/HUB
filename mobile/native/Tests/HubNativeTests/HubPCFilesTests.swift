import Foundation
import XCTest
@testable import HubNative

final class HubPCFilesTests: XCTestCase {
    func testAFileGoesOnWhereItStoppedAfterALostConnection() async throws {
        let data = Data((0..<1_300_000).map { UInt8(truncatingIfNeeded: $0) })
        var there = Data(), calls = 0, steps: [HubPCStep] = []
        var mover = HubPCMover(pause: 1)
        let name = try await mover.upload(total: data.count, read: { data.subdata(in: $0..<($0 + $1)) }, post: { offset, bytes in
            calls += 1
            // The PC took this part, but its answer was lost on the way.
            if calls == 2 { there.append(bytes); throw URLError(.networkConnectionLost) }
            if offset == there.count { there.append(bytes) }
            return .init(received: there.count, done: there.count == data.count, name: there.count == data.count ? "Film (2).mov" : nil)
        }, step: { steps.append($0) })
        XCTAssertEqual(name, "Film (2).mov")
        XCTAssertEqual(there, data)
        XCTAssertTrue(steps.contains(.waiting))
        XCTAssertEqual(steps.last, .moving(1))
    }

    func testADownloadArrivesWholeAndARefusalStopsAtOnce() async throws {
        let data = Data("a list for the weekend".utf8)
        var here = Data(), calls = 0
        var mover = HubPCMover(pause: 1)
        try await mover.download(total: data.count, fetch: { offset in
            calls += 1
            if calls == 2 { throw HubAttachmentError.unavailable }
            return data.subdata(in: offset..<min(offset + 9, data.count))
        }, write: { here.append($0) }, step: { _ in })
        XCTAssertEqual(here, data)

        calls = 0
        var refused = HubPCMover(pause: 1)
        do {
            try await refused.download(total: 5, fetch: { _ in calls += 1; throw HubPCFailure(answer: Data(#"{"error":"This file changed on the PC. Open it again."}"#.utf8)) },
                                       write: { _ in }, step: { _ in })
            XCTFail("Should have stopped")
        } catch let error as HubPCFailure { XCTAssertEqual(error.message, "This file changed on the PC. Open it again.") }
        XCTAssertEqual(calls, 1)
    }

    func testItGivesUpWhenThePCStaysAway() async {
        var mover = HubPCMover(pause: 1), calls = 0
        do {
            _ = try await mover.upload(total: 3, read: { _, _ in Data([1, 2, 3]) }, post: { _, _ in calls += 1; throw URLError(.timedOut) }, step: { _ in })
            XCTFail("Should have stopped")
        } catch { XCTAssertEqual(error as? HubAttachmentError, .unavailable) }
        XCTAssertEqual(calls, 12)
    }

    func testNamesWindowsAccepts() {
        XCTAssertEqual(HubConversationAPI.windowsName("Trip 10:30?.jpg"), "Trip 10-30-.jpg")
        XCTAssertEqual(HubConversationAPI.windowsName(".hidden. "), "hidden")
        XCTAssertEqual(HubConversationAPI.windowsName("..."), "File from iPhone")
        let long = HubConversationAPI.windowsName(String(repeating: "a", count: 300) + ".mov")
        XCTAssertTrue(long.hasSuffix(".mov") && long.count <= 180)
    }

    func testTheFirstPageOfThePC() throws {
        let value = try JSONDecoder().decode(HubPCOverview.self, from: Data(#"""
        {"home":"C:\\Users\\a","places":[{"name":"Desktop","path":"C:\\Users\\a\\Desktop"},{"name":"Downloads","path":"C:\\Users\\a\\Downloads"}],
         "recent":[{"name":"x.pdf","path":"C:\\x.pdf","folder":false,"bytes":5,"modified":1000}],"status":{"memoryTotal":8,"memoryFree":4,"upSeconds":3}}
        """#.utf8))
        XCTAssertEqual(value.arrivals?.name, "Downloads")
        XCTAssertEqual(value.recent.first?.date, Date(timeIntervalSince1970: 1))
        XCTAssertNil(value.status.diskFree)
    }
}
