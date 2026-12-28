import CryptoKit
import Foundation
import HubNative
import Security

/// Windows' permission prompt and lock screen on this iPhone. They come sealed
/// from a program of their own on the PC, which answers only the key that this
/// iPhone keeps in its Secure Enclave.
@MainActor
final class HubPermissionScreens: ObservableObject {
    /// Such a screen is shown here right now, so taps go to it.
    @Published private(set) var showing = false
    /// The installer on the PC waits for an iPhone.
    @Published private(set) var offer: Data?
    /// The code to type there.
    @Published private(set) var code: String?

    /// What to say on the connection to HUB, and where a picture goes.
    var say: (HubLiveRequest) -> Void = { _ in }
    var show: (HubLivePicture) async -> Void = { _ in }
    /// Words for the owner; nil when there is nothing to say.
    var tell: (String?) -> Void = { _ in }
    /// The sealed screen went away and the ordinary picture is next.
    var over: () -> Void = {}

    /// The PC shows such a screen, and this iPhone can open it.
    var canShow: Bool { up && ready && pair != nil }
    private var up = false, ready = false
    private var pair = HubPhonePair.saved()
    private var pending: HubPhonePair?
    private var line: HubSealedLine?
    private var control: String?
    private var turn: UInt32 = 0
    private var failures = 0
    private var retry: Task<Void, Never>?

    // MARK: What HUB says

    func guarded(shown: Bool, ready: Bool, offer: Data?) {
        self.ready = ready
        if self.offer != offer { self.offer = offer; if offer == nil, pending == nil { code = nil } }
        let was = up
        if was != shown { up = shown; failures = 0 }
        if up { begin() } else if was { stop() }
    }
    /// Control starts and ends with the owner.
    func controls(_ id: String?) {
        control = id
        if id == nil { stop() } else if up { begin() }
    }
    func lost() { up = false; control = nil; offer = nil; stop() }
    #if DEBUG && targetEnvironment(simulator)
    /// A PC that waits for this iPhone, for screenshots.
    func startSample() { offer = P256.KeyAgreement.PrivateKey().publicKey.x963Representation }
    #endif

    private func begin() {
        guard line == nil, retry == nil else { return }
        guard up, let pair, ready else { tell(words); return }
        guard let control else { tell(words); return }
        guard let key = pair.key, let next = try? HubSealedLine(pc: pair.pc, phone: key) else { return }
        line = next
        tell(String(localized: "Opening the Windows screen"))
        say(.sealOpen(control: control, next.opening))
    }
    private var words: String? {
        guard up else { return nil }
        if !ready { return String(localized: "Windows is showing a permission or sign-in screen. HUB needs its extra PC program to show it here.") }
        if pair == nil { return String(localized: "Windows is showing a permission or sign-in screen. This iPhone is not connected for it yet.") }
        return control == nil ? String(localized: "Windows is showing a permission or sign-in screen. Take control to see it and answer.") : nil
    }

    func heard(_ body: Data) async {
        guard let line else { return }
        do {
            if !line.ready { try line.answered(body); ask(whole: true); return }
            switch HubPermissionAnswer(try line.open(body)) {
            case .picture(let picture):
                await show(picture)
                guard self.line === line else { return }
                turn = picture.sequence; failures = 0
                if !showing { showing = true }
                tell(nil)
                ask(whole: false)
            case .away: stop()
            case nil: ended()
            }
        } catch { ended() }
    }
    /// The program went away, or somebody else answered in its place.
    func ended() {
        guard line != nil else { return }
        stop()
        guard up, control != nil else { return }
        failures += 1
        guard failures < 4 else { tell(String(localized: "The Windows screen could not be opened. If this goes on, set it up on the PC again.")); return }
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            self.begin()
        }
    }
    private func stop() {
        retry?.cancel(); retry = nil
        if let line, line.ready { send(.bye) }
        if line != nil { line = nil; say(.unseal) }
        if showing { showing = false; over() }
        tell(words)
    }

    // MARK: What the owner does

    func send(_ batches: [[HubLiveInput]]) { for inputs in batches { send(.hands(inputs, turn: turn), hands: true) } }
    private func ask(whole: Bool) { send(.look(whole: whole)) }
    private func send(_ request: HubPermissionRequest, hands: Bool = false) {
        guard let line, let control, let sealed = try? line.seal(request.body) else { return }
        say(.seal(control: control, sealed, hands: hands))
    }

    // MARK: Connecting this iPhone, once

    /// Makes a new key and the code for the window on the PC.
    func connect() {
        guard let offer, let next = HubPhonePair(pc: offer), let key = next.key?.publicBytes else { return }
        pending = next; code = nil
        say(.pair(key))
        Task {
            let made = await Task.detached { HubSealedLine.code(pc: offer, phone: key) }.value
            guard pending == next else { return }
            code = stride(from: 0, to: made.count, by: 4).map { String(made.dropFirst($0).prefix(4)) }.joined(separator: " ")
        }
    }
    /// Only the owner knows that the PC took the code, so only then the PC's key counts here.
    func confirm() {
        guard let next = pending, code != nil else { return }
        next.save(); pair = next; pending = nil; code = nil; offer = nil; failures = 0
        if up { begin() }
    }
    func cancel() { pending = nil; code = nil }
}

/// The PC program's public key, and this iPhone's key for it.
struct HubPhonePair: Codable, Equatable {
    let pc: Data
    private let secret: Data
    /// False only in a simulator without a Secure Enclave.
    private let enclave: Bool

    init?(pc: Data) {
        self.pc = pc
        guard (try? P256.KeyAgreement.PublicKey(x963Representation: pc)) != nil else { return nil }
        #if targetEnvironment(simulator)
        secret = P256.KeyAgreement.PrivateKey().rawRepresentation; enclave = false
        #else
        guard let rules = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil),
              let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: rules) else { return nil }
        secret = key.dataRepresentation; enclave = true
        #endif
    }
    var key: HubPhoneKey? {
        enclave ? try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: secret) : try? P256.KeyAgreement.PrivateKey(rawRepresentation: secret)
    }

    private static let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "hub.permission-screens", kSecAttrAccount: "pair"]
    static func saved() -> HubPhonePair? {
        var found: CFTypeRef?
        let ask = place.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(HubPhonePair.self, from: data)
    }
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        SecItemDelete(Self.place as CFDictionary)
        SecItemAdd(Self.place.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}
