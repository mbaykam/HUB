import Foundation

/// Uploading retains an original on HUB, but does not ask a model to process it.
/// The caller must separately confirm the owned voice share with a stable receipt.
public final class HubAttachmentAPI {
    private let server: HubServer
    private let cookies: () async -> [HTTPCookie]
    private let session: URLSession
    private struct Receipt: Decodable { let id: UUID; let name: String; let bytes: Int; let text: String?; let image: Bool? }
    public init(server: HubServer, configuration: URLSessionConfiguration = .ephemeral, cookies: @escaping () async -> [HTTPCookie]) {
        self.server = server; self.cookies = cookies
        let config = configuration.copy() as! URLSessionConfiguration
        HubAccessHeaders.apply(to: config, server: server)
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = 60; config.timeoutIntervalForResource = 120
        session = URLSession(configuration: config, delegate: HubNoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    public func upload(_ draft: HubAttachmentDraft, bytes: Data) async throws {
        _ = try await receipt(draft, bytes: bytes)
    }

    public func uploadVoicePhoto(_ jpeg: Data, sessionID: String, callID: String, uploadID: UUID) async throws {
        guard HubVoiceAPI.validID(callID), jpeg.starts(with: [0xff, 0xd8, 0xff]) else { throw HubAttachmentError.invalidFile }
        let draft = HubAttachmentDraft(id: uploadID, requestID: uploadID, origin: server.origin.absoluteString,
            sessionID: sessionID, callID: callID, name: "Camera.jpg", bytes: jpeg.count, sha256: HubAttachmentStore.digest(jpeg))
        let uploaded = try await receipt(draft, bytes: jpeg)
        guard uploaded.image == true else { throw HubAttachmentError.invalidResponse }
    }

    public func prepareChatFile(_ draft: HubAttachmentDraft, bytes: Data) async throws -> String {
        guard draft.callID == "text-composer" else { throw HubAttachmentError.wrongConversation }
        let value = try await receipt(draft, bytes: bytes)
        let id = draft.id.uuidString.lowercased()
        guard let text = value.text, text.utf8.count <= 262_144,
              text.contains("{HUB_ATTACHMENT:\(id)}") else { throw HubAttachmentError.invalidResponse }
        return text
    }

    private func receipt(_ draft: HubAttachmentDraft, bytes: Data) async throws -> Receipt {
        guard draft.origin == server.origin.absoluteString, HubVoiceAPI.validID(draft.sessionID),
              draft.bytes == bytes.count, bytes.count > 0, bytes.count <= 25_000_000,
              draft.sha256 == HubAttachmentStore.digest(bytes), !draft.name.isEmpty,
              draft.name.utf8.count <= 240 else { throw HubAttachmentError.invalidFile }
        var request = await self.request(draft, path: "api/hub/uploads")
        request.httpMethod = "POST"
        try Task.checkCancellation()
        let (data, response) = try await session.upload(for: request, from: bytes)
        guard let response = response as? HTTPURLResponse else { throw HubAttachmentError.invalidResponse }
        try Self.check(response.statusCode)
        guard response.mimeType == "application/json", data.count <= 262_144 else { throw HubAttachmentError.invalidResponse }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.id == draft.id, receipt.bytes == draft.bytes else { throw HubAttachmentError.invalidResponse }
        return receipt
    }

    private static func check(_ status: Int) throws {
        switch status {
        case 200: break
        case 300...399, 401, 403: throw HubAttachmentError.signInRequired
        case 404, 410: throw HubAttachmentError.callEnded
        case 413: throw HubAttachmentError.tooLarge
        default: throw HubAttachmentError.unavailable
        }
    }

    private func request(_ draft: HubAttachmentDraft, path: String) async -> URLRequest {
        let url = server.origin.appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: url))
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(String(server.origin.absoluteString.dropLast()), forHTTPHeaderField: "Origin")
        request.setValue("1", forHTTPHeaderField: "x-hub-upload")
        request.setValue(draft.id.uuidString.lowercased(), forHTTPHeaderField: "x-hub-upload-id")
        request.setValue(draft.sessionID, forHTTPHeaderField: "x-hub-session")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.setValue(draft.name.addingPercentEncoding(withAllowedCharacters: allowed), forHTTPHeaderField: "x-hub-file-name")
        return request
    }

