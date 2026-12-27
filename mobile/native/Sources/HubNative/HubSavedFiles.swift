import Foundation

/// A file HUB keeps: sent in a chat, made by the assistant or added by hand.
public struct HubSavedFile: Codable, Identifiable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case picture, document, sound, video, code, app, other
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }
    public struct Chat: Codable, Equatable {
        public let id: String
        public let title: String
    }
    public let id: String
    public var name: String
    public let mediaType: String
    public let bytes: Int
    public let kind: Kind
    /// Milliseconds: when it was first sent, made or added.
    public let added: Int
    public let by: String?
    public let chat: Chat?
    /// When it was deleted; it can come back for a while.
    public var removed: Int?

    public var date: Date { Date(timeIntervalSince1970: Double(added) / 1_000) }

    /// Whole days until a deleted file is gone for good.
    public func daysLeft(of kept: Int, now: Date = Date()) -> Int {
        guard let removed else { return kept }
        let gone = Double(removed) / 1_000 + Double(kept) * 86_400
        return max(0, Int(((gone - now.timeIntervalSince1970) / 86_400).rounded(.up)))
    }
}

public struct HubSavedFiles: Codable, Equatable {
    public var files: [HubSavedFile]
    public var removed: [HubSavedFile]
    public let keptDays: Int

    public enum Order: String, CaseIterable { case newest, name, size }

    /// The files of one time, the newest time first.
    public struct Stretch: Identifiable, Equatable {
        public enum Time: Hashable { case today, yesterday, week, month(Date) }
        public let time: Time
        public let files: [HubSavedFile]
        public var id: Time { time }
    }

    public static func stretches(_ files: [HubSavedFile], now: Date = Date(), calendar: Calendar = .current) -> [Stretch] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        var order: [Stretch.Time] = [], found: [Stretch.Time: [HubSavedFile]] = [:]
        for file in files.sorted(by: { $0.added > $1.added }) {
            let time: Stretch.Time
            if file.date >= today { time = .today }
            else if file.date >= yesterday { time = .yesterday }
            else if file.date >= week { time = .week }
            else { time = .month(calendar.date(from: calendar.dateComponents([.year, .month], from: file.date)) ?? file.date) }
            if found[time] == nil { order.append(time) }
            found[time, default: []].append(file)
        }
        return order.map { Stretch(time: $0, files: found[$0] ?? []) }
    }

    public static func sorted(_ files: [HubSavedFile], by order: Order) -> [HubSavedFile] {
        switch order {
        case .newest: return files.sorted { $0.added > $1.added }
        case .name: return files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return files.sorted { $0.bytes > $1.bytes }
        }
    }
}

/// A file with the words that were looked for, and the place in it that has them.
public struct HubSavedFileHit: Decodable, Identifiable, Equatable {
    public let id: String
    public let text: String
}

public struct HubPCSearch: Decodable, Equatable {
    public let entries: [HubPCEntry]
    /// False when there was no time to look everywhere.
    public let complete: Bool
}

public extension HubConversationAPI {
    private static let files = "api/hub/files", filesHeader = ["x-hub-files": "1"]
    private static let folders = "api/hub/pc", foldersHeader = ["x-hub-pc": "1"]

    func savedFiles() async throws -> HubSavedFiles {
        try JSONDecoder().decode(HubSavedFiles.self, from: try await requestData(Self.files, headers: Self.filesHeader, maxBytes: 16_000_000))
    }

    func searchSavedFiles(_ words: String) async throws -> [HubSavedFileHit] {
        struct Answer: Decodable { let found: [HubSavedFileHit] }
        let data = try await requestData(Self.files + "/search", headers: Self.filesHeader, query: [URLQueryItem(name: "q", value: String(words.prefix(200)))])
        return try JSONDecoder().decode(Answer.self, from: data).found
    }

    /// A small JPEG. A file without a picture is refused, not empty.
    func savedFilePicture(_ id: String) async throws -> Data {
        try await requestData(Self.files + "/picture", headers: Self.filesHeader, query: [URLQueryItem(name: "id", value: id)], mediaTypes: ["image/jpeg"])
    }

    func pcPicture(_ path: String) async throws -> Data {
        try await requestData(Self.folders + "/picture", headers: Self.foldersHeader, query: [URLQueryItem(name: "path", value: path)], mediaTypes: ["image/jpeg"])
    }

    /// Writes the file to `target`, which must not exist yet.
    func downloadSavedFile(_ file: HubSavedFile, to target: URL, step: (HubPCStep) async -> Void) async throws {
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw HubAttachmentError.full
        }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var mover = HubPCMover()
        try await mover.download(total: file.bytes, fetch: { offset in
            try await requestData(Self.files + "/file", headers: Self.filesHeader,
                                  query: [URLQueryItem(name: "id", value: file.id), URLQueryItem(name: "offset", value: String(offset))],
                                  mediaTypes: ["application/octet-stream"], maxBytes: HubPCMover.largest, operationTimeout: 90)
        }, write: { try output.write(contentsOf: $0) }, step: step)
    }

    /// Adds a file of the phone to Files and returns the name it is kept under.
    func keepFile(_ source: URL, id: UUID, name: String, step: (HubPCStep) async -> Void) async throws -> String {
        try await sendParts(of: source, id: id, name: name, to: Self.files + "/file", headers: Self.filesHeader, folder: nil, step: step)
    }

    /// Returns the name it has now: the ending stays, whatever was typed.
    func renameSavedFile(_ id: String, to name: String) async throws -> String {
        try await renamed(Self.files, Self.filesHeader, ["action": "rename", "id": id, "name": name])
    }

    func removeSavedFiles(_ ids: [String]) async throws { try await changeFiles(Self.files, Self.filesHeader, ["action": "remove", "ids": ids]) }
    func restoreSavedFiles(_ ids: [String]) async throws { try await changeFiles(Self.files, Self.filesHeader, ["action": "restore", "ids": ids]) }

    // MARK: The PC's own folders

    func searchPC(_ words: String) async throws -> HubPCSearch {
        try JSONDecoder().decode(HubPCSearch.self, from: try await requestData(Self.folders + "/search", headers: Self.foldersHeader,
                                                                               query: [URLQueryItem(name: "q", value: String(words.prefix(200)))]))
    }

    func renamePCFile(_ path: String, to name: String) async throws -> String {
        try await renamed(Self.folders, Self.foldersHeader, ["action": "rename", "path": path, "name": name])
    }

    func makePCFolder(_ name: String, in path: String) async throws { try await changeFiles(Self.folders, Self.foldersHeader, ["action": "folder", "path": path, "name": name]) }

    /// Windows can bring them back from there.
    func recyclePCFiles(_ paths: [String]) async throws { try await changeFiles(Self.folders, Self.foldersHeader, ["action": "recycle", "paths": paths]) }

    private func renamed(_ place: String, _ headers: [String: String], _ command: [String: Any]) async throws -> String {
        struct Answer: Decodable { let name: String }
        return try JSONDecoder().decode(Answer.self, from: try await changeFiles(place, headers, command)).name
    }

    @discardableResult
    private func changeFiles(_ place: String, _ headers: [String: String], _ command: [String: Any]) async throws -> Data {
        try await requestData(place + "/change", headers: headers, body: try JSONSerialization.data(withJSONObject: command), operationTimeout: 60)
    }
}
