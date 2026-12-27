import CryptoKit
import Foundation

public struct HubPCEntry: Decodable, Identifiable, Equatable {
    public let name: String
    public let path: String
    public let folder: Bool
    public let bytes: Int
    /// Milliseconds, as the PC says it.
    public let modified: Int
    public var id: String { path }
    public var date: Date { Date(timeIntervalSince1970: Double(modified) / 1_000) }
}

public struct HubPCOverview: Decodable, Equatable {
    public struct Place: Decodable, Identifiable, Equatable {
        public let name: String
        public let path: String
        public var id: String { path }
    }
    public struct Status: Decodable, Equatable {
        public let diskFree: Double?
        public let diskTotal: Double?
    }
    public let home: String
    public let places: [Place]
    public let recent: [HubPCEntry]
    public let status: Status

    /// Where files from the phone go unless a folder is open.
    public var arrivals: Place? { places.first { $0.name == "Downloads" } ?? places.first }
}

public struct HubPCFolder: Decodable, Equatable {
    public let path: String
    public let name: String
    public let entries: [HubPCEntry]
    public let total: Int
}

public struct HubPCClipboard: Decodable, Equatable {
    public let text: String
    public let cut: Bool

    /// The start of a text on one line, to show what was copied.
    public static func glimpse(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).prefix(12).joined(separator: " ")
        return line.count > 40 ? String(line.prefix(39)) + "…" : line
    }
}

/// Why the PC said no, in its own words.
public struct HubPCFailure: LocalizedError, Equatable {
    public let message: String
    init(answer: Data) {
        struct Answer: Decodable { let error: String }
        let text = (try? JSONDecoder().decode(Answer.self, from: answer))?.error ?? ""
        message = text.contains(" ") ? text : "Your PC could not do this right now. Try again."
    }
    public var errorDescription: String? { message }
}

public enum HubPCStep: Equatable {
    case moving(Double)
    /// No connection right now; it goes on by itself.
    case waiting
}

/// Moves a file in parts and goes on where it stopped after a lost connection.
struct HubPCMover {
    struct Received: Decodable, Equatable {
        let received: Int
        let done: Bool
        let name: String?
    }
    static let smallest = 131_072, largest = 8 * 1_024 * 1_024
    var size = 524_288
    var pause: UInt64 = 1_000_000_000
    var patience = 12
    private var failures = 0

    init(pause: UInt64 = 1_000_000_000) { self.pause = pause }

    /// Returns the name the file got on the PC.
    mutating func upload(total: Int, read: (Int, Int) async throws -> Data, post: (Int, Data) async throws -> Received,
                         step: (HubPCStep) async -> Void) async throws -> String? {
        var offset = 0
        await step(.moving(0))
        while true {
            try Task.checkCancellation()
            let bytes = try await read(offset, min(size, total - offset))
            guard let answer = try await attempt(step: step, { try await post(offset, bytes) }) else { continue }
            if answer.done { await step(.moving(1)); return answer.name }
            guard (0...total).contains(answer.received) else { throw HubAttachmentError.invalidResponse }
            offset = answer.received
            await step(.moving(total > 0 ? Double(offset) / Double(total) : 0))
        }
    }

    /// The PC decides how much one answer holds.
    mutating func download(total: Int, fetch: (Int) async throws -> Data, write: (Data) async throws -> Void,
                           step: (HubPCStep) async -> Void) async throws {
        var offset = 0
        await step(.moving(0))
        while offset < total {
            try Task.checkCancellation()
            guard let bytes = try await attempt(step: step, { try await fetch(offset) }) else { continue }
            guard !bytes.isEmpty, offset + bytes.count <= total else { throw HubAttachmentError.invalidResponse }
            try await write(bytes)
            offset += bytes.count
            await step(.moving(Double(offset) / Double(total)))
        }
        await step(.moving(1))
    }

    /// Nil when the connection failed and it is worth trying again.
    private mutating func attempt<Value>(step: (HubPCStep) async -> Void, _ work: () async throws -> Value) async throws -> Value? {
        let started = Date()
        do {
            let value = try await work()
            let seconds = Date().timeIntervalSince(started)
            if seconds < 2 { size = min(size * 2, Self.largest) } else if seconds > 8 { size = max(size / 2, Self.smallest) }
            failures = 0
            return value
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
        } catch HubAttachmentError.unavailable {}
        failures += 1
        size = max(size / 2, Self.smallest)
        guard failures < patience else { throw HubAttachmentError.unavailable }
        await step(.waiting)
        try await Task.sleep(nanoseconds: UInt64(min(failures, 15)) * pause)
        return nil
    }
}

public extension HubConversationAPI {
    private static let pc = "api/hub/pc", pcHeader = ["x-hub-pc": "1"]

