import Foundation

/// What adding a whole archive did.
public struct HubKnowledgeArchiveTotals: Decodable, Equatable, Sendable {
    public let admitted: Int
    public let duplicates: Int
    public let skipped: Int
    public let queued: Int
    public let warnings: [String]
}

/// Repeated facts in "About you", found but not yet changed.
public struct HubProfileTidyPreview: Decodable, Equatable, Sendable {
    public struct Fact: Decodable, Equatable, Sendable {
        public let date: String
        public let text: String
    }
    public struct Group: Decodable, Equatable, Sendable {
        public let keep: Fact
        public let drop: [Fact]
    }
    public let previewHash: String
    public let facts: Int
    public let remove: Int
    public let groups: [Group]
}

/// One tidy-up that was applied, or taken back.
public struct HubProfileTidy: Decodable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let at: Double
    public let status: String
    public let removed: Int
    public var canUndo: Bool { status == "applied" }
}

/// What the owner reads before saved photos may leave the computer.
public enum HubPhotoConsent {
    public static func title(turkish: Bool) -> String {
        turkish ? "Fotoğrafları içindekilerle bul" : "Find photos by what they show"
    }

    public static func note(provider: String, automatic: Bool = true, turkish: Bool) -> String {
        let note = turkish
            ? "Açıkken HUB, kayıtlı fotoğraflarını (eskiler ve yeniler) ne gösterdiklerini yazması için \(provider) şirketine gönderir. Kapalıyken bunun için hiçbir fotoğraf gönderilmez."
            : "When this is on, HUB sends your saved photos, old and new, to \(provider) so its model can describe what they show. When it is off, no photo is sent for this."
        guard !automatic else { return note }
        return note + (turkish ? " Yalnızca Knowledge otomatik çalışırken kullanılır." : " It only works while Knowledge runs automatically.")
    }

    /// The app's own texts are English; this one also speaks the phone's Turkish.
    public static func prefersTurkish(_ languages: [String] = Locale.preferredLanguages) -> Bool {
        languages.first?.lowercased().hasPrefix("tr") ?? false
    }
}

public extension HubHomeKnowledge {
    /// The domain a picture or file is filed in, then the domains above it.
    func domainPath(of asset: Asset) -> [Domain] {
        var path: [Domain] = []
        var next = asset.domainId
        while let id = next, path.count < 6, !path.contains(where: { $0.id == id }),
              let domain = domains?.first(where: { $0.id == id && $0.status != "merged" }) {
            path.append(domain)
            next = domain.parentId
        }
        return path
    }
}

/// Follows an upload and refuses redirects, like every other HUB request.
private final class HubUploadWatcher: NSObject, URLSessionTaskDelegate {
    private let progress: @Sendable (Double) -> Void
    private var shown = -1

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let percent = Int(totalBytesSent * 100 / totalBytesExpectedToSend)
        guard percent != shown else { return }
        shown = percent
        progress(Double(percent) / 100)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension HubConversationAPI {
    /// The same limit as the host's. The file is sent from disk, never held in memory.
    public static let knowledgeArchiveUploadLimit = 4_000_000_000

    /// Sends an exported archive to HUB, where it stays private until its chats are added.
    public func stageKnowledgeArchive(file: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> HubKnowledgeArchivePreview {
        let filename = file.lastPathComponent
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, (1...Self.knowledgeArchiveUploadLimit).contains(bytes),
              filename.utf8.count <= 512, ["zip", "json", "html"].contains((filename as NSString).pathExtension.lowercased()),
              let encoded = filename.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw HubAttachmentError.invalidFile }
        var components = URLComponents(url: server.origin.appendingPathComponent("api/hub/memory"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "action", value: "preview-import")]
        guard let url = components.url else { throw HubAttachmentError.invalidResponse }
        // HUB reads the whole archive before it answers, so the quiet time after the last byte can be long.
        let quiet: TimeInterval = 30 * 60
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: quiet)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: url))
        for (key, value) in ["Accept": "application/json", "Content-Type": "application/octet-stream",
                             "x-hub-memory": "1", "x-hub-filename": encoded] { request.setValue(value, forHTTPHeaderField: key) }
        let config = session.configuration
        config.timeoutIntervalForRequest = quiet
        config.timeoutIntervalForResource = 12 * 60 * 60
        let upload = URLSession(configuration: config, delegate: HubUploadWatcher(progress: progress), delegateQueue: nil)
        defer { upload.finishTasksAndInvalidate() }
        let (data, response) = try await upload.upload(for: request, fromFile: file)
        guard let answer = response as? HTTPURLResponse, answer.url == url else { throw HubAttachmentError.invalidResponse }
        switch answer.statusCode {
        case 200: break
        case 300...399, 401, 403: throw HubAttachmentError.signInRequired
        default: throw HubAttachmentError.unavailable
        }
        guard answer.mimeType == "application/json", data.count <= 1_048_576 else { throw HubAttachmentError.invalidResponse }
        return try decodeArchivePreview(data, offset: 0)
    }

    /// Adds every chat of an archive. Without `learn` no model is used.
    public func admitWholeKnowledgeArchive(_ preview: HubKnowledgeArchivePreview, learn: Bool = false) async throws -> HubKnowledgeArchiveTotals {
        guard preview.state != "failed", Self.isScreenshotID(preview.previewHash) else { throw HubAttachmentError.invalidResponse }
        return try await care(["action": "start-import", "id": preview.id.uuidString.lowercased(),
                               "previewHash": preview.previewHash, "all": true, "learn": learn], timeout: 30 * 60)
    }

    /// Asks the Knowledge model which saved facts repeat each other. Changes nothing.
    public func previewProfileTidy() async throws -> HubProfileTidyPreview {
        let preview: HubProfileTidyPreview = try await care(["action": "profile-merge-preview"], timeout: 300)
        guard Self.isScreenshotID(preview.previewHash), preview.remove == preview.groups.reduce(0, { $0 + $1.drop.count }),
              preview.remove <= preview.facts else { throw HubAttachmentError.invalidResponse }
        return preview
    }

    public func applyProfileTidy(_ preview: HubProfileTidyPreview) async throws -> HubProfileTidy {
        try await care(["action": "profile-merge", "previewHash": preview.previewHash], timeout: 60)
    }

    public func undoProfileTidy(_ tidy: HubProfileTidy) async throws -> HubProfileTidy {
        let result: HubProfileTidy = try await care(["action": "profile-merge-undo", "id": tidy.id.uuidString.lowercased()], timeout: 60)
        guard result.id == tidy.id, !result.canUndo else { throw HubAttachmentError.invalidResponse }
        return result
    }

    /// The tidy-ups so far, newest first.
    public func profileTidies() async throws -> [HubProfileTidy] {
        struct Page: Decodable { let merges: [HubProfileTidy] }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"],
                                         query: [URLQueryItem(name: "view", value: "profile-merges")], operationTimeout: 60)
        return try JSONDecoder().decode(Page.self, from: data).merges.sorted { $0.at > $1.at }
    }

    private func care<Answer: Decodable>(_ command: [String: Any], timeout: TimeInterval) async throws -> Answer {
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"],
                                         body: JSONSerialization.data(withJSONObject: command), operationTimeout: timeout)
        return try JSONDecoder().decode(Answer.self, from: data)
    }
}
