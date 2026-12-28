import CommonCrypto
import CryptoKit
import Foundation

// Windows shows its permission prompt and its lock screen only to a program of
// its own on the PC. This phone talks to that program sealed from end to end;
// HUB hands the bytes on and can neither read nor make them. The other side is
// scripts/permission-screens/hub-permission.cs.

/// This iPhone's own key. In the app it never leaves the Secure Enclave.
public protocol HubPhoneKey {
    /// 65 bytes: 4 and the two halves of the point.
    var publicBytes: Data { get }
    func agree(with key: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}
extension P256.KeyAgreement.PrivateKey: HubPhoneKey {
    public var publicBytes: Data { publicKey.x963Representation }
    public func agree(with key: P256.KeyAgreement.PublicKey) throws -> SharedSecret { try sharedSecretFromKeyAgreement(with: key) }
}
extension SecureEnclave.P256.KeyAgreement.PrivateKey: HubPhoneKey {
    public var publicBytes: Data { publicKey.x963Representation }
    public func agree(with key: P256.KeyAgreement.PublicKey) throws -> SharedSecret { try sharedSecretFromKeyAgreement(with: key) }
}

public enum HubSealError: Error { case notReady, wrongKey }

/// One sealed conversation with the program on the PC.
public final class HubSealedLine {
    static let name = Data("HUB permission screens 1".utf8)
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// The first thing to send, unsealed: a key for this conversation only.
    public var opening: Data { once.publicBytes }
    private let pc: P256.KeyAgreement.PublicKey
    private let phone: HubPhoneKey
    private let once: P256.KeyAgreement.PrivateKey
    private var outKey: SymmetricKey?, inKey: SymmetricKey?
    private var sent: UInt64 = 0, heard: UInt64 = 0

    public init(pc: Data, phone: HubPhoneKey, once: P256.KeyAgreement.PrivateKey = .init()) throws {
        self.pc = try P256.KeyAgreement.PublicKey(x963Representation: pc)
        self.phone = phone; self.once = once
    }

    /// The PC's answer to the opening. Only the right keys on both sides lead to the same two here.
    public func answered(_ bytes: Data) throws {
        let theirs = try P256.KeyAgreement.PublicKey(x963Representation: bytes)
        let salt = Data(SHA256.hash(data: Self.name + pc.x963Representation + phone.publicBytes + opening + theirs.x963Representation))
        let secrets = try Self.short(once.agree(with: theirs)) + Self.short(phone.agree(with: theirs)) + Self.short(once.agree(with: pc))
        let start = SymmetricKey(data: Self.mac(SymmetricKey(data: salt), secrets))
        let first = Self.mac(start, Data([1])), second = Self.mac(start, first + Data([2]))
        outKey = SymmetricKey(data: first); inKey = SymmetricKey(data: second); sent = 0; heard = 0
    }
    public var ready: Bool { outKey != nil }

    public func seal(_ value: [String: Any]) throws -> Data {
        guard let outKey else { throw HubSealError.notReady }
        let box = try AES.GCM.seal(JSONSerialization.data(withJSONObject: value, options: .sortedKeys), using: outKey, nonce: Self.nonce(sent))
        sent += 1
        return box.ciphertext + box.tag
    }
    /// Throws for anything that the PC's program did not say just now; the line is over then.
    public func open(_ body: Data) throws -> Data {
        guard let inKey, body.count >= 16 else { throw HubSealError.notReady }
        let box = try AES.GCM.SealedBox(nonce: Self.nonce(heard), ciphertext: body.dropLast(16), tag: body.suffix(16))
        let text = try AES.GCM.open(box, using: inKey)
        heard += 1
        return text
    }

    /// The code the owner types on the PC, made from both keys: a swapped key gives another code.
    /// Slow on purpose, so call it away from the main thread.
    public static func code(pc: Data, phone: Data) -> String {
        let password = pc + phone, salt = name + Data(" code".utf8)
        var raw = [UInt8](repeating: 0, count: 10)
        let status = password.withUnsafeBytes { word in
            salt.withUnsafeBytes { salt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), word.bindMemory(to: CChar.self).baseAddress, word.count,
                                     salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 300_000, &raw, raw.count)
            }
        }
        guard status == kCCSuccess else { return "" }
        var code = "", held = 0, bits = 0
        for one in raw {
            held = held << 8 | Int(one); bits += 8
            while bits >= 5 { bits -= 5; code.append(letters[held >> bits & 31]) }
            held &= 31
        }
        return code
    }

    private static func nonce(_ number: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.bigEndian) { Data($0) })
    }
    private static func mac(_ key: SymmetricKey, _ text: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: text, using: key)) }
    private static func short(_ secret: SharedSecret) -> Data { secret.withUnsafeBytes { Data(SHA256.hash(data: Data($0))) } }
}

/// What the program on the PC says, once unsealed.
public enum HubPermissionAnswer: Equatable {
    /// `sequence` of the picture is the turn: which prompt it is.
    case picture(HubLivePicture)
    /// The normal desktop is back.
    case away

    public init?(_ body: Data) {
        switch body.first {
        case 1: guard let picture = HubLivePicture(body) else { return nil }; self = .picture(picture)
        case 2: self = .away
        default: return nil
        }
    }
}

/// What the phone says to it.
public enum HubPermissionRequest {
    case look(whole: Bool)
    /// `turn`: the prompt the owner was looking at. Taps meant for another one are ignored.
    case hands([HubLiveInput], turn: UInt32)
    case bye

    public var body: [String: Any] {
        switch self {
        case .look(let whole): return ["k": "look", "whole": whole, "q": 72, "wait": 800]
        case .hands(let inputs, let turn): return ["k": "hands", "turn": Int(turn), "e": inputs.map(\.wire)]
        case .bye: return ["k": "bye"]
        }
    }
}
