import Foundation

/// What to try next when a call has lost its connection.
public struct HubCallRecovery {
    public enum Step: Equatable {
        /// Join the same call again with a fresh connection.
        case rejoin
        /// HUB let the call go: go on in the same chat with a new call.
        case resume
        case stop
    }
    public static let patience: TimeInterval = 90
    private let startedAt: Date
    private var refusals = 0
    private var resuming = false

    public init(startedAt: Date) { self.startedAt = startedAt }

    /// `error` is nil when HUB answered but the sound did not come back, or
    /// when the network itself failed.
    public mutating func next(after error: HubVoiceAPIError?, now: Date) -> Step {
        guard now.timeIntervalSince(startedAt) < Self.patience else { return .stop }
        switch error {
        case .signInRequired, .updateHost: return .stop
        case .callUnavailable: resuming = true
        // HUB does not accept this connection for the call it holds; twice in
        // a row means it never will.
        case .busy: refusals += 1; if refusals >= 2 { resuming = true }
        default: break
        }
        return resuming ? .resume : .rejoin
    }
}
