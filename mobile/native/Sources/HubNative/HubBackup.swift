import Foundation

/// The copies HUB makes of itself once a day, as the PC reports them.
public struct HubBackupStatus: Codable, Equatable, Sendable {
    public struct Copy: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        /// Milliseconds since 1970.
        public let at: Double
        public let files: Int
        public let bytes: Int
        /// What this copy added on the disk; the rest is shared with older ones.
        public let added: Int
        public let skipped: Int

        public var date: Date { Date(timeIntervalSince1970: at / 1_000) }
    }

    public enum Health: Equatable, Sendable { case running, none, fine, late, failed(String) }

    public let running: Bool
    public let last: Copy?
    public let next: Double?
    public let error: String?
    public let items: [Copy]
    /// The folder the last opened copy was put in.
    public let restored: String?

    /// A copy is late when two days passed without one.
    public func health(now: Date = Date()) -> Health {
        if running { return .running }
        if let error { return .failed(error) }
        guard let last else { return .none }
        return now.timeIntervalSince(last.date) > 2 * 86_400 ? .late : .fine
    }
}

extension HubConversationAPI {
    public func backupStatus() async throws -> HubBackupStatus { try await backup(nil) }
    /// Starts a copy; it goes on by itself on the PC.
    public func backUpNow() async throws -> HubBackupStatus { try await backup(["action": "run"]) }
    /// Puts a copy in a new folder on the PC. What HUB uses is not touched.
    public func openBackup(_ id: String) async throws -> HubBackupStatus { try await backup(["action": "restore", "id": id], timeout: 180) }

    private func backup(_ command: [String: String]?, timeout: TimeInterval = 15) async throws -> HubBackupStatus {
        let data = try await requestData("api/hub/backup", headers: ["x-hub-backup": "1"],
                                         body: command.map { try JSONEncoder().encode($0) }, operationTimeout: timeout)
        return try JSONDecoder().decode(HubBackupStatus.self, from: data)
    }
}
