import ActivityKit
import Foundation
import HubNative

/// Whether the current call can see the screen. Kept outside the iOS 27
/// capture code so the call's Live Activity can show it on any iOS.
@MainActor
enum HubScreenShareStatus {
    static var active = false {
        didSet {
            guard active != oldValue else { return }
            changed?()
            NotificationCenter.default.post(name: activeChanged, object: nil)
        }
    }
    /// Posted when sharing starts or stops, for the chat's call bar.
    static let activeChanged = Notification.Name("HubScreenShareStatus.activeChanged")
    static var changed: (() -> Void)?
    /// Called whenever the call's words or state change, for the sharing panel.
    static var captionsChanged: (() -> Void)?
}

/// Step notes for flows that can fail only on the phone. They are buffered
/// and sent to HUB (api/hub/phone/diagnostics) once a connection is set.
@MainActor
enum HubDiagnostics {
    static var sink: (([HubDiagnosticNote]) async -> Bool)? { didSet { flush() } }
    private static var pending: [HubDiagnosticNote] = []
    private static var flushing = false
    private static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"

    static func note(_ area: String, _ step: String, _ detail: String? = nil) {
        pending.append(HubDiagnosticNote(area: area, step: step, detail: detail, build: build))
        if pending.count > 100 { pending.removeFirst(pending.count - 100) }
        flush()
    }

    private static func flush() {
        guard !flushing, let sink, !pending.isEmpty else { return }
        flushing = true
        let batch = Array(pending.prefix(50))
        Task { @MainActor in
            let sent = await sink(batch)
            if sent { pending.removeFirst(min(batch.count, pending.count)) }
            flushing = false
            if sent, !pending.isEmpty { flush() }
        }
    }
}

/// A call never outlives the app: when HUB is closed from the app switcher the
/// call stops, but its Live Activity stayed in the Dynamic Island with the
/// microphone glyph, and tapping it only reopened HUB.
@available(iOS 18.0, *)
enum HubVoiceActivityCleanup {
    /// At launch no call is running yet, so every HUB call activity is left over.
    static func endLeftovers() {
        let leftovers = Activity<HubVoiceActivityAttributes>.activities
        guard !leftovers.isEmpty else { return }
        Task { for activity in leftovers { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    /// When HUB is being closed: end them before the process goes away.
    static func endAllBeforeExit() {
        let leftovers = Activity<HubVoiceActivityAttributes>.activities
        guard !leftovers.isEmpty else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for activity in leftovers { await activity.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}

@available(iOS 18.0, *)
@MainActor
final class HubVoiceActivity {
    enum ActivityError: Error { case disabled, ended }
    private var activity: Activity<HubVoiceActivityAttributes>?
    private var previous: HubVoiceActivityAttributes.ContentState?
    private var lifetime: Task<Void, Never>?
    private var recreationBlocked = false
    private var pending: HubVoiceActivityAttributes.ContentState?
    private var lastSent = Date.distantPast
    private var flush: Task<Void, Never>?
    var systemEnded: (() -> Void)?
    func prepareForNewSession() { end(); recreationBlocked = false }
    func requireOngoing() throws {
        guard let activity, activity.activityState == .active || activity.activityState == .stale else { throw ActivityError.ended }
    }
    func begin(userInitiated: Bool = false) throws {
        if userInitiated { recreationBlocked = false }
        guard activity == nil else { return }
        guard !recreationBlocked else { throw ActivityError.ended }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw ActivityError.disabled }
        let state = HubVoiceActivityAttributes.ContentState(phase: "Connecting", muted: false)
        activity = try Activity.request(attributes: HubVoiceActivityAttributes(voiceID: UUID()), content: ActivityContent(state: state, staleDate: nil), pushType: nil)
        previous = state
        if let current = activity {
            lifetime = Task { [weak self] in
                for await phase in current.activityStateUpdates {
                    guard !Task.isCancelled else { return }
                    if phase == .ended || phase == .dismissed {
                        guard let self, self.activity?.id == current.id else { return }
                        self.activity = nil; self.previous = nil; self.recreationBlocked = true
                        self.systemEnded?()
                        return
                    }
                }
            }
        }
    }
    func update(_ voice: HubNativeVoice) {
        guard activity != nil else { return }
        let text = voice.status
        let phase = voice.listeningInBackground ? "Background listening" : text == "Speaking" || text == "Listening" ? text :
            text == "Listening…" ? "Listening" :
            text.hasPrefix("Thinking") ? "Thinking" :
            text.hasPrefix("Ending") ? "Ending" :
            text.hasPrefix("Connecting") || text.hasPrefix("Recovering") || text.hasPrefix("Reconnecting") || text.hasPrefix("Allow microphone") ? "Connecting" : "Check HUB"
        let lines = HubVoiceCaptionLines(transcript: voice.transcript, hearing: voice.hearing)
        let state = HubVoiceActivityAttributes.ContentState(phase: phase, muted: voice.muted,
            sharingScreen: HubScreenShareStatus.active ? true : nil, heard: lines.heard, said: lines.said)
        guard state != previous else { return }
        previous = state
        send(state)
    }
    /// Live words change several times a second; the system needs far fewer
    /// updates. Phase and sharing changes go at once, captions twice a second.
    private func send(_ state: HubVoiceActivityAttributes.ContentState) {
        pending = state
        let wait = 0.5 - Date().timeIntervalSince(lastSent)
        guard wait > 0 else { deliver(); return }
        guard flush == nil else { return }
        flush = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.flush = nil; self?.deliver()
        }
    }
    private func deliver() {
        guard let activity, let state = pending else { return }
        pending = nil; lastSent = Date()
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }
    func end() {
        lifetime?.cancel(); lifetime = nil
        flush?.cancel(); flush = nil; pending = nil
        guard let current = activity else { return }
        activity = nil; previous = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}

/// The latest thing the user said (or is saying) and the assistant's latest
/// reply, cut to what fits a Live Activity or a floating panel.
struct HubVoiceCaptionLines: Equatable {
    var heard: String?
    var said: String?
    init(transcript: String, hearing: String) {
        var heard: String?, said: String?
        for block in transcript.components(separatedBy: "\n\n").reversed() where heard == nil || said == nil {
            if heard == nil, block.hasPrefix("You: ") { heard = String(block.dropFirst(5)) }
            else if said == nil, block.hasPrefix("Assistant: ") { said = String(block.dropFirst(11)) }
        }
        let live = hearing.trimmingCharacters(in: .whitespacesAndNewlines)
        self.heard = Self.short(live.isEmpty ? heard : live, 120)
        self.said = Self.short(said, 220)
    }
    private static func short(_ text: String?, _ limit: Int) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.count <= limit ? text : "…" + text.suffix(limit - 1)
    }
}
