import Foundation

public struct HubPushStatus: Decodable {
    public let version: Int
    public let configured: Bool
    public let devices: Int
    public let pending: Int
    /// Older HUBs do not report preferences.
    public let preferences: HubPushPreferences?
}

/// One notification of the last days and what became of it. Only this iPhone
/// can say that one arrived; "sent" means that Apple took it.
public struct HubPushReceipt: Decodable, Identifiable, Equatable, Sendable {
    public enum State: String, Decodable, Sendable { case arrived, sent, summary, waiting, trying, failed }
    public let id: String
    public let title: String
    public let body: String
    public let kind: String
    public let sessionId: String
    public let at: Double
    public let state: State
    /// The scheduled reminder behind it.
    public let jobId: String?
    public var date: Date { Date(timeIntervalSince1970: at / 1000) }
}

public enum HubPushError: Error { case signInRequired, updateHost, invalidResponse, unavailable }

/// Fixed, authenticated native endpoint; no arbitrary URL or redirect capability.
public final class HubPushAPI {
    private let server: HubServer
    private let cookies: () async -> [HTTPCookie]
    private let session: URLSession
    public init(server: HubServer, configuration: URLSessionConfiguration = .ephemeral, cookies: @escaping () async -> [HTTPCookie]) {
        self.server = server; self.cookies = cookies
        let config = configuration.copy() as! URLSessionConfiguration
        HubAccessHeaders.apply(to: config, server: server)
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: HubNoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    public func status() async throws -> HubPushStatus { try await request(nil) }
    public func register(_ identity: HubPushIdentity, token: Data, environment: String) async throws -> HubPushStatus {
        guard identity.enabled, (16...256).contains(token.count), ["development", "production"].contains(environment) else { throw HubPushError.invalidResponse }
        return try await request(["action": "register", "device": ["id": identity.id.uuidString.lowercased(), "generation": identity.generation, "token": token.map { String(format: "%02x", $0) }.joined(), "environment": environment]])
    }
    public func revoke(_ identity: HubPushIdentity) async throws -> HubPushStatus {
        guard !identity.enabled else { throw HubPushError.invalidResponse }
        return try await request(["action": "revoke", "deviceId": identity.id.uuidString.lowercased(), "generation": identity.generation])
    }
    public func save(_ preferences: HubPushPreferences) async throws -> HubPushStatus {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences))
        return try await request(["action": "preferences", "preferences": object])
    }
    /// Asks HUB to send this iPhone a sample notification.
    public func sendTest() async throws -> HubPushStatus { try await request(["action": "test"]) }
    public func recent() async throws -> [HubPushReceipt] {
        struct Answer: Decodable { let recent: [HubPushReceipt] }
        return try JSONDecoder().decode(Answer.self, from: try await data(["action": "recent"], limit: 200_000)).recent
    }
    /// Tells HUB which notifications this iPhone has.
    public func arrived(_ receipts: [String]) async throws {
        guard !receipts.isEmpty, receipts.count <= 60 else { return }
        _ = try await request(["action": "arrived", "receipts": receipts])
    }
    private func request(_ body: [String: Any]?) async throws -> HubPushStatus {
        let result = try JSONDecoder().decode(HubPushStatus.self, from: try await data(body, limit: 4096))
        guard result.version == 1, result.devices >= 0, result.pending >= 0 else { throw HubPushError.invalidResponse }
        return result
    }
    private func data(_ body: [String: Any]?, limit: Int) async throws -> Data {
        let url = server.origin.appendingPathComponent("api/hub/notifications")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: url))
        request.setValue("1", forHTTPHeaderField: "x-hub-native-push")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(String(server.origin.absoluteString.dropLast()), forHTTPHeaderField: "Origin")
        }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw HubPushError.invalidResponse }
        switch response.statusCode {
        case 200: break
        case 300...399, 401, 403: throw HubPushError.signInRequired
        case 404: throw HubPushError.updateHost
        case 400 where body?["action"] as? String == "preferences": throw HubPushError.invalidResponse
        default: throw HubPushError.unavailable
        }
        guard response.mimeType == "application/json", data.count <= limit else { throw HubPushError.invalidResponse }
        return data
    }
}
