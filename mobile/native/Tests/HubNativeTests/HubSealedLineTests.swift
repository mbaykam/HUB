import CryptoKit
import XCTest
@testable import HubNative

final class HubSealedLineTests: XCTestCase {
    private func key(_ byte: UInt8) throws -> P256.KeyAgreement.PrivateKey { try .init(rawRepresentation: Data(repeating: byte, count: 32)) }
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// The same values as in tests/permission-screens.test.mjs, which talks to the real program.
    func testComesToTheSameValuesAsThePC() throws {
        let pc = try key(0x11).publicKey.x963Representation, phone = try key(0x22)
        XCTAssertEqual(HubSealedLine.code(pc: pc, phone: phone.publicBytes), "PAVP5TY7VHKSGVWG")
        let line = try HubSealedLine(pc: pc, phone: phone, once: key(0x33))
        XCTAssertThrowsError(try line.seal(["k": "bye"]))
        try line.answered(key(0x44).publicKey.x963Representation)
        XCTAssertEqual(hex(try line.seal(HubPermissionRequest.bye.body)), "94289a855fbc6427052ef47a4152b4c46989891f76ce12ec986119")
        XCTAssertEqual(hex(try line.seal(HubPermissionRequest.bye.body)), "a5414bfcf9f17a9e7d4957fc97d2a8d5c9565a7d2b50de3bea5468")
    }

    func testTakesNothingThatThePCDidNotSayJustNow() throws {
        let line = try HubSealedLine(pc: key(0x11).publicKey.x963Representation, phone: key(0x22), once: key(0x33))
        try line.answered(key(0x44).publicKey.x963Representation)
        let secret = SymmetricKey(data: Data([0xd4, 0x32, 0x0c, 0x4f, 0x58, 0x0a, 0x22, 0x12, 0xb4, 0x7a, 0xd5, 0x9d, 0x0b, 0xa1, 0xf9, 0x6f, 0xc3, 0xb2, 0xdd, 0x39, 0xc3, 0x1f, 0x9b, 0x9f, 0xc4, 0x78, 0x6e, 0x86, 0x18, 0x63, 0xb2, 0x6e]))
        let first = try AES.GCM.seal(Data([2]), using: secret, nonce: .init(data: Data(count: 12)))
        let body = Data(first.ciphertext) + first.tag
        XCTAssertEqual(HubPermissionAnswer(try line.open(body)), .away)
        XCTAssertThrowsError(try line.open(body), "Said again")
        XCTAssertThrowsError(try HubSealedLine(pc: Data(count: 65), phone: key(0x22)))
    }

    func testReadsWhatHUBSaysAboutWindowsOwnScreens() throws {
        let offer = try key(0x11).publicKey.x963Representation
        XCTAssertEqual(HubLiveMessage(#"{"t":"guard","shown":true,"ready":true}"#), .guarded(shown: true, ready: true, offer: nil))
        XCTAssertEqual(HubLiveMessage(#"{"t":"guard","shown":false,"ready":false,"offer":"\#(offer.base64EncodedString())"}"#), .guarded(shown: false, ready: false, offer: offer))
        XCTAssertEqual(HubLiveMessage(#"{"t":"sealed","on":false}"#), .sealedEnded)
        XCTAssertNil(HubPermissionAnswer(Data([1, 0])))
        XCTAssertNil(HubPermissionAnswer(Data()))
    }

    func testTapsGoOutInOrderAndOnlyOnce() {
        var box = HubLiveOutbox()
        box.add([.move(CGPoint(x: 1, y: 2)), .down(.left), .up(.left)] + (0..<8).map { .keys("\($0)") })
        let batches = box.takeAll()
        XCTAssertEqual(batches.map(\.count), [8, 3])
        XCTAssertEqual(batches[0].first, .move(CGPoint(x: 1, y: 2)))
        XCTAssertTrue(box.takeAll().isEmpty)
    }
}
