import Foundation

/// One request on a shared session, with its own limit for the whole exchange.
///
/// URLSession keeps its overall limit per session, and a second session means a
/// second connection: a new secure handshake for every request that needed more
/// or less time than usual. Here the connection is kept and only the wait differs.
enum HubTimedRequest {
    static func data(for request: URLRequest, on session: URLSession, within seconds: TimeInterval) async throws -> (Data, URLResponse) {
        do {
            return try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                defer { group.cancelAll() }
                group.addTask { try await session.data(for: request) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    throw URLError(.timedOut)
                }
                guard let first = try await group.next() else { throw URLError(.unknown) }
                return first
            }
        } catch is CancellationError {
            // The same error URLSession reports for a cancelled request.
            throw URLError(.cancelled)
        }
    }
}