    func pcOverview() async throws -> HubPCOverview {
        try JSONDecoder().decode(HubPCOverview.self, from: try await requestData(Self.pc, headers: Self.pcHeader))
    }

    func pcFolder(_ path: String) async throws -> HubPCFolder {
        try JSONDecoder().decode(HubPCFolder.self, from: try await requestData(Self.pc, headers: Self.pcHeader, query: [URLQueryItem(name: "path", value: path)]))
    }

    func pcClipboard() async throws -> HubPCClipboard {
        try JSONDecoder().decode(HubPCClipboard.self, from: try await requestData(Self.pc + "/clipboard", headers: Self.pcHeader))
    }

    func setPCClipboard(_ text: String) async throws {
        _ = try await requestData(Self.pc + "/clipboard", headers: Self.pcHeader, body: try JSONSerialization.data(withJSONObject: ["text": text]))
    }

    /// Writes the PC's file to `target`, which must not exist yet.
    func downloadPCFile(_ entry: HubPCEntry, to target: URL, step: (HubPCStep) async -> Void) async throws {
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw HubAttachmentError.full
        }
        let file = try FileHandle(forWritingTo: target)
        defer { try? file.close() }
        var mover = HubPCMover()
        try await mover.download(total: entry.bytes, fetch: { offset in
            try await requestData(Self.pc + "/file", headers: Self.pcHeader,
                                  query: [URLQueryItem(name: "path", value: entry.path), URLQueryItem(name: "offset", value: String(offset)),
                                          URLQueryItem(name: "modified", value: String(entry.modified))],
                                  mediaTypes: ["application/octet-stream"], maxBytes: HubPCMover.largest, operationTimeout: 90)
        }, write: { try file.write(contentsOf: $0) }, step: step)
    }

    /// Puts a file of the phone in a folder of the PC and returns its name
    /// there. The same `id` goes on with a file that was not finished.
    func uploadPCFile(_ source: URL, id: UUID, name: String, folder: String, step: (HubPCStep) async -> Void) async throws -> String {
        try await sendParts(of: source, id: id, name: name, to: Self.pc + "/file", headers: Self.pcHeader, folder: folder, step: step)
    }

    internal func sendParts(of source: URL, id: UUID, name: String, to path: String, headers: [String: String], folder: String?,
                            step: (HubPCStep) async -> Void) async throws -> String {
        let (total, hash) = try await Task.detached(priority: .userInitiated) { try Self.measure(source) }.value
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        let modified = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        var fixed = [URLQueryItem(name: "id", value: id.uuidString.lowercased()),
                     URLQueryItem(name: "name", value: Self.windowsName(name)), URLQueryItem(name: "total", value: String(total)),
                     URLQueryItem(name: "hash", value: hash)]
        if let folder { fixed.append(URLQueryItem(name: "folder", value: folder)) }
        if let modified { fixed.append(URLQueryItem(name: "modified", value: String(max(0, Int(modified.timeIntervalSince1970 * 1_000))))) }
        let query = fixed
        var mover = HubPCMover()
        let saved = try await mover.upload(total: total, read: { offset, count in
            try file.seek(toOffset: UInt64(offset))
            return try file.read(upToCount: count) ?? Data()
        }, post: { offset, bytes in
            let answer = try await requestData(path, headers: headers, query: query + [URLQueryItem(name: "offset", value: String(offset))],
                                               body: bytes, operationTimeout: 90, contentType: "application/octet-stream")
            return try JSONDecoder().decode(HubPCMover.Received.self, from: answer)
        }, step: step)
        return saved ?? name
    }

    /// Size and fingerprint, read piece by piece so a long video fits in memory.
    private static func measure(_ source: URL) throws -> (Int, String) {
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        var hash = SHA256(), total = 0
        while let piece = try file.read(upToCount: 1_048_576), !piece.isEmpty {
            hash.update(data: piece)
            total += piece.count
        }
        return (total, hash.finalize().map { String(format: "%02x", $0) }.joined())
    }

    /// The name with what Windows does not accept replaced.
    static func windowsName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "<>:\"/\\|?*").union(.controlCharacters)
        var clean = name.precomposedStringWithCanonicalMapping.components(separatedBy: bad).joined(separator: "-")
        while let last = clean.last, last == "." || last == " " { clean.removeLast() }
        while clean.first == "." || clean.first == " " { clean.removeFirst() }
        let kind = (clean as NSString).pathExtension
        if clean.count > 180 { clean = String(clean.prefix(180 - min(kind.count, 20) - 1)) + (kind.isEmpty ? "" : "." + kind.prefix(20)) }
        return clean.isEmpty ? "File from iPhone" : clean
    }
}
