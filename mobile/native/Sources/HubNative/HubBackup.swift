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

    /// The locked copy in the owner's iCloud, made on the PC.
    public struct Away: Codable, Equatable, Sendable {
        /// The PC has a folder of iCloud.
        public let found: Bool
        public let on: Bool
        public let running: Bool
        public let last: Double?
        public let bytes: Int
        public let error: String?

        public var date: Date? { last.map { Date(timeIntervalSince1970: $0 / 1_000) } }
    }

    /// Once a month the PC puts a copy back in a folder of its own to see that it works.
    public struct Test: Codable, Equatable, Sendable {
        public let at: Double
        public let ok: Bool
        public let files: Int
        public let problem: String?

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
    /// Missing on a PC whose HUB cannot do this yet.
    public let away: Away?
    public let test: Test?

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
    public func backUpNow() async throws -> HubBackupStatus { try await backup(Command(action: "run")) }
    /// Puts a copy in a new folder on the PC. What HUB uses is not touched.
    public func openBackup(_ id: String) async throws -> HubBackupStatus { try await backup(Command(action: "restore", id: id), timeout: 180) }
    /// Keeps a locked copy in iCloud as well, or stops doing so.
    public func keepAway(_ on: Bool) async throws -> HubBackupStatus { try await backup(Command(action: "away", on: on)) }
    /// Opens the newest locked copy into a new folder on the PC. A new PC needs the code.
    public func openAway(code: String) async throws -> HubBackupStatus { try await backup(Command(action: "away-restore", code: code.isEmpty ? nil : code), timeout: 180) }
    /// What opens the locked copies on another PC.
    public func awayCode() async throws -> String {
        struct Reply: Decodable { let code: String }
        return try JSONDecoder().decode(Reply.self, from: await backupData(Command(action: "away-code"))).code
    }

    private struct Command: Encodable {
        let action: String
        var id: String? = nil
        var on: Bool? = nil
        var code: String? = nil
    }

    private func backup(_ command: Command?, timeout: TimeInterval = 15) async throws -> HubBackupStatus {
        try JSONDecoder().decode(HubBackupStatus.self, from: await backupData(command, timeout: timeout))
    }

    private func backupData(_ command: Command?, timeout: TimeInterval = 15) async throws -> Data {
        try await requestData("api/hub/backup", headers: ["x-hub-backup": "1"],
                              body: command.map { try JSONEncoder().encode($0) }, operationTimeout: timeout)
    }
}
