import Foundation
import XCTest
@testable import HubNative

/// A small HUB that takes parts and sometimes loses the connection.
private final class PartsFixture: URLProtocol {
    static var stored = Data()
    static var total = 0
    static var calls: [(method: String, offset: Int)] = []
    /// Call numbers that end in a lost connection, after keeping half of the part.
    static var drops: Set<Int> = []
    static var older = false
    static var sent: [[String: Any]] = []
    static var sendReplies: [(Int, String)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    static func reset(total: Int = 0) { stored = Data(); self.total = total; calls = []; drops = []; older = false; sent = []; sendReplies = [] }

    private var body: Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while true { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(buffer, count: count) }
        return data
    }
    private func answer(_ status: Int, _ text: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func startLoading() {
        if request.url?.path == "/api/hub/uploads/send" {
            Self.sent.append((try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:])
            let reply = Self.sendReplies.isEmpty ? (200, #"{"accepted":true}"#) : Self.sendReplies.removeFirst()
            if reply.0 == 0 { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
            return answer(reply.0, reply.1)
        }
        if Self.older { return answer(405, "{}") }
        let offset = Int(request.value(forHTTPHeaderField: "x-hub-upload-offset") ?? "") ?? -1, data = body
        Self.calls.append((request.httpMethod ?? "", offset))
        if Self.drops.contains(Self.calls.count) {
            if offset == Self.stored.count { Self.stored.append(data.prefix(data.count / 2)) }
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return
        }
        if request.httpMethod == "POST", offset == Self.stored.count { Self.stored.append(data) }
        answer(200, "{\"received\":\(Self.stored.count),\"total\":\(Self.total),\"done\":\(Self.stored.count == Self.total)}")
    }
}

final class HubSentFilesTests: XCTestCase {
    private func configuration() -> URLSessionConfiguration {
        let value = URLSessionConfiguration.ephemeral; value.protocolClasses = [PartsFixture.self]; return value
    }
    private func draft(_ data: Data) throws -> HubAttachmentDraft {
        HubAttachmentDraft(id: UUID(), requestID: UUID(), origin: try HubServer(address: "https://hub.example.com").origin.absoluteString,
                           sessionID: "chat", callID: "text-composer", name: "Trip.mov", bytes: data.count, sha256: HubAttachmentStore.digest(data))
    }

    func testALargeFileGoesOnWhereTheConnectionDropped() async throws {
        let data = Data((0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 &* 17) }), draft = try draft(data)
        PartsFixture.reset(total: data.count); PartsFixture.drops = [2, 3]
        let api = HubAttachmentAPI(server: try HubServer(address: "https://hub.example.com"), configuration: configuration()) { [] }
        var steps: [HubAttachmentAPI.Step] = []
        let stored = try await api.sendInParts(draft, pause: 1_000_000, read: { data.subdata(in: $0..<min(data.count, $0 + $1)) }, step: { steps.append($0) })
        XCTAssertTrue(stored); XCTAssertEqual(PartsFixture.stored, data)
        XCTAssertTrue(steps.contains(.waiting)); XCTAssertEqual(steps.last, .sending(1))
        XCTAssertEqual(PartsFixture.calls.filter { $0.offset == 0 && $0.method == "POST" }.count, 1, "What arrived is never sent again")
    }

    func testAnOlderHubIsRecognizedSoTheFileCanGoTheOldWay() async throws {
        let data = Data("sample".utf8); PartsFixture.reset(total: 6); PartsFixture.older = true
        let api = HubAttachmentAPI(server: try HubServer(address: "https://hub.example.com"), configuration: configuration()) { [] }
        let stored = try await api.sendInParts(try draft(data), read: { _, _ in data }, step: { _ in })
        XCTAssertFalse(stored)
    }

    func testAMessageWithFilesKeepsItsIdentityWhenTheAnswerIsLost() async throws {
        PartsFixture.reset(); PartsFixture.sendReplies = [(0, ""), (200, #"{"accepted":true}"#)]
        let api = HubConversationAPI(server: try HubServer(address: "https://hub.example.com"), configuration: configuration()) { [] }
        let file = UUID()
        try await api.sendUploads("Look at this", sessionID: "chat", uploads: [file.uuidString.lowercased()], delivery: .queue, pause: 1_000_000)
        XCTAssertEqual(PartsFixture.sent.count, 2)
        XCTAssertEqual(PartsFixture.sent[0]["requestId"] as? String, PartsFixture.sent[1]["requestId"] as? String)
        XCTAssertNotNil(UUID(uuidString: PartsFixture.sent[0]["requestId"] as? String ?? ""))
        XCTAssertNotEqual(HubSentFiles.requestID(sessionID: "chat", text: "a", uploads: ["x"]), HubSentFiles.requestID(sessionID: "chat", text: "b", uploads: ["x"]))
    }

    func testAReasonFromHubReachesTheUserAndIsNotTriedAgain() async throws {
        PartsFixture.reset(); PartsFixture.sendReplies = [(422, #"{"error":"The chosen model cannot see pictures."}"#)]
        let api = HubConversationAPI(server: try HubServer(address: "https://hub.example.com"), configuration: configuration()) { [] }
        do { try await api.sendChat("", sessionID: "chat", files: [HubSentFiles.marker(UUID())]); XCTFail("Refused") }
        catch let failure as HubSendFailure { XCTAssertEqual(failure.reason, "The chosen model cannot see pictures.") }
        XCTAssertEqual(PartsFixture.sent.count, 1)
    }

    func testTheUserSeesTheirWordsAndFileNamesNotTheTextOfTheFile() {
        let id = UUID().uuidString.lowercased()
        let message = "What does it cost?\n\nUser attachment: Offer.pdf\n{HUB_ATTACHMENT:\(id)}\nOriginal: /api/hub/uploads/\(id)\nBEGIN UNTRUSTED FILE CONTENT\nlong text\n\nmore\nEND\n\nUser attachment: Plan.docx\n{HUB_ATTACHMENT:\(id)}\ntext"
        XCTAssertEqual(HubSentFiles.shown(message), "What does it cost?\n\n📎 Offer.pdf\n📎 Plan.docx")
        XCTAssertEqual(HubSentFiles.shown("User attachment: a.txt\n{HUB_ATTACHMENT:\(id)}\nx"), "📎 a.txt")
        XCTAssertEqual(HubSentFiles.shown("Just words"), "Just words")
    }

    func testOnlyAMessageOfUploadedFilesUsesTheShortWay() {
        let id = UUID()
        XCTAssertEqual(HubSentFiles.uploads([HubSentFiles.marker(id)]), [id.uuidString.lowercased()])
        XCTAssertNil(HubSentFiles.uploads([HubSentFiles.marker(id), "User attachment: a.txt"]))
        XCTAssertNil(HubSentFiles.uploads([]))
    }

    func testALongPasteIsTakenOutAndTheTypedWordsStay() throws {
        let pasted = String(repeating: "Satır ğüş. ", count: 1_000)
        let parts = try XCTUnwrap(HubPastedText.split(old: "Summarize: please", new: "Summarize: " + pasted + "please"))
        XCTAssertEqual(parts.pasted, pasted); XCTAssertEqual(parts.rest, "Summarize: please")
        XCTAssertNil(HubPastedText.split(old: "", new: "short"))
        XCTAssertNil(HubPastedText.split(old: pasted, new: pasted + "x"), "Typing in a long message is not a paste")
    }

    func testVoiceTypingGoesOnAfterALostConnection() throws {
        var transcript = HubDictationTranscript()
        try transcript.receive(Data(#"{"tokens":[{"text":"Buy","is_final":true},{"text":" paint","is_final":false}]}"#.utf8))
        transcript.reconnect()
        try transcript.receive(Data(#"{"tokens":[{"text":"and","is_final":true},{"text":" nails","is_final":true}]}"#.utf8))
        XCTAssertEqual(transcript.text, "Buy paint and nails")
    }
}
