import Foundation
import CryptoKit

public struct HubAttachmentDraft: Codable, Equatable {
    public let id: UUID
    public let requestID: UUID
    public let origin: String
    public let sessionID: String
    public let callID: String
    public let name: String
    public let bytes: Int
    public let sha256: String
}

public enum HubAttachmentError: Error { case invalidFile, tooLarge, full, wrongConversation, invalidResponse, signInRequired, callEnded, unavailable }
public struct HubAttachmentRecovery {
    public let drafts: [HubAttachmentDraft]
    public let incompleteCopies: [UUID]
    public let damagedCopies: [UUID]
}

/// Private, bounded outbox. IDs and immutable bytes survive response loss;
/// retries cannot substitute a different document or voice conversation.
public actor HubAttachmentStore {
    public static let maximumBytes = 200_000_000
    private let root: URL
    private let capacity: Int
    /// `capacity` counts every conversation together: drafts waiting in one chat must not block another.
    public init(root: URL, capacity: Int = 40) throws {
        self.root = root
        self.capacity = capacity
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let attributes = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var directory = root; try directory.setResourceValues(values)
    }
    private func file(_ id: UUID, _ suffix: String) -> URL { root.appendingPathComponent(id.uuidString.lowercased() + suffix) }
    private func readRegular(_ url: URL, maximum: Int) throws -> Data {
        var url = url; url.removeAllCachedResourceValues()
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
        guard (attributes.fileSize ?? Int.max) <= maximum else { throw HubAttachmentError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var data = Data()
        while data.count <= maximum {
            let chunk = try handle.read(upToCount: min(65_536, maximum + 1 - data.count)) ?? Data()
            if chunk.isEmpty { break }; data.append(chunk)
        }
        guard !data.isEmpty, data.count <= maximum else { throw HubAttachmentError.tooLarge }
        return data
    }
    private func manifest(_ url: URL) throws -> HubAttachmentDraft {
        let value = try JSONDecoder().decode(HubAttachmentDraft.self, from: readRegular(url, maximum: 4096))
        guard value.id.uuidString.lowercased() + ".json" == url.lastPathComponent, value.bytes > 0, value.bytes <= Self.maximumBytes,
              HubVoiceAPI.validID(value.sessionID), HubVoiceAPI.validID(value.callID), !value.name.isEmpty,
              value.name.utf8.count <= 240, (try? HubServer(address: value.origin).origin.absoluteString) == value.origin else { throw HubAttachmentError.invalidFile }
        return value
    }
    public func drafts(server: HubServer, sessionID: String? = nil, callID: String? = nil) throws -> [HubAttachmentDraft] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try manifest($0) }
            .filter { $0.origin == server.origin.absoluteString && (sessionID == nil || $0.sessionID == sessionID) && (callID == nil || $0.callID == callID) }
    }
    /// Account-neutral local recovery, not permission to upload across servers.
    /// A damaged receipt never hides healthy copies or gets silently deleted.
    public func recovery() throws -> HubAttachmentRecovery {
        var drafts: [HubAttachmentDraft] = [], damaged: [UUID] = []
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), url.lastPathComponent == id.uuidString.lowercased() + ".json" else { continue }
            do { drafts.append(try manifest(url)) } catch { damaged.append(id) }
        }
        return HubAttachmentRecovery(drafts: drafts, incompleteCopies: try incompleteCopies(), damagedCopies: damaged)
    }
    public func discardDamagedCopy(_ id: UUID) throws {
        guard try recovery().damagedCopies.contains(id) else { throw HubAttachmentError.invalidFile }
        for suffix in [".json", ".bin"] {
            let url = file(id, suffix)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
    public func stage(source: URL, server: HubServer, sessionID: String, callID: String) throws -> HubAttachmentDraft {
        guard HubVoiceAPI.validID(sessionID), HubVoiceAPI.validID(callID) else { throw HubAttachmentError.wrongConversation }
        let name = source.lastPathComponent
        try admit(name)
        let id = UUID(), blob = file(id, ".bin")
        // Copied piece by piece: a large video must not have to fit in memory.
        let (bytes, hash) = try Self.copy(source, to: blob)
        let draft = HubAttachmentDraft(id: id, requestID: UUID(), origin: server.origin.absoluteString, sessionID: sessionID, callID: callID, name: name, bytes: bytes, sha256: hash)
        do { try JSONEncoder().encode(draft).write(to: file(id, ".json"), options: Self.options) }
        catch { try? FileManager.default.removeItem(at: blob); throw error }
        return draft
    }
    static var options: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        return .atomic
        #endif
    }
    /// Copies a regular file in pieces and returns its size and hash. Without a
    /// target it only measures; `skipping` leaves out that many first bytes.
    static func copy(_ source: URL, to target: URL?, appending: Bool = false, skipping: Int = 0, maximum: Int = maximumBytes) throws -> (Int, String) {
        // A URL remembers the size it saw first; a file that has changed since must be measured again.
        var source = source; source.removeAllCachedResourceValues()
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
        guard (1...maximum).contains((info.fileSize ?? 0) - skipping) else { throw HubAttachmentError.tooLarge }
        if let target, !appending {
            var attributes: [FileAttributeKey: Any] = [:]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            guard FileManager.default.createFile(atPath: target.path, contents: nil, attributes: attributes) else { throw HubAttachmentError.unavailable }
        }
        do {
            let input = try FileHandle(forReadingFrom: source); defer { try? input.close() }
            let output = try target.map { try FileHandle(forWritingTo: $0) }; defer { try? output?.close() }
            _ = try output?.seekToEnd()
            try input.seek(toOffset: UInt64(skipping))
            var hash = SHA256(), total = 0
            while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                total += chunk.count
                guard total <= maximum else { throw HubAttachmentError.tooLarge }
                hash.update(data: chunk)
                try output?.write(contentsOf: chunk)
            }
            guard total > 0 else { throw HubAttachmentError.tooLarge }
            return (total, hash.finalize().map { String(format: "%02x", $0) }.joined())
        } catch {
            if let target, !appending { try? FileManager.default.removeItem(at: target) }
            throw error
        }
    }
    private func admit(_ name: String) throws {
        let existing = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        guard existing.filter({ $0.pathExtension == "bin" }).count < capacity else { throw HubAttachmentError.full }
        guard !name.isEmpty, name.utf8.count <= 240, !name.contains("/"), !name.contains("\\"), !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw HubAttachmentError.invalidFile }
    }
    /// The private copy, for a preview. It is never changed.
    public func location(_ draft: HubAttachmentDraft) -> URL { file(draft.id, ".bin") }
    /// One piece of a copy, for sending it in parts. The hash is checked by HUB at the end.
    public func part(_ draft: HubAttachmentDraft, from offset: Int, count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file(draft.id, ".bin")); defer { try? handle.close() }
        guard Int(try handle.seekToEnd()) == draft.bytes, offset >= 0, offset < draft.bytes else { throw HubAttachmentError.invalidFile }
        try handle.seek(toOffset: UInt64(offset))
        let data = try handle.read(upToCount: min(count, draft.bytes - offset)) ?? Data()
        guard !data.isEmpty else { throw HubAttachmentError.invalidFile }
        return data
    }
    public func stage(data: Data, name: String, server: HubServer, sessionID: String, callID: String, id: UUID = UUID(), requestID: UUID = UUID()) throws -> HubAttachmentDraft {
        guard HubVoiceAPI.validID(sessionID), HubVoiceAPI.validID(callID) else { throw HubAttachmentError.wrongConversation }
        guard !data.isEmpty, data.count <= Self.maximumBytes else { throw HubAttachmentError.tooLarge }
        if FileManager.default.fileExists(atPath: file(id, ".json").path) {
            let old = try JSONDecoder().decode(HubAttachmentDraft.self, from: readRegular(file(id, ".json"), maximum: 4096))
            guard old.origin == server.origin.absoluteString, old.sessionID == sessionID, old.callID == callID,
                  old.requestID == requestID, old.name == name, old.sha256 == Self.digest(data) else { throw HubAttachmentError.wrongConversation }
            _ = try bytes(old, server: server, sessionID: sessionID, callID: callID)
            return old
        }
        guard !FileManager.default.fileExists(atPath: file(id, ".bin").path) else { throw HubAttachmentError.invalidFile }
        try admit(name)
        let draft = HubAttachmentDraft(id: id, requestID: requestID, origin: server.origin.absoluteString, sessionID: sessionID, callID: callID, name: name, bytes: data.count, sha256: Self.digest(data))
        let blob = file(draft.id, ".bin")
        try data.write(to: blob, options: Self.options)
        do { try JSONEncoder().encode(draft).write(to: file(draft.id, ".json"), options: Self.options) }
        catch { try? FileManager.default.removeItem(at: blob); throw error }
        return draft
    }
    public func bytes(_ draft: HubAttachmentDraft, server: HubServer, sessionID: String, callID: String) throws -> Data {
        guard draft.origin == server.origin.absoluteString, draft.sessionID == sessionID, draft.callID == callID else { throw HubAttachmentError.wrongConversation }
        let saved = try JSONDecoder().decode(HubAttachmentDraft.self, from: readRegular(file(draft.id, ".json"), maximum: 4096))
        guard saved == draft else { throw HubAttachmentError.invalidFile }
        let data = try readRegular(file(draft.id, ".bin"), maximum: Self.maximumBytes)
        guard data.count == draft.bytes, Self.digest(data) == draft.sha256 else { throw HubAttachmentError.invalidFile }
        return data
    }
    /// Explicit local copy only. Keep the old owner/receipts intact, validate
    /// immutable source bytes, and allocate fresh receipts for the new owner.
    public func copy(_ draft: HubAttachmentDraft, server: HubServer, sessionID: String, callID: String) throws -> HubAttachmentDraft {
        let data = try bytes(draft, server: server, sessionID: draft.sessionID, callID: draft.callID)
        return try stage(data: data, name: draft.name, server: server, sessionID: sessionID, callID: callID)
    }
    public func discard(_ draft: HubAttachmentDraft) throws {
        // Only opaque files owned by this outbox; never touch the selected source.
        for suffix in [".json", ".bin"] {
            let url = file(draft.id, suffix)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
    /// A process can stop between writing payload and manifest, or between
    /// deleting those files. Preserve these copies until the user removes them;
    /// they must not occupy invisible capacity or be sent to an invented owner.
    public func incompleteCopies() throws -> [UUID] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).compactMap { url in
            guard url.pathExtension == "bin", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == id.uuidString.lowercased() + ".bin",
                  !FileManager.default.fileExists(atPath: file(id, ".json").path) else { return nil }
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
            return id
        }
    }
    public func discardIncompleteCopy(_ id: UUID) throws {
        guard try incompleteCopies().contains(id) else { throw HubAttachmentError.invalidFile }
        try FileManager.default.removeItem(at: file(id, ".bin"))
    }
    public static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
