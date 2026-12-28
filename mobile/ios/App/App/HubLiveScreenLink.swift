import Combine
import ImageIO
import UIKit
import HubNative

/// The latest picture. Views draw it themselves, so thirty pictures a second
/// do not redraw any SwiftUI page.
@MainActor
final class HubLivePictureStore {
    private(set) var image: CGImage?
    private(set) var screen: CGSize = .zero
    private(set) var pointer: HubLivePicture.Pointer = .none
    private(set) var pointerAt: CGPoint = .zero
    /// When the PC last said how it looks, also when nothing had changed.
    private(set) var at: Date?
    private var listeners: [ObjectIdentifier: () -> Void] = [:]

    func listen(_ owner: AnyObject, _ changed: @escaping () -> Void) { listeners[ObjectIdentifier(owner)] = changed; changed() }
    func stop(_ owner: AnyObject) { listeners[ObjectIdentifier(owner)] = nil }
    func show(_ picture: HubLivePicture, image: CGImage?) {
        if let image { self.image = image }
        screen = picture.screen; pointer = picture.pointer; pointerAt = picture.pointerAt; at = Date()
        for changed in Array(listeners.values) { changed() }
    }
    func clear() {
        image = nil; at = nil; pointer = .none
        for changed in Array(listeners.values) { changed() }
    }
}

/// Puts the changed parts into the picture, away from the main thread.
private actor HubLivePainter {
    private var canvas: CGContext?

    /// Nil when nothing was drawn.
    func paint(_ picture: HubLivePicture) -> CGImage? {
        let width = Int(picture.size.width), height = Int(picture.size.height)
        if canvas?.width != width || canvas?.height != height {
            guard picture.whole else { return nil }
            canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            canvas?.interpolationQuality = .none
        }
        guard let canvas, !picture.areas.isEmpty else { return nil }
        for area in picture.areas {
            guard let source = CGImageSourceCreateWithData(area.jpeg as CFData, nil),
                  let part = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            canvas.draw(part, in: CGRect(x: area.rect.minX, y: CGFloat(height) - area.rect.maxY, width: area.rect.width, height: area.rect.height))
        }
        return canvas.makeImage()
    }
}

/// The phone's one live connection to HUB: what the assistant is doing, the
/// picture somebody on this phone looks at, and control of the PC. It only
/// exists while the app is in front.
@MainActor
final class HubLiveScreenLink: ObservableObject {
    static let shared = HubLiveScreenLink()

    enum Control: Equatable { case off, starting, on(String) }
    struct Want: Equatable {
        let source: HubLiveRequest.Source
        let full: Bool
    }
    /// Who asks for a picture; the first one that does decides.
    enum Viewer: Int { case fullScreen, card, float }

    @Published private(set) var floating = HubFloatingWork()
    @Published private(set) var connected = false
    /// False when HUB on the PC does not know this connection.
    @Published private(set) var available = true
    /// Why there is no picture.
    @Published private(set) var trouble: String?
    @Published private(set) var control = Control.off {
        didSet {
            if !controlling, behind { behind = false }
            guard control != oldValue else { return }
            if case .on(let id) = control { permission.controls(id) } else { permission.controls(nil) }
        }
    }
    /// Why control ended or did not start, or what stands in its way.
    @Published private(set) var controlNote: String?
    /// An administrator window is in front, so the PC ignores every tap.
    @Published private(set) var behind = false
    @Published private(set) var showing: Want?
    let store = HubLivePictureStore()
    /// Windows' permission prompt and lock screen, which HUB cannot see.
    let permission = HubPermissionScreens()

    var controlling: Bool { if case .on = control { return true } else { return false } }