    // MARK: Large files, in parts

    public enum Step: Equatable { case sending(Double), waiting }
    private struct Part: Decodable { let received: Int; let done: Bool }
    private enum PartError: Error { case olderHub, damaged }

    /// Sends a file in parts that grow with the speed of the connection. When
    /// the connection drops it asks HUB how much arrived and goes on from there;
    /// after about two minutes without any connection it gives up.
    /// Returns false when this HUB is too old to take parts.
    public func sendInParts(_ draft: HubAttachmentDraft, pause: UInt64 = 1_000_000_000,
                            read: (Int, Int) async throws -> Data, step: (Step) async -> Void) async throws -> Bool {
        guard draft.origin == server.origin.absoluteString, HubVoiceAPI.validID(draft.sessionID), draft.bytes > 0,
              draft.bytes <= HubAttachmentStore.maximumBytes else { throw HubAttachmentError.invalidFile }
        var offset = 0, size = 524_288, failures = 0, damaged = false, ask = false
        await step(.sending(0))
        while true {
            try Task.checkCancellation()
            var bytes: Data?
            if !ask { bytes = try await read(offset, size) }
            do {
                let started = Date()
                let answer = try await part(draft, offset: offset, bytes: bytes)
                if answer.done { await step(.sending(1)); return true }
                guard (0..<draft.bytes).contains(answer.received) else { throw HubAttachmentError.invalidResponse }
                if bytes != nil {
                    let seconds = Date().timeIntervalSince(started)
                    if seconds < 2 { size = min(size * 2, 4_194_304) } else if seconds > 8 { size = max(size / 2, 131_072) }
                }
                offset = answer.received; failures = 0; ask = false
                await step(.sending(Double(offset) / Double(draft.bytes)))
            } catch PartError.olderHub {
                return false
            } catch PartError.damaged {
                guard !damaged else { throw HubAttachmentError.invalidFile }
                damaged = true; offset = 0; ask = false
            } catch HubAttachmentError.unavailable {
                failures += 1; ask = true
            } catch is DecodingError {
                failures += 1; ask = true
            } catch let error as URLError {
                if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
                failures += 1; ask = true; size = max(size / 2, 131_072)
            }
            if failures > 0 {
                guard failures < 12 else { throw HubAttachmentError.unavailable }
                await step(.waiting)
                try await Task.sleep(nanoseconds: UInt64(min(failures, 15)) * pause)
            }
        }
    }

    /// One part, or without bytes the question how much HUB already has.
    private func part(_ draft: HubAttachmentDraft, offset: Int, bytes: Data?) async throws -> Part {
        var request = await self.request(draft, path: "api/hub/uploads/part")
        request.setValue(String(draft.bytes), forHTTPHeaderField: "x-hub-upload-total")
        request.setValue(draft.sha256, forHTTPHeaderField: "x-hub-upload-hash")
        request.setValue(String(offset), forHTTPHeaderField: "x-hub-upload-offset")
        request.timeoutInterval = 30
        let data: Data, response: URLResponse
        if let bytes {
            request.httpMethod = "POST"
            (data, response) = try await session.upload(for: request, from: bytes)
        } else {
            (data, response) = try await session.data(for: request)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw HubAttachmentError.unavailable }
        if status == 405 { throw PartError.olderHub }
        if status == 422 { throw PartError.damaged }
        if status == 409 { throw HubAttachmentError.wrongConversation }
        try Self.check(status)
        return try JSONDecoder().decode(Part.self, from: data)
    }

    /// Why HUB cannot read an uploaded file (a password, an old format), or nil.
    public func unreadableReason(_ draft: HubAttachmentDraft) async -> String? {
        struct Reading: Decodable { let reason: String? }
        var request = await self.request(draft, path: "api/hub/uploads/state")
        request.setValue("20", forHTTPHeaderField: "x-hub-upload-wait")
        request.timeoutInterval = 40
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Reading.self, from: data))?.reason.map { String($0.prefix(300)) }
    }
}
