import Foundation

/// A file kept in a channel's folder on the PC (sub-channels' files included).
public struct HubChannelFile: Decodable, Identifiable, Equatable {
    public let path: String
    public let name: String
    public let bytes: Int
    public let modifiedAt: Double
    /// The channel (or sub-channel) the file belongs to.
    public let channelId: String
    public var id: String { path }
    public var modified: Date { Date(timeIntervalSince1970: modifiedAt / 1000) }

    public init(path: String, name: String, bytes: Int, modifiedAt: Double, channelId: String) {
        self.path = path; self.name = name; self.bytes = bytes; self.modifiedAt = modifiedAt; self.channelId = channelId
    }
}

public struct HubChannelFileContent: Decodable {
    public let name: String
    public let bytes: Int
    public let sha256: String
    public let data: String

    public var content: Data? { Data(base64Encoded: data) }
}

public struct HubChannelNode: Identifiable {
    public let channel: HubProject
    /// 0 for a top-level channel, 1 for its sub-channels, and so on.
    public let depth: Int
    public var id: String { channel.id }
}

public extension HubProjectsSnapshot {
    /// Channels in list order: each top-level channel by name, its sub-channels
    /// right under it. `depth` is 0 for a top-level channel.
    var channelTree: [HubChannelNode] {
        let ids = Set(projects.map(\.id))
        var children: [String: [HubProject]] = [:]
        for project in projects {
            let parent = project.parentId.flatMap { ids.contains($0) ? $0 : nil } ?? ""
            children[parent, default: []].append(project)
        }
        var out: [HubChannelNode] = []
        func add(_ parent: String, depth: Int) {
            for child in (children[parent] ?? []).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                guard !out.contains(where: { $0.channel.id == child.id }) else { continue }
                out.append(HubChannelNode(channel: child, depth: depth))
                if depth < 4 { add(child.id, depth: depth + 1) }
            }
        }
        add("", depth: 0)
        return out
    }

    /// Every channel thread, Main's included: these are not old chats.
    var threadSessionIDs: Set<String> {
        Set(projects.compactMap(\.threadSessionId) + [main?.threadSessionId].compactMap { $0 })
    }
}

public extension HubConversationAPI {
    static let mainChannelID = "main"

    /// Opens a channel's one ongoing thread (HUB makes it the first time)
    /// and returns its session id.
    func openChannelThread(_ channelID: String) async throws -> (sessionID: String, snapshot: HubProjectsSnapshot) {
        let body = try JSONSerialization.data(withJSONObject: ["action": "openThread", "id": channelID])
        let data = try await requestData("api/hub/projects", headers: ["x-hub-projects": "1"], body: body, maxBytes: 8_388_608)
        let snapshot = try JSONDecoder().decode(HubProjectsSnapshot.self, from: data)
        guard let sessionID = snapshot.threadSessionId, HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        return (sessionID, snapshot)
    }

    /// Sends a message from Home into Main's thread and returns the thread.
    func sendToMain(_ draft: String) async throws -> String {
        _ = try promptText(draft)
        let sessionID: String
        do { sessionID = try await openChannelThread(Self.mainChannelID).sessionID }
        catch HubAttachmentError.signInRequired { throw HubChatSendError.signInRequired }
        catch { throw HubChatSendError.rejected }
        try Task.checkCancellation()
        try await sendChat(draft, sessionID: sessionID)
        return sessionID
    }

    /// Files in a channel's folder, newest first.
    func channelFiles(_ channelID: String) async throws -> [HubChannelFile] {
        struct Answer: Decodable { let files: [HubChannelFile] }
        let data = try await requestData("api/hub/channel-files", headers: ["x-hub-projects": "1", "x-hub-channel": channelID],
                                         maxBytes: 4_194_304)
        return try JSONDecoder().decode(Answer.self, from: data).files
    }

    /// One file of a channel, for opening on the phone.
    func channelFile(_ channelID: String, path: String) async throws -> HubChannelFileContent {
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw HubAttachmentError.invalidFile }
        let data = try await requestData("api/hub/channel-files", headers: ["x-hub-projects": "1", "x-hub-channel": channelID,
                                                                             "x-hub-channel-file": encoded],
                                         maxBytes: 30 * 1_048_576, operationTimeout: 60)
        return try JSONDecoder().decode(HubChannelFileContent.self, from: data)
    }
}
