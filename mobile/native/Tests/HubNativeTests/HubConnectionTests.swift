import XCTest
@testable import HubNative

final class HubConnectionTests: XCTestCase {
    func testAnAnsweringLineIsLeftAlone() async {
        let asked = Counter(), closed = Counter()
        let watch = Task { await HubSocketPulse.watch(every: 0.01, patience: 1, ping: { asked.add(); $0(true) }, dead: { closed.add() }) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        watch.cancel()
        await watch.value
        XCTAssertGreaterThan(asked.value, 1)
        XCTAssertEqual(closed.value, 0)
    }

    func testASilentLineIsClosedOnce() async {
        let closed = Counter()
        await HubSocketPulse.watch(every: 0.01, patience: 0.05, ping: { _ in }, dead: { closed.add() })
        XCTAssertEqual(closed.value, 1)
    }

    func testALateAnswerAfterTheLimitIsIgnored() async {
        let closed = Counter()
        await HubSocketPulse.watch(every: 0.01, patience: 0.02, ping: { answer in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { answer(true) }
        }, dead: { closed.add() })
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(closed.value, 1)
    }

    func testARequestThatTakesTooLongTimesOut() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SilentProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await HubTimedRequest.data(for: URLRequest(url: URL(string: "https://hub.example/slow")!), on: session, within: 0.05)
            XCTFail("Expected a time-out")
        } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    /// Never answers.
    private final class SilentProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {}
        override func stopLoading() {}
    }
}
