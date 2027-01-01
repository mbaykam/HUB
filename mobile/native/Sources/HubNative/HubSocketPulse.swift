import Foundation

/// Asks an open WebSocket for a sign of life, and closes one that gives none,
/// so that whoever reads from it hears at once and can connect again.
enum HubSocketPulse {
    static let every: TimeInterval = 15
    static let patience: TimeInterval = 6

    static func watch(_ socket: URLSessionWebSocketTask, every: TimeInterval = every, patience: TimeInterval = patience) async {
        await watch(every: every, patience: patience, ping: { answer in
            socket.sendPing { answer($0 == nil) }
        }, dead: {
            socket.cancel(with: .goingAway, reason: nil)
        })
    }

    /// Returns when the task is cancelled, or after `dead` was called once.
    static func watch(every: TimeInterval, patience: TimeInterval,
                      ping: @escaping (@escaping (Bool) -> Void) -> Void, dead: @escaping () -> Void) async {
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000)) } catch { return }
            let alive = await answered(within: patience, ping: ping)
            if Task.isCancelled { return }
            if !alive { dead(); return }
        }
    }

    private static func answered(within seconds: TimeInterval, ping: @escaping (@escaping (Bool) -> Void) -> Void) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = Once(continuation)
            ping { once.resume($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.resume(false) }
        }
    }

    /// The pong and the time limit race; only the first one counts.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func resume(_ value: Bool) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }
}
