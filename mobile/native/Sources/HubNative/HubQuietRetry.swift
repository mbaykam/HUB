import Foundation

/// What Home, Brain, the calendar and the chat list load on their own.
public enum HubHomeData: String, CaseIterable, Hashable, Sendable {
    case graph, planner, chats
}

/// Loads something again a few times before anyone is told. One lost request
/// says little: the phone was between two networks, or HUB was busy.
public enum HubQuietRetry {
    /// Seconds before each new try.
    public static let waits: [Double] = [1, 3, 8]
    /// A slow failure is not repeated for minutes.
    public static let patience: Double = 45

    /// Gives back the first good answer, or the last failure once the tries
    /// are used up. `failed` hears of every try that did not work.
    @MainActor
    public static func run<Value>(waits: [Double] = waits, clock: () -> Double = { ProcessInfo.processInfo.systemUptime },
                                  sleep: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                                  failed: (Int, Error) -> Void = { _, _ in },
                                  _ load: () async throws -> Value) async throws -> Value {
        let start = clock()
        var tries = 0
        while true {
            do { return try await load() } catch {
                if Task.isCancelled || !worthTrying(error) { throw error }
                tries += 1
                failed(tries, error)
                guard tries <= waits.count, clock() - start < patience else { throw error }
                try await sleep(waits[tries - 1])
            }
        }
    }

    /// A page that asks to sign in answers the same way again, and so does one
    /// that is larger than the app takes.
    static func worthTrying(_ error: Error) -> Bool {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return false }
        switch error as? HubAttachmentError {
        case .signInRequired, .tooLarge: return false
        default: return true
        }
    }

    /// A failure in a few plain words for the notes HUB keeps, without
    /// addresses or anything from the reply.
    public static func reason(_ error: Error) -> String {
        if let error = error as? URLError { return "network \(error.code.rawValue)" }
        if let error = error as? HubAttachmentError { return String(describing: error) }
        if let error = error as? DecodingError {
            let path: [CodingKey]
            switch error {
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context), .keyNotFound(_, let context): path = context.codingPath
            @unknown default: path = []
            }
            return "unreadable at " + (path.isEmpty ? "the start" : path.map(\.stringValue).joined(separator: "."))
        }
        return String(describing: type(of: error))
    }
}