    private(set) var api: HubConversationAPI?
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var key: String?
    private var wants: [Viewer: Want] = [:]
    private var needsWhole = true
    private var heardAt = 0.0
    private var outbox = HubLiveOutbox()
    private var sentAt = 0.0
    private var sending: Task<Void, Never>?
    private var goodbye: Task<Void, Never>?
    private var forget: Task<Void, Never>?
    private let painter = HubLivePainter()
    private var observers: [NSObjectProtocol] = []
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private init() {
        permission.say = { [weak self] in self?.say($0) }
        permission.show = { [weak self] in await self?.showSealed($0) }
        permission.tell = { [weak self] text in if self?.trouble != text { self?.trouble = text } }
        permission.over = { [weak self] in
            guard let self else { return }
            self.outbox.drop()
            // What was typed there stays out of sight once control is over.
            if !self.controlling { self.store.clear() }
            // Its first ordinary picture may have come while this one still showed.
            guard self.connected, let now = self.showing else { return }
            self.needsWhole = true
            self.say(.watch(now.source, full: now.full))
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in HubLiveScreenLink.shared.leave() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in HubLiveScreenLink.shared.start() }
            }
        ]
    }

    /// The HUB to talk to; nil while signed out or not connected.
    func use(_ next: HubConversationAPI?) {
        guard next !== api else { return }
        #if DEBUG && targetEnvironment(simulator)
        if sample { return }
        #endif
        leave()
        api = next
        available = true
        floating.clear(); store.clear()
        start()
    }

    private func start() {
        #if DEBUG && targetEnvironment(simulator)
        if sample { return }
        #endif
        guard loop == nil, let api, UIApplication.shared.applicationState != .background else { return }
        loop = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let greeted = await self?.talk(to: api) ?? false
                if Task.isCancelled { return }
                failures = greeted ? 1 : failures + 1
                if !greeted, failures >= 2 { self?.available = false }
                try? await Task.sleep(nanoseconds: UInt64(HubLiveHealth.delay(afterFailures: failures) * 1_000_000_000))
            }
        }
    }

    /// HUB lets go of everything by itself when this connection ends.
    private func leave() {
        say(.release)
        loop?.cancel(); loop = nil
        let old = socket
        socket = nil
        old?.cancel(with: .goingAway, reason: nil)
        dropped()
    }

    /// One connection from its greeting to its end; true if HUB answered.
    private func talk(to api: HubConversationAPI) async -> Bool {
        guard let (socket, session) = try? await api.liveScreenSocket() else { return false }
        defer { session.invalidateAndCancel() }
        guard !Task.isCancelled else { return false }
        self.socket = socket
        socket.resume()
        heardAt = Self.now
        say(.beat(Self.now * 1_000))
        let beats = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, self.socket === socket else { return }
                // Silence means the line is dead, long before the system notices.
                if Self.now - self.heardAt > 9 { socket.cancel(with: .goingAway, reason: nil); return }
                self.say(.beat(Self.now * 1_000))
            }
        }
        defer { beats.cancel() }
        var greeted = false
        while !Task.isCancelled, self.socket === socket {
            guard let message = try? await socket.receive(), self.socket === socket else { break }
            heardAt = Self.now
            switch message {
            case .string(let text):
                guard let message = HubLiveMessage(text) else { continue }
                if case .hello = message { greeted = true }
                hear(message)
            case .data(let data):
                if data.first == 2 { await permission.heard(Data(data.dropFirst())); continue }
                guard let picture = HubLivePicture(data) else { continue }
                await show(picture)
            @unknown default: continue
            }
        }
        if self.socket === socket { self.socket = nil; dropped() }
        return greeted
    }

    private func hear(_ message: HubLiveMessage) {
        switch message {
        case .hello(let key):
            self.key = key
            forget?.cancel()
            connected = true; available = true
            showing = nil
            watchWanted()
        case .work(let work, _):
            floating.update(work, at: Self.now)
            sayGoodbyeLater()
        case .trouble(let text): if !permission.showing, !permission.canShow { trouble = text.isEmpty ? nil : text }
        case .guarded(let shown, let ready, let offer): permission.guarded(shown: shown, ready: ready, offer: offer)
        case .sealedEnded: permission.ended()
        case .control(let id):
            // Already closed again while the PC was getting ready.
            guard control == .starting else { say(.release); return }
            outbox = HubLiveOutbox(); controlNote = nil
            control = .on(id)
        case .controlEnded(let why, let text):
            control = .off
            controlNote = HubLiveMessage.words(forEnd: why, text: text)
        case .inputDropped(let late):
            if late { controlNote = "The connection was slow, so your last step was not done." }
        case .notice(let text, let behind):
            guard controlling else { break }
            controlNote = text.isEmpty ? nil : text
            if self.behind != behind { self.behind = behind }
        case .beat, .unknown: break
        }
    }

    private func show(_ picture: HubLivePicture) async {
        // Still on its way from what was watched before.
        if needsWhole, !picture.whole { say(.drawn(picture.sequence)); return }
        needsWhole = false
        let image = await painter.paint(picture)
        guard showing != nil, !permission.showing else { say(.drawn(picture.sequence)); return }
        if trouble != nil { trouble = nil }
        store.show(picture, image: image)
        say(.drawn(picture.sequence))
    }
    /// One of Windows' own screens, in place of the ordinary picture.
    private func showSealed(_ picture: HubLivePicture) async {
        // The next ordinary picture has to be a whole one again, and HUB sends one.
        needsWhole = true
        let image = await painter.paint(picture)
        guard showing?.source == .pc, showing?.full == true else { return }
        store.show(picture, image: image)
    }

    private func dropped() {
        permission.lost()
        connected = false; key = nil; showing = nil; trouble = nil
        if control != .off { control = .off; controlNote = HubLiveMessage.words(forEnd: "lost", text: nil) }
        // A short gap changes nothing on the screen; after a while the work is no longer known.
        forget?.cancel()
        forget = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard let self, !Task.isCancelled, !self.connected else { return }
            self.floating.clear()
        }
    }

    // MARK: Watching

    func want(_ want: Want?, for viewer: Viewer) {
        guard wants[viewer] != want else { return }
        wants[viewer] = want
        watchWanted()
    }
    private func watchWanted() {
        guard connected else { return }
        let next = wants.min { $0.key.rawValue < $1.key.rawValue }?.value
        guard next != showing else { return }
        if next?.source != showing?.source { store.clear() }
        showing = next; needsWhole = true; trouble = nil
        say(next.map { .watch($0.source, full: $0.full) } ?? .unwatch)
    }

    // MARK: The floating window

    func pickNext() {
        let choices = floating.choices
        guard let at = choices.firstIndex(where: { $0.id == floating.shown?.id }), choices.count > 1 else { return }
        floating.pick(choices[(at + 1) % choices.count].id, at: Self.now)
    }
    func sendFloatingAway() { floating.sendAway() }
    func bringFloatingBack() { floating.bringBack(at: Self.now) }
    private func sayGoodbyeLater() {
        guard floating.shown?.ended == true, goodbye == nil else { return }
        goodbye = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((HubFloatingWork.goodbye + 0.1) * 1_000_000_000))
            guard let self else { return }
            self.goodbye = nil
            self.floating.tick(at: Self.now)
        }
    }

    // MARK: Control

    func takeControl() {
        guard control == .off, let key else { return }
        controlNote = nil
        control = .starting
        say(.control(key: key))
    }
    func releaseControl() {
        flush()
        control = .off; controlNote = nil
        say(.release)
    }

    /// Gets past an administrator window, which stays open behind the desktop.
    func showDesktop() {
        guard controlling else { return }
        #if DEBUG && targetEnvironment(simulator)
        if sample { behind = false; controlNote = nil }
        #endif
        say(.aside)
    }

    func send(_ inputs: [HubLiveInput]) {
        guard controlling, !inputs.isEmpty else { return }
        outbox.add(inputs)
        let since = Self.now - sentAt
        if since >= 0.012 { flush(); return }
        guard sending == nil else { return }
        sending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((0.012 - since) * 1_000_000_000))
            self?.sending = nil
            self?.flush()
        }
    }
    private func flush() {
        guard case .on(let id) = control, !outbox.isEmpty else { return }
        sentAt = Self.now
        if permission.showing { permission.send(outbox.takeAll()); return }
        for message in outbox.take(control: id, at: sentAt * 1_000) { socket?.send(.string(message)) { _ in } }
    }
    private func say(_ request: HubLiveRequest) { socket?.send(.string(request.text)) { _ in } }

    #if DEBUG && targetEnvironment(simulator)
    private var sample = false
    /// Invented work, for screenshots without a PC.
    func startSample(_ work: [HubLiveWork], control on: Bool) {
        leave(); forget?.cancel()
        sample = true
        connected = true; available = true
        floating.update(work, at: Self.now)
        if on {
            control = .on("sample")
            behind = true
            controlNote = "The window in front runs as administrator, so Windows ignores your taps. Show the desktop to use the rest of the PC."
        }
        if ProcessInfo.processInfo.arguments.contains("--hub-native-permission-fixture") { permission.startSample() }
    }
    func showSample(_ image: CGImage) {
        var bytes = Data([1, 1, 0, 0, 0, 1])
        for value in [image.width, image.height, image.width, image.height, 420, 260] {
            bytes.append(UInt8(value & 255)); bytes.append(UInt8(value >> 8))
        }
        bytes.append(contentsOf: [1, 0])
        if let still = HubLivePicture(bytes) { store.show(still, image: image) }
    }
    #endif
}
