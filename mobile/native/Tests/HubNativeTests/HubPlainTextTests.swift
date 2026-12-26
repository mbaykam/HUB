import XCTest
@testable import HubNative

final class HubPlainTextTests: XCTestCase {
    private func read(_ name: String, _ bytes: Data, limit: Int = 200_000) throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return HubPlainText.read(url, limit: limit)
    }

    func testReadsShortTextAndLeavesTheRest() throws {
        XCTAssertEqual(try read("a.txt", Data("Süt, ekmek".utf8)), "Süt, ekmek")
        XCTAssertEqual(try read("a.TXT", Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)), "hi")
        XCTAssertEqual(try read("a.txt", Data([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00])), "hi")
        XCTAssertEqual(try read("a.txt", Data([0x53, 0xFC, 0x74])), "Süt", "An older Turkish Windows file")
        XCTAssertEqual(try read("a.txt", Data()), "")
        XCTAssertNil(try read("a.txt", Data([1, 0, 2])))
        XCTAssertNil(try read("a.pdf", Data("hi".utf8)))
        XCTAssertNil(try read("a.txt", Data("long".utf8), limit: 3))
    }
}
