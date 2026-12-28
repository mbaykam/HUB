import Foundation

public struct HubScreenStatus: Decodable {
    public let sharing: Bool
    public let hasFrame: Bool
    public let maxAgeMs: Int
    /// Regions an assistant marked on the current share, if any.
    public let highlight: HubScreenHighlight?
    /// Overlays an assistant pinned into a live camera share, if any.
    public let overlay: HubCameraOverlay?
}

/// Normalized regions (0...1, top-left origin) an assistant marked on the
/// shared screen, with a one-line note.
public struct HubScreenHighlight: Decodable, Equatable, Sendable {
    public struct Region: Decodable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let label: String?
    }
    /// An aim line or route: 2 to 6 points, drawn as an arrow, a line or dashes.
    public struct Path: Decodable, Equatable, Sendable {
        public let points: [[Double]]
        public let style: String?
        public let label: String?
        public var drawable: Bool {
            (2...6).contains(points.count) && points.allSatisfy { $0.count == 2 && (0...1).contains($0[0]) && (0...1).contains($0[1]) }
        }
    }
    /// A ring around a target spot; radius is a fraction of the frame width.
    public struct Circle: Decodable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let radius: Double
        public let label: String?
        public var drawable: Bool { (0...1).contains(x) && (0...1).contains(y) && radius > 0 && radius <= 0.5 }
    }
    public let id: String
    public let regions: [Region]
    public let paths: [Path]?
    public let circles: [Circle]?
    public let note: String
    public let sequence: Int

    /// Only sane boxes are drawn.
    public var drawable: [Region] {
        regions.prefix(6).filter {
            (0...1).contains($0.x) && (0...1).contains($0.y) && $0.width > 0 && $0.height > 0
                && $0.x + $0.width <= 1.0001 && $0.y + $0.height <= 1.0001
        }
    }
}

/// Native consent owns a single ephemeral share. Frames are dropped while a
/// request is pending; there is no queue, disk outbox or automatic model call.
/// A weak connection never ends it: it goes on when the network is back, for
/// as long as the call and the system capture last.
@MainActor public final class HubLiveScreenSharing {
    public typealias Consent = (UUID, Bool) async throws -> Void
    public typealias Upload = (UUID, Int, HubScreenFrame) async throws -> Void
    /// Says the picture sent last is still what the user sees; false when HUB
    /// no longer has it.
    public typealias Unchanged = (UUID) async throws -> Bool
    private let consent: Consent
    private let upload: Upload
    private let unchanged: Unchanged?
    private let owned: () -> Bool
    private let now: () -> Date
    private let retryDelay: UInt64
    /// What the user agreed to share, and the name HUB knows it by. They
    /// differ after HUB dropped the share during a network gap.
    private var agreed: UUID?
    private var id: UUID?
    private var ended = Set<UUID>()
    private var operation: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var ready = false
    private var delivered = false
    private var sent: UUID?
    private var sequence = 0
    private var failures = 0
    private var lastAttempt = Date.distantPast
    public private(set) var status = "Live screen sharing is off."
    public var changed: (() -> Void)?
    public var active: Bool { id != nil }
    /// Failed tries in a row (one a second or slower) before sharing stops.
    public static let failureLimit = 60
    public init(consent: @escaping Consent, upload: @escaping Upload, unchanged: Unchanged? = nil, owned: @escaping () -> Bool,
                now: @escaping () -> Date = Date.init, retryDelay: TimeInterval = 1) {
        self.consent = consent; self.upload = upload; self.unchanged = unchanged; self.owned = owned; self.now = now
        self.retryDelay = UInt64(retryDelay * 1_000_000_000)
    }
    private func update(_ value: String) { status = value; changed?() }
    /// Call only after the native Live confirmation AND the system picker.
    public func beginAfterSystemConsent(_ shareID: UUID) {
        guard owned() else { stop(); return }
        if agreed == shareID { return }
        guard !ended.contains(shareID), ended.count < 64 else { return }
        stop(); agreed = shareID; failures = 0
        connect(shareID, "Connecting live sharing…")
    }
    private func connect(_ shareID: UUID, _ text: String) {
        id = shareID; ready = false; delivered = false; sent = nil; sequence = 0; lastAttempt = .distantPast
        let priorCleanup = cleanup
        update(text)
        operation = Task { [weak self] in
            await priorCleanup?.value
            while let self, self.id == shareID, self.owned(), !Task.isCancelled {
                do {
                    try await self.consent(shareID, true)
                    guard self.id == shareID, self.owned(), !Task.isCancelled else { return }
                    self.ready = true; self.operation = nil
                    self.update("Live sharing is on.")
                    return
                } catch {
                    guard self.id == shareID, !Task.isCancelled else { return }
                    self.failures += 1
                    // The same receipt again after an uncertain reply.
                    if error is URLError, self.failures < Self.failureLimit {
                        try? await Task.sleep(nanoseconds: self.retryDelay)
                        continue
                    }
                    self.stop()
                    self.update(error as? HubVoiceAPIError == .updateHost ? "Live sharing could not be verified. Sign in again or update HUB on your computer. The call can go on." : "Live sharing could not connect. Try again; the call can go on.")
                    return
                }
            }
        }
    }
    public func offer(_ frame: HubScreenFrame) {
        guard owned() else { stop(); return }
        guard let id, ready, operation == nil, now().timeIntervalSince(lastAttempt) >= 1 else { return }
        let age = now().timeIntervalSince(frame.capturedAt)
        guard age >= 0, age < 5 else { return }
        lastAttempt = now()
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                if self.sent == frame.id, let unchanged = self.unchanged {
                    let kept = try await unchanged(id)
                    if !kept, self.id == id { self.sent = nil }
                } else {
                    let sequence = self.sequence; self.sequence += 1
                    try await self.upload(id, sequence, frame)
                    if self.id == id { self.sent = frame.id }
                }
                guard self.id == id, self.owned(), !Task.isCancelled else { return }
                self.failures = 0; self.delivered = true; self.operation = nil
                self.update("Live sharing is on.")
            } catch {
                guard self.id == id else { return }
                self.operation = nil; self.sent = nil
                let problem = error as? HubVoiceAPIError
                // HUB refusing one frame (rate limit, an older frame racing a
                // newer one) is normal and never ends sharing.
                if problem != .busy { self.failures += 1 }
                if problem == .callUnavailable, self.delivered, self.owned(), self.ended.count < 64 {
                    // HUB forgets a share after 15 silent seconds. The user is
                    // still sharing, so tell HUB again; when it is the call
                    // that ended, HUB refuses this too and sharing stops.
                    self.ended.insert(id)
                    self.connect(UUID(), "Reconnecting live sharing…")
                } else if self.failures >= Self.failureLimit || problem == .callUnavailable || problem == .signInRequired || problem == .updateHost {
                    self.stop(); self.update(problem == .updateHost ? "Live sharing stopped. Sign in again or update HUB on your computer." : "Live sharing stopped because HUB could not be reached. Start it again when you are ready.")
                } else { self.update(problem == .busy ? "Live sharing is on." : "Weak connection. Sharing goes on when it is back.") }
            }
        }
    }
    public func stop() {
        let old = id; id = nil; ready = false; operation?.cancel(); operation = nil
        if let agreed { ended.insert(agreed) }
        agreed = nil
        guard let old else { return }
        ended.insert(old)
        update("Live sharing is off.")
        let consent = consent
        let priorCleanup = cleanup
        cleanup = Task {
            await priorCleanup?.value
            do { try await consent(old, false) }
            catch { try? await consent(old, false) } // Tombstone delayed starts; never starts another share.
        }
    }
}
