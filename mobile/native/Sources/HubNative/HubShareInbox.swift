import Foundation
import Darwin

public struct HubSharedFile: Codable, Equatable {
    public let version: Int
    public let id: UUID
    public let name: String
    public let bytes: Int
    public let sha256: String
}

/// Unbound user-selected copies only: no origin, session, cookies or model keys.
/// Single-file atomic commits and an OS lock work across app/extension processes.
public actor HubShareInbox {
    public static let group = "group.com.mbaykam.hub"
    public static let maximumBytes = HubAttachmentStore.maximumBytes
    private let root: URL
    private let capacity: Int
    public static func appGroupInbox() throws -> HubShareInbox {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { throw HubAttachmentError.unavailable }
        return try HubShareInbox(root: base.appendingPathComponent("SharedFiles", isDirectory: true))
    }
    public init(root: URL, capacity: Int = 30) throws {
        self.root = root
        self.capacity = capacity
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let attributes = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
        var directory = root, values = URLResourceValues(); values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }
    private func locked<T>(_ action: () throws -> T) throws -> T {
        let descriptor = Darwin.open(root.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw HubAttachmentError.unavailable }
        defer { Darwin.close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw HubAttachmentError.unavailable }
        defer { flock(descriptor, LOCK_UN) }
        return try action()
    }
    private func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString.lowercased() + ".share") }
    /// What is saved, without reading the whole file: a shared video can be large.
    private func header(_ url: URL) throws -> (HubSharedFile, Int) {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw HubAttachmentError.invalidFile }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        let count = (try handle.read(upToCount: 4) ?? Data()).reduce(0) { ($0 << 8) | Int($1) }
        guard count > 0, count <= 4096, let data = try handle.read(upToCount: count), data.count == count else { throw HubAttachmentError.invalidFile }
        let item = try JSONDecoder().decode(HubSharedFile.self, from: data)
        guard item.version == 1, url.lastPathComponent == item.id.uuidString.lowercased() + ".share", Self.validName(item.name),
              item.bytes > 0, item.bytes <= Self.maximumBytes, info.fileSize == item.bytes + count + 4 else { throw HubAttachmentError.invalidFile }
        return (item, count + 4)
    }
    /// Keeps a shared file, copied piece by piece: a share extension has little memory.
    public func save(file source: URL, name: String) throws -> HubSharedFile {
        try locked {
            guard Self.validName(name) else { throw HubAttachmentError.invalidFile }
            guard try entries().count < capacity else { throw HubAttachmentError.full }
            let (bytes, hash) = try HubAttachmentStore.copy(source, to: nil)
            let item = HubSharedFile(version: 1, id: UUID(), name: name, bytes: bytes, sha256: hash)
            let head = try JSONEncoder().encode(item)
            var length = UInt32(head.count).bigEndian
            let temporary = root.appendingPathComponent(item.id.uuidString.lowercased() + ".new")
            do {
                try (withUnsafeBytes(of: &length) { Data($0) } + head).write(to: temporary, options: HubAttachmentStore.options)
                guard try HubAttachmentStore.copy(source, to: temporary, appending: true).1 == hash else { throw HubAttachmentError.invalidFile }
                try FileManager.default.moveItem(at: temporary, to: file(item.id))
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw error
            }
            return item
        }
    }
    /// A checked copy under its own name in a new temporary folder, which the caller removes.
    public func export(_ item: HubSharedFile) throws -> URL {
        try locked {
            let (saved, start) = try header(file(item.id))
            guard saved == item else { throw HubAttachmentError.invalidFile }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Shared-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let target = folder.appendingPathComponent(item.name)
            do {
                guard try HubAttachmentStore.copy(file(item.id), to: target, skipping: start).1 == item.sha256 else { throw HubAttachmentError.invalidFile }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return target
        }
    }
    private func decode(_ url: URL) throws -> (HubSharedFile, Data) {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              (info.fileSize ?? Int.max) <= Self.maximumBytes + 4100 else { throw HubAttachmentError.invalidFile }
        let value = try Data(contentsOf: url)
        guard value.count >= 5, value.count <= Self.maximumBytes + 4100 else { throw HubAttachmentError.invalidFile }
        let count = value.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard count > 0, count <= 4096, count + 4 < value.count else { throw HubAttachmentError.invalidFile }
        let item = try JSONDecoder().decode(HubSharedFile.self, from: value.subdata(in: 4..<(count + 4)))
        let bytes = value.subdata(in: (count + 4)..<value.count)
        guard item.version == 1, url.lastPathComponent == item.id.uuidString.lowercased() + ".share",
              Self.validName(item.name), item.bytes == bytes.count, bytes.count <= Self.maximumBytes,
              item.sha256 == HubAttachmentStore.digest(bytes) else { throw HubAttachmentError.invalidFile }
        return (item, bytes)
    }
    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 240 && !name.contains("/") && !name.contains("\\") && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    private func entries() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.pathExtension == "share" }
    }
    public func list() throws -> [HubSharedFile] { try locked { try entries().compactMap { try? header($0).0 } } }
    public func save(_ bytes: Data, name: String) throws -> HubSharedFile {
        try locked {
            guard !bytes.isEmpty, bytes.count <= Self.maximumBytes else { throw HubAttachmentError.tooLarge }
            guard Self.validName(name) else { throw HubAttachmentError.invalidFile }
            guard try entries().count < capacity else { throw HubAttachmentError.full }
            let item = HubSharedFile(version: 1, id: UUID(), name: name, bytes: bytes.count, sha256: HubAttachmentStore.digest(bytes))
            let header = try JSONEncoder().encode(item)
            var length = UInt32(header.count).bigEndian
            var data = withUnsafeBytes(of: &length) { Data($0) }; data.append(header); data.append(bytes)
            var options: Data.WritingOptions = .atomic
            #if os(iOS)
            options.insert(.completeFileProtectionUntilFirstUserAuthentication)
            #endif
            try data.write(to: file(item.id), options: options)
            return item
        }
    }
    public func bytes(_ item: HubSharedFile) throws -> Data {
        try locked { let (saved, bytes) = try decode(file(item.id)); guard saved == item else { throw HubAttachmentError.invalidFile }; return bytes }
    }
    public func remove(_ item: HubSharedFile) throws {
        try locked { let (saved, _) = try header(file(item.id)); guard saved == item else { throw HubAttachmentError.invalidFile }; try FileManager.default.removeItem(at: file(item.id)) }
    }
}
