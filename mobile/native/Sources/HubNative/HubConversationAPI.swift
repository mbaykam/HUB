import Foundation

public struct HubConversationChoice: Codable, Equatable {
    public let sessionId: String
    public let title: String
    public let updatedAt: Double

    public init(sessionId: String, title: String, updatedAt: Double) {
        self.sessionId = sessionId
        self.title = title
        self.updatedAt = updatedAt
    }
}
public struct HubConversationCatalog: Decodable {
    public let conversations: [HubConversationChoice]
    public let hasMore: Bool
}

public struct HubChatBookmarks: Decodable {
    public let revision: Int
    public let sessionIds: [String]
}

public struct HubVoiceHistoryItem: Decodable, Identifiable {
    public let sessionId: String
    public let saved: Bool
    public let createdAt: Double
    public var id: String { sessionId }
}

public struct HubChatCharacterPicker: Decodable {
    public struct Character: Decodable, Identifiable {
        public let id: String
        public let name: String
        public let role: String
        public let model: String?
    }
    public let revision: Int
    public let selectedId: String
    /// The character actually answering right now (a voice call can differ from the selection).
    public let currentId: String?
    public let pending: Bool
    public let canSelect: Bool
    public let characters: [Character]
    /// The chat's normal model and the unrestricted one (HUB 1.10.21+).
    public let mainId: String?
    public let voiceId: String?
    public let unrestrictedId: String?
    /// The user's own modes and the one new chats start in (HUB 1.10.62+).
    public let modes: [HubMode]?
    public let defaultId: String?

    /// This chat is switched to an unrestricted model.
    public var unlocked: Bool { choices.contains { $0.id == selectedId && $0.unrestricted } }

    /// Whether `id` is both chosen and actually answering.
    public func isAnswering(_ id: String) -> Bool { selectedId == id && (currentId ?? selectedId) == id }

    /// A short, typical refusal at the start of a reply, in English or Turkish.
    public static func looksLikeRefusal(_ text: String) -> Bool {
        let head = String(text.prefix(400)).lowercased()
        let phrases = ["i can't help", "i cannot help", "i can’t help", "i can't assist", "i cannot assist", "i can’t assist",
                       "i won't", "i won’t", "i'm not able to", "i’m not able to", "i am not able to", "i'm unable to", "i’m unable to",
                       "i can't provide", "i can’t provide", "i cannot provide", "i must decline", "i can't do that", "i can’t do that",
                       "against my guidelines", "i'm sorry, but i", "i’m sorry, but i",
                       "yardımcı olamam", "yardımcı olamıyorum", "bunu yapamam", "bunu yapamıyorum", "bu konuda yardım", "maalesef bu"]
        return phrases.contains { head.contains($0) }
    }
}

/// Gmail connection and email drafts the assistant prepared (HUB 1.10.21+).
public struct HubMailState: Decodable, Equatable {
    public struct Draft: Decodable, Equatable, Identifiable {
        public let id: String
        /// The account it should be sent from, when the user has several.
        public let from: String?
        public let to: String
        public let cc: String
        public let subject: String
        public let body: String
        public let mailto: String
    }
    public let configured: Bool
    public let address: String?
    /// Every connected Gmail account (HUB 1.10.22+).
    public let accounts: [String]?
    public let drafts: [Draft]?

    public var connected: [String] { accounts ?? address.map { [$0] } ?? [] }
}

/// A helper's work, read-only (HUB 1.10.21+).
public struct HubHelperWork: Decodable, Equatable {
    public struct Entry: Decodable, Equatable, Identifiable {
        public let kind: String
        public let title: String?
        public let detail: String?
        public let failed: Bool?
        public let text: String?
        public let at: Double
        public var id: String { "\(at)-\(kind)-\(title ?? "")-\(text?.prefix(24) ?? "")" }
    }
    public let sessionId: String
    public let title: String
    public let brief: String
    public let running: Bool
    public let outcome: String
    public let entries: [Entry]
}

public struct HubHomeWork: Decodable, Equatable {
    public struct Item: Decodable, Equatable {
        public let title: String?
        public let running: Bool
        public let completed: Bool
        public let failed: Bool
        public let stopped: Bool
        public let origin: String?
        public let updatedAt: Double
        /// The chat that started this helper.
        public let parentId: String?
        /// While running: the tool in use now, and when this turn began (HUB 1.10.26+).
        public let doing: String?
        public let since: Double?
    }
    public let byId: [String: Item]

    /// Without the chats HUB keeps for itself, such as checking in or tidying up.
    public var shown: [String: Item] { byId.filter { !$0.key.hasPrefix("hub-") } }

    /// A helper started from a chat, for its card.
    public struct Helper: Identifiable, Equatable {
        public enum State: Equatable { case running, done, failed, stopped }
        public let id: String
        public let title: String
        public let state: State
        public let updatedAt: Double
    }

    /// The helpers a chat started, newest first.
    public func helpers(of sessionID: String) -> [Helper] {
        byId.compactMap { id, item -> Helper? in
            guard item.parentId == sessionID else { return nil }
            let state: Helper.State = item.running ? .running : item.failed ? .failed : item.stopped ? .stopped : .done
            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Helper(id: id, title: title?.isEmpty == false ? title! : "Helper", state: state, updatedAt: item.updatedAt)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }
}

public struct HubHomeKnowledge: Decodable, Equatable, Sendable {
    public enum SearchScope: String { case all, brain, archive }
    public struct Node: Decodable, Equatable, Sendable {
        public let id: String
        public let kind: String?
        public let title: String?
    }
    public struct Edge: Decodable, Equatable, Sendable {
        public let source: String
        public let target: String
    }
    public struct Domain: Decodable, Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let parentId: String?
        public let status: String
        public let createdAt: Double?
    }
    public struct Membership: Decodable, Equatable, Sendable {
        public let nodeId: String
        public let domainId: String
    }
    /// A picture or file from a chat (HUB 1.10.28+), linked to the chats it came from.
    public struct Asset: Decodable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let kind: String
        public let conversationIds: [String]
        /// The domain it is filed in, when HUB knows one.
        public var domainId: String? = nil
    }
    public struct Similarity: Decodable, Equatable, Sendable {
        public let source: String
        public let target: String
        public let score: Double
    }
    public struct Communities: Decodable, Equatable, Sendable {
        public struct Group: Decodable, Equatable, Sendable {
            public let id: String
            public let label: String
            public let memberIds: [String]
        }
        public let groups: [Group]
    }
    public let nodes: [Node]
    public let edges: [Edge]
    public let domains: [Domain]?
    public let memberships: [Membership]?
    public let similarities: [Similarity]?
    public let communityCandidates: Communities?
    /// Pictures and files from chats (HUB 1.10.28+), for the graph only.
    public var assets: [Asset]? = nil
    /// The user's own notes (Notes), shown in Knowledge as their own section (HUB 1.10.32+).
    public struct MyNote: Decodable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let folder: String
        public let updatedAt: Double
        public let pinned: Bool
    }
    public var myNotes: [MyNote]? = nil
    /// The library review (HUB 1.10.32+): a plan waiting for the user and the last change made.
    public struct Library: Decodable, Equatable, Sendable {
        public struct Plan: Decodable, Equatable, Identifiable, Sendable {
            public let id: String
            public let at: Double
            public let note: String
            public let changes: [String]
        }
        public struct Last: Decodable, Equatable, Sendable {
            public let at: Double
            public let status: String
            public let note: String
            public let changes: [String]
        }
        public let approved: Bool
        public let plan: Plan?
        public let last: Last?
    }
    public var library: Library? = nil

    public func neighborhood(of id: String) -> HubHomeKnowledge? {
        guard nodes.contains(where: { $0.id == id }) else { return nil }
        var members: Set<String> = [id]
        for edge in edges {
            if edge.source == id { members.insert(edge.target) }
            if edge.target == id { members.insert(edge.source) }
        }
        return subgraph(members: members)
    }

    public func graphForDomain(_ id: String) -> HubHomeKnowledge? {
        if id == HubKnowledgeLayout.archiveID {
            return subgraph(members: Set(nodes.filter { $0.kind == "conversation" }.map(\.id)))
        }
        guard let domains, domains.contains(where: { $0.id == id && $0.status != "merged" }) else { return nil }
        let children = Dictionary(grouping: domains.filter { $0.status != "merged" }, by: \.parentId)
        var included: Set<String> = [id]
        var frontier = [id]
        while let parent = frontier.popLast() {
            for child in children[parent] ?? [] where included.insert(child.id).inserted { frontier.append(child.id) }
        }
        let notes = Set(nodes.filter { $0.kind != "conversation" }.map(\.id))
        let members = Set((memberships ?? []).filter { included.contains($0.domainId) }.map(\.nodeId)).intersection(notes)
        return subgraph(members: members, domainIDs: included)
    }

    private func subgraph(members: Set<String>, domainIDs: Set<String> = []) -> HubHomeKnowledge {
        let localNodes = nodes.filter { members.contains($0.id) }
        let known = Set(localNodes.map(\.id))
        return HubHomeKnowledge(
            nodes: localNodes,
            edges: edges.filter { known.contains($0.source) && known.contains($0.target) },
            domains: domains,
            memberships: memberships?.filter { known.contains($0.nodeId) },
            similarities: similarities?.filter { known.contains($0.source) && known.contains($0.target) },
            communityCandidates: nil,
            assets: assets?.filter { $0.conversationIds.contains(where: known.contains) || $0.domainId.map(domainIDs.contains) == true }
        )
    }
}

public struct HubKnowledgeDomains: Decodable {
    public struct Domain: Decodable, Identifiable {
        public let id: String
        public let title: String
        public let parentId: String?
        public let aliases: [String]
        public let status: String
    }
    public struct Note: Decodable, Identifiable {
        public let id: String
        public let title: String
        public let chars: Int?
    }
    public struct Operation: Decodable { public let type: String }
    public struct Proposal: Decodable, Identifiable {
        public let id: String
        public let status: String
        public let operation: Operation
        public let evidence: String
    }
    public struct Audit: Decodable, Identifiable {
        public let id: String
        public let at: Double
        public let actor: String
        public let operations: [Operation]
        public let undone: Bool?
    }
    public struct Preview: Decodable, Identifiable {
        public let revision: Int
        public let previewHash: String
        public let proposal: Proposal
        public let stale: Bool
        public let affectedRecords: Int
        public let before: [Domain]
        public let after: [Domain]
        public var id: String { proposal.id }
    }
    public struct SourceExcerpt: Decodable {
        public let nodeId: String
        public let title: String
        public let hash: String
        public let start: Int
        public let end: Int
        public let totalChars: Int
        public let content: String
        public let nextOffset: Int?
    }
    public struct OrganizationReceipt: Decodable {
        public let queued: Int
        public let automatic: Bool
    }
    public struct SuggestedGroups: Decodable {
        public struct Coverage: Decodable {
            public let complete: Bool
            public let consideredRecords: Int
            public let totalRecords: Int
        }
        public struct Group: Decodable, Identifiable {
            public let id: String
            public let label: String
            public let count: Int
        }
        public let inputHash: String
        public let coverage: Coverage
        public let total: Int
        public let groups: [Group]
        public let nextOffset: Int?
    }
    public struct SuggestedSources: Decodable {
        public let id: String
        public let total: Int
        public let nodes: [Note]
        public let nextOffset: Int?
        public let inputHash: String
    }
    public let revision: Int
    public let maxActiveDomains: Int
    public let domains: [Domain]
    public let memberships: [HubHomeKnowledge.Membership]
    public let nodes: [Note]
    public let proposals: [Proposal]?
    public let history: [Audit]?

    public enum Change {
        case create(title: String, aliases: [String], parent: String?)
        case edit(id: String, title: String, aliases: [String], parent: String?)
        case activate(id: String, active: Bool)
        case membership(note: String, domain: String, assigned: Bool)
        case merge(id: String, into: String)
        case split(id: String, groups: [SplitGroup], deactivateSource: Bool)

        public struct SplitGroup {
            public let title: String
            public let noteIDs: [String]

            public init(title: String, noteIDs: [String]) {
                self.title = title
                self.noteIDs = noteIDs
            }
        }

        fileprivate var operations: [[String: Any]] {
            switch self {
            case .create(let title, let aliases, let parent):
                var operation: [String: Any] = ["type": "create", "ref": "new-domain", "title": title, "aliases": aliases]
                if let parent { operation["parentId"] = parent }
                return [operation]
            case .edit(let id, let title, let aliases, let parent):
                var reparent = ["type": "reparent", "id": id]
                if let parent { reparent["parentId"] = parent }
                return [["type": "rename", "id": id, "title": title, "aliases": aliases], reparent]
            case .activate(let id, let active):
                return [["type": "status", "id": id, "status": active ? "active" : "inactive"]]
            case .membership(let note, let domain, let assigned):
                return [["type": assigned ? "assign" : "unassign", "nodeId": note, "domainId": domain]]
            case .merge(let id, let target):
                return [["type": "merge", "id": id, "targetId": target]]
            case .split(let id, let groups, let deactivateSource):
                let values = groups.enumerated().map { index, group -> [String: Any] in
                    ["ref": "new-split-\(index)", "title": group.title, "nodeIds": group.noteIDs]
                }
                return [["type": "split", "id": id, "groups": values, "deactivateSource": deactivateSource]]
            }
        }
    }
}

public struct HubKnowledgeBackups: Decodable {
    public struct Copy: Decodable, Identifiable {
        public let id: UUID
        public let at: Double
        public let records: Int
        public let bytes: Int64
        public let path: String
    }
    /// Present while organization work saved in a restored copy is paused
    /// until the owner has reviewed the Knowledge AI settings.
    public struct RestoreHold: Decodable, Equatable {
        public let queued: Int
        public let mode: String
        public let provider: String
        public let model: String
    }
    public let items: [Copy]
    public let total: Int
    public let nextOffset: Int?
    public let storage: String
    public let incompleteCopies: Int?
    public let restoreHold: RestoreHold?
}

public struct HubKnowledgeRestoredCopy: Decodable {
    public let vault: String
    public let root: String
    public let backgroundWork: String
    public let activated: Bool
}

public struct HubKnowledgeArchive: Decodable, Identifiable {
    public let id: UUID
    public let filename: String
    public let state: String
    public let conversations: Int
}

public struct HubKnowledgeArchivePage: Decodable {
    public let batches: [HubKnowledgeArchive]
    public let nextOffset: Int?
}

public struct HubKnowledgeArchivePreview: Decodable {
    public struct Prices: Decodable {
        public let inputPrice: Double
        public let outputPrice: Double
    }
    public struct Record: Decodable, Identifiable {
        public let id: String
        public let title: String
        public let messages: Int
        public let channel: String
        public let status: String
        public let estimatedCalls: Int?
        public let inputBytes: Int?
        public var canAdmit: Bool { ["new", "withdrawn", "interrupted"].contains(status) }
    }
    public let id: UUID
    public let filename: String
    public let state: String
    public let error: String?
    public let conversations: Int
    public let messages: Int?
    public let admitted: Int
    public let records: [Record]
    public let previewHash: String
    public let nextOffset: Int?
    public let warnings: [String]
    public let prices: Prices?
}

public struct HubKnowledgeArchiveMessages: Decodable {
    public struct Message: Decodable {
        public let role: String
        public let text: String
        public let truncated: Bool
        public let at: Double?
    }
    public let id: String
    public let title: String
    public let messages: [Message]
    public let total: Int
    public let nextOffset: Int?
}

public struct HubKnowledgeArchiveAdmission: Decodable {
    public let admitted: Int
    public let duplicates: Int
    public let queued: Int
    public let warnings: [String]?
}

public struct HubKnowledgeArchiveWithdrawal: Decodable {
    public let withdrawn: Int
    public let domainReviewRequired: [String]?
}

public struct HubKnowledgeActivity: Decodable {
    public struct Entry: Decodable, Identifiable {
        public struct Change: Decodable {
            public let kind: String?
            public let action: String
            public let title: String
            public let id: String?
            public let targetId: String?
        }
        public struct Failure: Decodable {
            public let message: String
            public let phase: String?
            public let code: String?
        }
        public struct Attempt: Decodable {
            public let attempt: Int
            public let status: String
            public let startedAt: Double?
            public let finishedAt: Double?
            public let reason: String?
            public let error: Failure?
        }
        public struct Source: Decodable {
            public let channel: String
            public let recordId: String?
            public let sessionId: String?
        }
        public let id: String
        public let status: String
        public let outcome: String?
        public let updatedAt: Double
        public let startedAt: Double?
        public let finishedAt: Double?
        public let retryAt: Double?
        public let attempts: Int?
        public let previousAttempts: [Attempt]?
        public let reason: String?
        public let error: Failure?
        public let changes: [Change]
        public let warnings: [String]
        public let source: Source?
    }
    public let state: String
    public let enabled: Bool
    public let total: Int?
    public let lastStartedAt: Double?
    public let lastFinishedAt: Double?
    public let entries: [Entry]
    public let nextOffset: Int?
    public let historyNotice: String
}

extension HubKnowledgeActivity.Entry {
    /// What Knowledge AI did, in short: the note it worked on, what it linked
    /// that note to and why, where it filed it, and its tags.
    public struct Summary: Equatable {
        public struct Link: Equatable { public let target: String; public let why: String?; public let targetId: String? }
        public var subject: String?
        public var links: [Link] = []
        public var placedIn: [String] = []
        public var tags: [String] = []
        public var notes: [String] = []
        public var insight: String?
    }

    public var summary: Summary {
        var value = Summary()
        for change in changes {
            switch change.kind ?? "" {
            case "link", "assignment":
                // "Source → Target · why" (the why only on links).
                let parts = change.title.components(separatedBy: " → ")
                let source = parts.count > 1 ? parts[0].trimmingCharacters(in: .whitespaces) : nil
                let rest = parts.count > 1 ? parts.dropFirst().joined(separator: " → ") : change.title
                let pieces = rest.components(separatedBy: " · ")
                let target = pieces[0].trimmingCharacters(in: .whitespaces)
                if value.subject == nil, let source, !source.isEmpty { value.subject = source }
                if change.kind == "assignment" {
                    if !target.isEmpty, !value.placedIn.contains(target) { value.placedIn.append(target) }
                } else if !target.isEmpty {
                    let why = pieces.count > 1 ? pieces.dropFirst().joined(separator: " · ").trimmingCharacters(in: .whitespaces) : nil
                    value.links.append(.init(target: target, why: why?.isEmpty == true ? nil : why, targetId: change.targetId))
                }
            case "domain": value.placedIn.append(change.title)
            case "tag": value.tags.append(change.title)
            case "note": value.notes.append(change.title)
            case "reflection": if value.insight == nil { value.insight = change.title }
            default: break
            }
        }
        if value.subject == nil { value.subject = value.notes.first }
        return value
    }
}

public struct HubKnowledgeCurationReview: Decodable {
    public struct Source: Decodable {
        public let content: String
        public let channel: String?
    }
    public struct Plan: Decodable {
        public final class DomainChange: Decodable {
            public struct SplitGroup: Decodable {
                public let title: String
                public let nodeIds: [String]
            }
            public let type: String
            public let title: String?
            public let id: String?
            public let domainId: String?
            public let targetId: String?
            public let nodeId: String?
            public let parentId: String?
            public let status: String?
            public let aliases: [String]?
            public let groups: [SplitGroup]?
            public let deactivateSource: Bool?
            public let operation: DomainChange?
            public let evidence: String?
        }
        public struct Relation: Decodable {
            public let targetId: String
            public let label: String
            public let evidence: String
        }
        public struct Reflection: Decodable {
            public let scope: String
            public let observation: String
            public let evidence: String
        }
        public struct ProfileSuggestion: Decodable {
            public let target: String
            public let text: String
            public let evidence: String
        }
        public struct Memory: Decodable {
            public let title: String
            public let category: String
            public let evidence: String
        }
        public let decision: String
        public let reason: String
        public let tags: [String]
        public let domainOps: [DomainChange]?
        public let relations: [Relation]?
        public let reflections: [Reflection]?
        public let profileSuggestions: [ProfileSuggestion]?
        public let memories: [Memory]?
    }
    public let source: Source
    public let plan: Plan
    public let stale: Bool
    public let reviewHash: String
}

public struct HubKnowledgeProfileReview: Decodable {
    public struct Suggestion: Decodable, Identifiable {
        public let id: String
        public let target: String
        public let text: String
        public let evidence: String
        public let status: String
        public let at: Double
        public let conversationId: String?
    }
    public struct Reflection: Decodable, Identifiable {
        public let id: String
        public let scope: String
        public let observation: String
        public let evidence: String
        public let at: Double
        public let conversationId: String?
    }
    public enum Decision: String { case approve, reject, undo }
    public let suggestions: [Suggestion]
    public let reflections: [Reflection]
}

public struct HubKnowledgeNote: Decodable {
    public struct Source: Decodable, Identifiable {
        public struct Evidence: Decodable {
            public let quote: String
            public let occurredAt: Double?
        }
        public let id: String
        public let completedAt: Double
        public let channel: String
        public let conversationId: String?
        public let reason: String?
        public let evidence: Evidence?
    }
    public let id: String
    public let title: String
    public let content: String
    public let hash: String?
    public let kind: String?
    public let protected: Bool?
    public let backlinks: [HubHomeKnowledge.Node]?
    public let links: [HubHomeKnowledge.Node]?
    public let sources: [Source]?
    /// For a HUB chat archive: the chat it came from, to show its pictures.
    public let sessionId: String?
    /// For a brain note: the chats it was learned from (HUB 1.10.23+).
    public let sourceSessions: [String]?

    /// Chats whose pictures belong with this record.
    public var pictureSessions: [String] {
        var seen = Set<String>()
        return ([sessionId].compactMap { $0 } + (sourceSessions ?? [])).filter { seen.insert($0).inserted }
    }
}

public struct HubKnowledgeOriginalSource: Decodable {
    public let id: String
    public let content: String
    public let assets: [HubKnowledgeAsset]?
    public let urls: [String]?
}

public struct HubKnowledgeAsset: Decodable, Identifiable {
    public let id: String
    public let name: String
    public let mediaType: String
    public let bytes: Int
}

public struct HubKnowledgeAssetReceipt: Decodable {
    public let asset: HubKnowledgeAsset
    public let note: HubKnowledgeNote?
}

public struct HubKnowledgeRelationship: Decodable, Identifiable {
    public struct Citation: Decodable {
        public let sourceId: String
        public let quote: String
        public let role: String?
    }
    public let id: String
    public let predicate: String
    public let scope: String
    public let interpretation: Bool
    public let evidence: [Citation]
    public let node: HubHomeKnowledge.Node?
}

public struct HubKnowledgeNeighborhood: Decodable {
    public let recordId: String
    public let total: Int
    public let items: [HubKnowledgeRelationship]
    public let nextCursor: String?
}

public struct HubKnowledgeConnectionPath: Decodable {
    public let sourceId: String
    public let targetId: String
    public let found: Bool
    public let complete: Bool
    public let meaning: String
    public let nodes: [HubHomeKnowledge.Node]
    public let relations: [HubKnowledgeRelationship]
}

public struct HubKnowledgeSourceEvidence: Decodable {
    public struct Excerpt: Decodable { public let text: String }
    public let citation: HubKnowledgeRelationship.Citation
    public let sourceTitle: String
    public let version: String
    public let excerpt: Excerpt?
}

public struct HubChatMessage: Identifiable, Codable {
    public struct Photo: Codable, Identifiable {
        public let attachmentId: String
        public let name: String?
        public let bytes: Int
        public let mediaType: String
        public var id: String { attachmentId }
    }
    public let id: String
    public let role: String
    public let text: String
    public let turn: Int?
    public let photos: [Photo]
    /// When the message was written (milliseconds since 1970), where HUB says.
    public var at: Double? = nil

    /// The message's day, for a thread's day dividers.
    public var date: Date? { at.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

public struct HubChatCommand: Decodable, Identifiable {
    public struct Input: Decodable {
        public let hint: String
        public let images: Bool?
    }
    public let name: String
    public let description: String
    public let input: Input?
    public var id: String { name }

    public static func leadingName(in text: String) -> String? {
        guard let token = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\r\n" }).first,
              text.hasPrefix("/"), token.hasPrefix("/") else { return nil }
        let name = String(token.dropFirst())
        return name.range(of: #"^[a-z][a-z0-9_-]*\z"#, options: .regularExpression) == nil ? nil : name
    }
}

public struct HubChatSkill: Decodable, Identifiable {
    public let name: String
    public let description: String
    public var id: String { name }
}

public struct HubKnowledgeSkillCatalog: Decodable {
    public struct Skill: Decodable, Identifiable {
        public let id: String
        public let name: String
        public let title: String
        public let description: String
        public let requiredTools: [String]
        public let hash: String
        public let content: String?
        /// Newer HUB only: a line for the user, something to try, where the
        /// skill comes from, whether it is on, its symbol, and for one that
        /// comes with HUB whether it is still the original.
        public let summary: String?
        public let example: String?
        public let group: String?
        public let enabled: Bool?
        public let icon: String?
        public let original: Bool?
    }
    public struct Issue: Decodable {
        public let name: String
        public let reason: String
    }
    public let skills: [Skill]
    public let issues: [Issue]?
}

public struct HubKnowledgeSkillDraft: Encodable, Equatable {
    public var name: String
    public var title: String
    public var description: String
    public var content: String
    public var requiredTools: [String]
    public var summary: String
    public var example: String
    public let expectedHash: String?

    public init(skill: HubKnowledgeSkillCatalog.Skill? = nil) {
        name = skill?.name ?? ""
        title = skill?.title ?? ""
        description = skill?.description ?? ""
        content = skill?.content ?? ""
        requiredTools = skill?.requiredTools ?? []
        summary = skill?.summary ?? ""
        example = skill?.example ?? ""
        expectedHash = skill?.hash
    }

    static func validName(_ name: String) -> Bool {
        name.utf8.count <= 80 && name.range(of: #"\A[a-z0-9]+(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil
    }

    public func encode(to encoder: Encoder) throws {
        enum Key: String, CodingKey { case name, title, description, summary, example, content, requiredTools, expectedHash }
        var fields = encoder.container(keyedBy: Key.self)
        try fields.encode(name, forKey: .name)
        try fields.encode(title, forKey: .title)
        // Pasted text can carry invisible control characters, which HUB refuses.
        let clean = description.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\r" || $0 == "\t" }
        try fields.encode(String(String.UnicodeScalarView(clean)), forKey: .description)
        try fields.encode(summary, forKey: .summary)
        try fields.encode(example, forKey: .example)
        try fields.encode(content, forKey: .content)
        try fields.encode(requiredTools, forKey: .requiredTools)
        if let expectedHash { try fields.encode(expectedHash, forKey: .expectedHash) }
        else { try fields.encodeNil(forKey: .expectedHash) }
    }
}

public struct HubChatCommandReceipt: Decodable {
    public struct Outcome: Decodable {
        public enum Kind: String, Decodable { case success, error }
        public let kind: Kind
        public let text: String?
    }
    public let commandId: String
    public let result: Outcome
}

public struct HubQueuedChatMessage: Decodable, Equatable, Identifiable {
    public enum Placement: String, Decodable { case queued, steering, context }
    private struct Message: Decodable, Equatable {
        struct Block: Decodable, Equatable {
            let type: String
            let text: String?
        }
        let content: [Block]
    }
    public let id: String
    public let placement: Placement
    private let message: Message

    public var text: String {
        HubSentFiles.shown(message.content.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n"))
    }
    /// A message with files cannot be edited as text: that would lose them.
    public var canEdit: Bool {
        !message.content.isEmpty && message.content.allSatisfy { $0.type == "text" && $0.text != nil && HubSentFiles.split($0.text ?? "").names.isEmpty }
    }
}

public enum HubChatQueueAction {
    case edit(String)
    case remove
    case steer
}

public struct HubChatInvalidation: Codable, Equatable {
    public let start: Int
    public let end: Int

    fileprivate func contains(_ sequence: Int) -> Bool { sequence >= start && sequence < end }
}

public struct HubChatSnapshot: Codable {
    public let messages: [HubChatMessage]
    public let hasMore: Bool
    public let running: Bool
    public let partial: String
    public let failure: String?
    public let lastTurnEndSequence: Int?
    public let lastTurnWasStopped: Bool
    public let latestScreenshotSequence: Int?
    public let sentFiles: [HubChatSentFile]
    public let historyCursor: Int?
    public let firstSequence: Int?
    public let activity: [HubChatActivity]
    public let title: String?
    public let model: HubChatModelSelection?
    public let usageByTurn: [Int: HubChatTurnUsage]
    /// Live surface replacements can remove rows outside the opening window.
    /// Optional for compatibility with caches written before tombstone support.
    public var invalidations: [HubChatInvalidation]? = nil
    /// What the model is thinking in the step still running, when it shares it.
    public var thinking: String? = nil

    public var latestUserMessageID: String? { messages.last(where: { $0.role == "user" })?.id }
    public var latestMessageTurn: Int? {
        messages.last(where: { $0.role == "user" || $0.role == "assistant" })?.turn
    }
}

public struct HubChatTurnUsage: Codable {
    public private(set) var recordedResponses = 0
    public private(set) var input = 0
    public private(set) var output = 0
    public private(set) var cacheRead = 0
    public private(set) var cacheWrite = 0

    fileprivate mutating func add(_ receipt: HubChatStreamFrame.Entry.Event.Payload.Usage) {
        guard let input = receipt.inputTokens, let output = receipt.outputTokens,
              (0...1_000_000_000).contains(input), (0...1_000_000_000).contains(output) else { return }
        recordedResponses += 1
        self.input += input
        self.output += output
        if let value = receipt.cacheReadTokens, (0...1_000_000_000).contains(value) { cacheRead += value }
        if let value = receipt.cacheWriteTokens, (0...1_000_000_000).contains(value) { cacheWrite += value }
    }

    public func combining(_ other: HubChatTurnUsage) -> HubChatTurnUsage {
        var combined = self
        combined.recordedResponses += other.recordedResponses
        combined.input += other.input
        combined.output += other.output
        combined.cacheRead += other.cacheRead
        combined.cacheWrite += other.cacheWrite
        return combined
    }
}

public struct HubChatModelSelection: Codable, Equatable {
    public let provider: String
    public let model: String
    public let reasoningEffort: String?
}

public struct HubChatModels: Decodable {
    public struct Provider: Decodable, Identifiable {
        public struct Model: Decodable, Identifiable {
            public struct Reasoning: Decodable {
                public struct Effort: Decodable, Identifiable {
                    public let id: String
                    public let name: String
                    public let description: String?
                }
                public let efforts: [Effort]
                public let defaultEffort: String?
            }
            public let id: String
            public let name: String
            public let description: String?
            public let reasoning: Reasoning?
            /// Combined request and response tokens, when the provider says.
            public let contextWindow: Int?
            public let defaultMaxTokens: Int?
            public let inputModalities: [String]?

            public var acceptsImages: Bool { inputModalities?.contains("image") == true }
            public var canReason: Bool { reasoning?.efforts.contains { $0.id != "off" && $0.id != "none" } == true }
        }
        public let id: String
        public let name: String
        public let models: [Model]
    }
    public struct Failure: Decodable, Identifiable {
        public let id: String
        public let name: String
    }
    public let groups: [Provider]
    public let failures: [Failure]
    /// The model a chat uses when nothing else was picked.
    public let defaultSelection: HubChatModelSelection?

    private enum CodingKeys: String, CodingKey {
        case groups, failures
        case defaultSelection = "default"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        groups = try values.decode([Provider].self, forKey: .groups)
        failures = try values.decodeIfPresent([Failure].self, forKey: .failures) ?? []
        defaultSelection = try? values.decodeIfPresent(HubChatModelSelection.self, forKey: .defaultSelection)
    }

    /// "200K" style token counts for compact labels.
    public static func tokens(_ value: Int) -> String {
        if value >= 1_000_000 {
            let millions = Double(value) / 1_000_000
            return (millions.rounded() == millions ? String(Int(millions)) : String(format: "%.1f", millions)) + "M"
        }
        if value >= 1_000 { return String(Int((Double(value) / 1_000).rounded())) + "K" }
        return String(value)
    }
}

public struct HubChatHistoryPage {
    public let messages: [HubChatMessage]
    public let hasMore: Bool
    public let firstSequence: Int?
    public let activity: [HubChatActivity]
    public let usageByTurn: [Int: HubChatTurnUsage]
    public let sentFiles: [HubChatSentFile]
    public var invalidations: [HubChatInvalidation]? = nil
}

/// Older pages belong to one opening cursor and a unique in-flight request.
public struct HubChatHistoryWindow {
    public struct Request: Equatable {
        public let cursor: Int
        public let before: Int
        fileprivate let generation: Int
    }
    public private(set) var messages: [HubChatMessage] = []
    public private(set) var activity: [HubChatActivity] = []
    public private(set) var usageByTurn: [Int: HubChatTurnUsage] = [:]
    public private(set) var sentFiles: [HubChatSentFile] = []
    public private(set) var hasMore = false
    public private(set) var failed = false
    public private(set) var loading: Request?
    public private(set) var firstSequence: Int?
    public private(set) var restoring = false
    private var cursor: Int?
    private var restoreBefore: Int?
    private var invalidations: [HubChatInvalidation] = []
    private var generation = 0
    public init() {}

    public mutating func follow(_ snapshot: HubChatSnapshot, previous: HubChatSnapshot? = nil) {
        if cursor != snapshot.historyCursor {
            // Keep the reading surface intact while revalidating its old extent.
            // The new snapshot and each page replace their authoritative sequence range.
            let boundary = snapshot.hasMore ? (snapshot.firstSequence ?? Int.max) : 0
            let retained = Self.unique(messages + (previous?.messages ?? []))
                .filter { (Int($0.id) ?? Int.max) < boundary }
            let extent = [firstSequence, previous?.firstSequence].compactMap { $0 }.min()
            if let extent, extent < boundary { restoreBefore = min(restoreBefore ?? extent, extent) }
            messages = retained
            activity = Dictionary((activity + (previous?.activity ?? [])).map { ($0.sequence, $0) }, uniquingKeysWith: { _, new in new })
                .values.filter { $0.sequence < boundary }.sorted { $0.sequence < $1.sequence }
            sentFiles = Dictionary((sentFiles + (previous?.sentFiles ?? [])).map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
                .values.filter { $0.sequence < boundary }.sorted { $0.sequence < $1.sequence }
            // Usage receipts are additive, so rebuild them from the new cut rather
            // than counting cached receipts again during reconciliation.
            usageByTurn = [:]
            firstSequence = snapshot.firstSequence
            hasMore = snapshot.hasMore
            failed = false; loading = nil; generation += 1
            cursor = snapshot.historyCursor
        }
        applyInvalidations((previous?.invalidations ?? []) + (snapshot.invalidations ?? []))
        settleRestore()
    }

    private mutating func applyInvalidations(_ ranges: [HubChatInvalidation]) {
        for range in ranges where range.start >= 0 && range.end > range.start && !invalidations.contains(range) {
            invalidations.append(range)
        }
        guard !invalidations.isEmpty else { return }
        let active = invalidations
        let removedTurns = Set(messages.filter { message in
            Int(message.id).map { sequence in active.contains { $0.contains(sequence) } } ?? false
        }.compactMap(\.turn))
        messages.removeAll { message in
            Int(message.id).map { sequence in active.contains { $0.contains(sequence) } } ?? false
        }
        activity.removeAll { entry in active.contains { $0.contains(entry.sequence) } }
        sentFiles.removeAll { file in active.contains { $0.contains(file.sequence) } }
        // Aggregated old usage cannot subtract one receipt safely. Rebuild the
        // affected turn from authoritative pages rather than display stale counts.
        usageByTurn = usageByTurn.filter { !removedTurns.contains($0.key) }
    }

    public static func unique(_ messages: [HubChatMessage]) -> [HubChatMessage] {
        Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            .values.sorted { (Int($0.id) ?? Int.max) < (Int($1.id) ?? Int.max) }
    }

    public func transcript(_ snapshot: HubChatSnapshot) -> HubChatSnapshot {
        guard cursor != nil else { return snapshot }
        return HubChatSnapshot(messages: Self.unique(messages + snapshot.messages), hasMore: hasMore,
            running: snapshot.running, partial: snapshot.partial, failure: snapshot.failure,
            lastTurnEndSequence: snapshot.lastTurnEndSequence, lastTurnWasStopped: snapshot.lastTurnWasStopped,
            latestScreenshotSequence: snapshot.latestScreenshotSequence, sentFiles: sentFiles + snapshot.sentFiles,
            historyCursor: snapshot.historyCursor, firstSequence: [firstSequence, snapshot.firstSequence, restoreBefore].compactMap { $0 }.min(),
            activity: activity + snapshot.activity, title: snapshot.title, model: snapshot.model,
            usageByTurn: usageByTurn.merging(snapshot.usageByTurn) { $0.combining($1) }, invalidations: invalidations)
    }

    public mutating func begin() -> Request? {
        guard loading == nil, hasMore, let cursor, let firstSequence,
              firstSequence > 0, cursor >= firstSequence else { return nil }
        generation += 1
        let request = Request(cursor: cursor, before: firstSequence, generation: generation)
        failed = false
        loading = request
        return request
    }

    @discardableResult
    public mutating func receive(_ page: HubChatHistoryPage, for request: Request) -> Bool {
        guard loading == request, cursor == request.cursor, firstSequence == request.before else { return false }
        guard page.firstSequence.map({ $0 >= 0 && $0 < request.before }) ?? !page.hasMore else {
            fail(request); return false
        }
        let lower = page.hasMore ? (page.firstSequence ?? 0) : 0
        messages = Self.unique(messages.filter { !(lower..<request.before).contains(Int($0.id) ?? Int.max) } + page.messages)
        activity = (activity.filter { !(lower..<request.before).contains($0.sequence) } + page.activity).sorted { $0.sequence < $1.sequence }
        sentFiles = (sentFiles.filter { !(lower..<request.before).contains($0.sequence) } + page.sentFiles).sorted { $0.sequence < $1.sequence }
        usageByTurn.merge(page.usageByTurn) { $0.combining($1) }
        applyInvalidations(page.invalidations ?? [])
        firstSequence = page.firstSequence
        hasMore = page.hasMore
        loading = nil
        settleRestore()
        return true
    }

    public mutating func fail(_ request: Request) {
        guard loading == request else { return }
        loading = nil; failed = true
    }
    public mutating func cancel(_ request: Request) {
        if loading == request { loading = nil }
    }
    private mutating func settleRestore() {
        if !hasMore { restoreBefore = nil }
        if let firstSequence, let restoreBefore, firstSequence <= restoreBefore { self.restoreBefore = nil }
        restoring = restoreBefore != nil
    }
}

public struct HubChatActivity: Identifiable, Codable {
    public let sequence: Int
    public let title: String
    public let detail: String?
    public let turn: Int?
    public let failed: Bool
    /// The pages a web search or research step found or read (HUB 1.10.49+).
    public var web: HubWebSources? = nil
    /// Things the assistant put on cards.
    public var results: [HubResultCard]? = nil
    /// A ready-made visual this step put beside the reply.
    public var visual: HubVisual? = nil
    /// A thread this step started for a piece of work.
    public var started: HubStartedThread? = nil
    /// The skill this step loaded.
    public var skill: HubUsedSkill? = nil
    /// Joins a tool's result to its call when several run at once.
    public var callID: String? = nil
    /// The picture the model got back, for example the PC screen after a step.
    public var photo: HubChatMessage.Photo? = nil
    /// The names of the buttons and fields on that screen, by their id.
    public var controls: [String: String]? = nil
    /// The reply went on with the second model of its mode here.
    public var switched: HubModelSwitch? = nil
    public var id: Int { sequence }

    static let retryingTitle = "Retrying model request"
    /// The title of the entry holding what the model thought in one step.
    public static let thinkingTitle = "Thinking"
    static let thinkingLimit = 20_000
}

/// What one web search or research step did, for the Sources list under a
/// reply: the searches, each page with its link, how many pages could not be
/// read, the time taken and roughly how many tokens the result cost.
public struct HubWebSources: Codable, Equatable {
    public struct Source: Codable, Equatable, Identifiable {
        public let n: Int
        public let title: String
        public let url: String
        public let site: String
        public var id: String { url }
    }
    public let queries: [String]
    public let sources: [Source]
    public let failed: Int
    public let elapsedMs: Int
    public let tokens: Int
    /// A plain search (titles and links) rather than pages that were read.
    public let search: Bool?
    /// Sites that refuse automatic reading (newer HUB only).
    public let blocked: [String]?

    public init(queries: [String], sources: [Source], failed: Int, elapsedMs: Int, tokens: Int, search: Bool? = nil, blocked: [String]? = nil) {
        self.blocked = blocked
        self.queries = queries; self.sources = sources; self.failed = failed
        self.elapsedMs = elapsedMs; self.tokens = tokens; self.search = search
    }

    /// Only web links, at most 40, with sane numbers.
    var validated: HubWebSources {
        let links = sources.filter { source in
            guard let url = URL(string: source.url), let scheme = url.scheme?.lowercased() else { return false }
            return scheme == "https" || scheme == "http"
        }
        return HubWebSources(queries: Array(queries.prefix(8)), sources: Array(links.prefix(40)), failed: max(0, failed),
                             elapsedMs: max(0, elapsedMs), tokens: max(0, tokens), search: search, blocked: blocked.map { Array($0.prefix(12)) })
    }

    /// One line for the activity list, e.g. "Read 6 pages in 14 s · about 3.1k tokens".
    public var summary: String {
        var parts: [String] = []
        if search == true { parts.append("Found \(sources.count) results") }
        else { parts.append("Read \(sources.count) \(sources.count == 1 ? "page" : "pages")" + (elapsedMs > 0 ? " in \(Self.seconds(elapsedMs))" : "")) }
        if failed > 0 { parts.append("\(failed) not readable" + (blocked?.first.map { " (refused by \($0))" } ?? "")) }
        return parts.joined(separator: " · ")
    }

    public static func seconds(_ milliseconds: Int) -> String {
        milliseconds < 10_000 ? String(format: "%.1f s", Double(milliseconds) / 1_000) : "\(Int((Double(milliseconds) / 1_000).rounded())) s"
    }

    /// Everything one turn searched and read, newest last, pages read once.
    public static func combined(_ entries: [HubChatActivity]) -> HubWebSources? {
        let steps = entries.compactMap(\.web)
        guard !steps.isEmpty else { return nil }
        let read = steps.filter { $0.search != true }
        // Pages actually read come first; search-only results only when nothing was read.
        let pool = read.isEmpty ? steps : read
        var seen: Set<String> = []
        let sources = pool.flatMap(\.sources).filter { seen.insert($0.url).inserted }
        return HubWebSources(queries: steps.flatMap(\.queries), sources: sources,
                             failed: pool.reduce(0) { $0 + $1.failed },
                             elapsedMs: steps.reduce(0) { $0 + $1.elapsedMs },
                             tokens: steps.reduce(0) { $0 + $1.tokens }, search: read.isEmpty ? true : nil,
                             blocked: pool.compactMap(\.blocked).flatMap { $0 }.isEmpty ? nil : pool.compactMap(\.blocked).flatMap { $0 })
    }
}

public struct HubChatScreenshot: Decodable, Identifiable {
    public let id: String
    public let name: String
    public let turn: Int
    /// Where in the conversation it was taken (HUB 1.10.19+), so it stays
    /// between the messages around it after the reply finishes.
    public let seq: Int?

    public init(id: String, name: String, turn: Int, seq: Int? = nil) {
        self.id = id; self.name = name; self.turn = turn; self.seq = seq
    }

    /// The assistant message an image follows: the last one of its turn sent
    /// before the image was taken. Nil means it comes before the turn's first
    /// message (or, without a position, after the turn's last message).
    public static func anchor(of screenshot: HubChatScreenshot, in messages: [HubChatMessage]) -> String? {
        let turnMessages = messages.filter { $0.role == "assistant" && $0.turn == screenshot.turn }
        guard let seq = screenshot.seq else { return turnMessages.last?.id }
        return turnMessages.last { (Int($0.id) ?? .max) < seq }?.id
    }
}

public struct HubConversationApp: Decodable, Identifiable {
    public let id: String
    public let name: String
    public let at: Double
}

public struct HubConversationAppDocument: Decodable {
    public let name: String
    public let document: String
}

public struct HubConversationFile: Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let bytes: Int
    public let sha256: String
}

/// A successful delivery receipt, not a tool-call claim or a mutable filename.
public struct HubChatSentFile: Identifiable, Equatable, Codable {
    public let file: HubConversationFile
    public let turn: Int
    public let sequence: Int
    public var id: String { file.id }

    public static func anchor(of receipt: HubChatSentFile, in messages: [HubChatMessage]) -> String? {
        let replies = messages.filter { $0.role == "assistant" && $0.turn == receipt.turn }
        return replies.last { (Int($0.id) ?? .max) < receipt.sequence }?.id ?? replies.first?.id
    }
}

public enum HubConversationFileError: Error { case versionUnavailable }

public struct HubChatPresentation: Decodable, Equatable, Identifiable {
    public enum Kind: String, Decodable { case html, vega, app }
    public let id: UUID
    public let title: String
    public let kind: Kind
    public let createdAt: Int64

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            title.utf16.count <= 120 && (0...9_007_199_254_740_991).contains(createdAt)
    }

    struct Summary: Decodable {
        let presentation: HubChatPresentation?

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            guard box.contains(.presentation) else { throw HubAttachmentError.invalidResponse }
            presentation = try box.decodeIfPresent(HubChatPresentation.self, forKey: .presentation)
            guard presentation?.isValid != false else { throw HubAttachmentError.invalidResponse }
        }

        private enum CodingKeys: String, CodingKey { case presentation }
    }

    static func decodeDocument(_ data: Data) throws -> String {
        struct Document: Decodable { let document: String }
        let html = try JSONDecoder().decode(Document.self, from: data).document
        guard html.hasPrefix("<!doctype html><html><head>"), html.utf16.count <= 3_000_000 else {
            throw HubAttachmentError.invalidResponse
        }
        return html
    }
}

public struct HubBrowserTab: Decodable, Equatable, Identifiable {
    public enum Owner: String, Decodable { case agent, human }
    public let sessionId: String
    public let ownerSessionId: String
    public let title: String
    public let url: String
    public let status: String
    public let owner: Owner
    public var id: String { "\(ownerSessionId)/\(sessionId)" }

    fileprivate var isValid: Bool {
        HubVoiceAPI.validID(sessionId) && HubVoiceAPI.validID(ownerSessionId) &&
            [title, url, status].allSatisfy { $0.utf16.count <= 8_192 }
    }
}

public struct HubBrowserFrame {
    public let tab: HubBrowserTab
    public let width: Int
    public let height: Int
    public let jpeg: Data
}

public struct HubChatPreferences {
    public enum Delivery: String, CaseIterable { case queue, steer }
    public enum Transcript: String, CaseIterable { case normal, compact }
    public enum Appearance: String, CaseIterable { case light, dark, system }
    public enum Language: String, CaseIterable { case en, zh }

    public let fontSize: Int
    public let busyEnter: Delivery
    public let transcript: Transcript
    public let appearance: Appearance
    public let interfaceLanguage: String?
    public var canSetLanguage: Bool { writable && revisions["locale"] != nil }
    public let writable: Bool
    fileprivate let revisions: [String: Int]

    public static let defaults = HubChatPreferences(fontSize: 14, busyEnter: .queue, transcript: .compact,
                                                     appearance: .dark, interfaceLanguage: nil, writable: false, revisions: [:])

    public enum Change {
        case fontSize(Int)
        case busyEnter(Delivery)
        case transcript(Transcript)
        case appearance(Appearance)
        case language(Language)

        fileprivate var field: (namespace: String, key: String, value: Any) {
            switch self {
            case .fontSize(let size): return ("ui-theme", "fontSize", size)
            case .busyEnter(let mode): return ("ui-conversation", "busyEnter", mode.rawValue)
            case .transcript(let mode): return ("ui-chat", "transcriptView", mode.rawValue)
            case .appearance(let mode): return ("ui-theme", "preference", mode.rawValue)
            case .language(let language): return ("locale", "preference", language.rawValue)
            }
        }
    }
}

public struct HubWorkspaceItem: Decodable, Identifiable {
    public let workspaceId: String
    public let path: String
    public let title: String
    public let sessionIds: [String]
    public var id: String { workspaceId }

    fileprivate var isValid: Bool {
        HubVoiceAPI.validID(id) && !path.isEmpty && path.utf8.count <= 32_768 &&
            !title.isEmpty && title.utf8.count <= 4_096 &&
            sessionIds.allSatisfy(HubVoiceAPI.validID) && Set(sessionIds).count == sessionIds.count
    }
}

/// A named group of chats with shared instructions and a shared note. HUB
/// keeps its files in a folder it creates on the PC; the phone never picks one.
/// A HUB project is a channel: Main sits above them all, and a channel
/// can hold sub-channels (parentId). Each channel has one ongoing thread.
public struct HubProject: Decodable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let folder: String
    public let instructions: String
    public let sessionIds: [String]
    public let note: String
    public var parentId: String? = nil
    public var threadSessionId: String? = nil
    /// Kept on top, or put away (HUB 1.10.30+).
    public var pinned: Bool? = nil
    public var archived: Bool? = nil

    public init(id: String, name: String, folder: String, instructions: String, sessionIds: [String], note: String,
                parentId: String? = nil, threadSessionId: String? = nil) {
        self.id = id; self.name = name; self.folder = folder
        self.instructions = instructions; self.sessionIds = sessionIds; self.note = note
        self.parentId = parentId; self.threadSessionId = threadSessionId
    }
}

public struct HubMainChannel: Decodable, Equatable {
    public var threadSessionId: String? = nil
    public init(threadSessionId: String? = nil) { self.threadSessionId = threadSessionId }
}

public struct HubProjectsSnapshot: Decodable {
    public let revision: Int
    public let projects: [HubProject]
    /// Main's own thread; Main has no folder of its own in this list.
    public var main: HubMainChannel? = nil
    /// Set when this answer opened (or found) a channel's thread.
    public var threadSessionId: String? = nil
}

public enum HubProjectChange {
    case create(name: String, parentID: String? = nil)
    case rename(id: String, name: String)
    case instructions(id: String, text: String)
    case note(id: String, text: String)
    case remove(id: String)
    case add(id: String, sessionID: String)
    case detach(sessionID: String)
    case pin(id: String, Bool)
    case archive(id: String, Bool)
    case order([String])

    var command: [String: Any] {
        switch self {
        case .create(let name, let parentID):
            var command: [String: Any] = ["action": "create", "name": name]
            command["parentId"] = parentID
            return command
        case .pin(let id, let pinned): return ["action": "pin", "id": id, "pinned": pinned]
        case .archive(let id, let archived): return ["action": "archive", "id": id, "archived": archived]
        case .order(let ids): return ["action": "order", "ids": ids]
        case .rename(let id, let name): return ["action": "rename", "id": id, "name": name]
        case .instructions(let id, let text): return ["action": "instructions", "id": id, "instructions": text]
        case .note(let id, let text): return ["action": "note", "id": id, "content": text]
        case .remove(let id): return ["action": "remove", "id": id]
        case .add(let id, let sessionID): return ["action": "add", "id": id, "sessionId": sessionID]
        case .detach(let sessionID): return ["action": "detach", "sessionId": sessionID]
        }
    }
}

public struct HubChatArtifacts: Decodable {
    public let screenshots: [HubChatScreenshot]
    public let artifacts: [HubConversationApp]?
    /// Photos shared in the chat's messages (HUB 1.10.22+).
    public let photos: [HubChatMessage.Photo]?
    /// Web photos the assistant showed in replies (HUB 1.10.23+).
    public struct ImageLink: Decodable, Equatable { public let url: String; public let alt: String }
    public let imageLinks: [ImageLink]?
}

public struct HubChatPhoto {
    public let name: String
    public let mediaType: String
    public let data: Data

    public init(name: String, mediaType: String, data: Data) {
        self.name = name
        self.mediaType = mediaType
        self.data = data
    }
}

public struct HubUsageSnapshot: Decodable {
    public struct Provider: Decodable {
        public struct RateLimit: Decodable, Identifiable {
            public struct Window: Decodable {
                public let remainingPercent: Double
                public let windowSeconds: Double
            }
            public let id: String
            public let name: String?
            public let windows: [Window]
        }
        public struct Credits: Decodable {
            public let unlimited: Bool
            public let balance: String?
        }
        public struct IndividualLimit: Decodable {
            public let limit: String
            public let used: String
            public let remaining: String
            public let remainingPercent: Double
        }
        public struct Account: Decodable {
            public let totalCredits: Double
            public let totalUsage: Double
        }
        public struct SpendingLimit: Decodable {
            public let amount: Double
            public let remaining: Double
            public let reset: String?
        }
        public struct SpeechPeriod: Decodable {
            public let costUsd: Double
            public let requests: Int
            public let inputAudioMs: Double
            public let outputAudioMs: Double
        }
        public struct SpeechModel: Decodable, Identifiable {
            public let id: String
            public let month: SpeechPeriod
        }
        public let state: String
        public let message: String?
        public let warning: String?
        public let rateLimits: [RateLimit]?
        public let credits: Credits?
        public let individualLimit: IndividualLimit?
        public let usage: Double?
        public let usageDaily: Double?
        public let usageWeekly: Double?
        public let usageMonthly: Double?
        public let limit: SpendingLimit?
        public let account: Account?
        public let isFreeTier: Bool?
        public let balance: Double?
        public let held: Double?
        public let available: Double?
        public let today: SpeechPeriod?
        public let last7Days: SpeechPeriod?
        public let month: SpeechPeriod?
        public let models: [SpeechModel]?
        /// Claude Code: subscription windows as of `observedAt`.
        public struct LimitWindow: Decodable, Identifiable {
            public let id: String
            public let usedPercent: Double
            public let resetsAt: Double?
            public let status: String?
        }
        public let observedAt: String?
        public let windows: [LimitWindow]?
    }
    public let updatedAt: String
    public let codex: Provider
    public let openRouter: Provider
    public let unlid: Provider
    public let soniox: Provider
    /// Missing from HUB hosts older than 1.10.12.
    public let claudeCode: Provider?
}

public struct HubWorkspaceTask: Decodable, Identifiable {
    public struct Run: Decodable, Identifiable {
        public let id: String
        public let sessionId: String
        public let at: Double
        public let status: String
        public let estimatedCost: Double
        public let summary: String?
        public let result: String?
        public let error: String?
    }
    public struct Approval: Decodable, Identifiable {
        public let id: String
        public let description: String
        public let tool: String
        public let status: String
        public let arguments: HubTaskArgument?
    }
    public struct Milestone: Decodable, Identifiable {
        public let id: String
        public let title: String
        public let status: String
    }
    public struct Checkpoint: Decodable {
        public let summary: String
        public let nextAction: String
        public let result: String?
    }
    public struct Evidence: Decodable, Identifiable {
        public let id: String
        public let kind: String
        public let label: String
        public let detail: String
        public let sha256: String?
        public let at: Double
    }
    public struct OutputFile: Decodable {
        public let name: String
        public let data: Data
        fileprivate let sha256: String
    }
    public let id: String
    public let title: String
    public let state: String
    public let status: String
    public let updatedAt: Double
    public let nextAt: Double?
    public let objective: String?
    public let prompt: String?
    public let revision: Int?
    public let reason: String?
    public let lastError: String?
    public let rounds: [Run]?
    public let runs: [Run]?
    public let plan: [Milestone]?
    public let approvals: [Approval]?
    public let checkpoint: Checkpoint?
    public let evidence: [Evidence]?
}

public enum HubTaskArgument: Decodable {
    case text(String), number(Double), boolean(Bool), object([String: HubTaskArgument]), array([HubTaskArgument]), null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(String.self) { self = .text(value) }
        else if let value = try? container.decode(Bool.self) { self = .boolean(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode([String: HubTaskArgument].self) { self = .object(value) }
        else { self = .array(try container.decode([HubTaskArgument].self)) }
    }

    public var displayText: String {
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    private var json: Any {
        switch self {
        case .text(let value): return value
        case .number(let value): return value
        case .boolean(let value): return value
        case .object(let value): return value.mapValues(\.json)
        case .array(let value): return value.map(\.json)
        case .null: return NSNull()
        }
    }
}

public enum HubWorkspaceTaskAction: String {
    case start, pause, resume, stop, archive, approve, deny, cancel
    case runOnce = "run-once"
    case resumeCredit = "resume-credit"
    case acceptResult = "accept-result"
}

public struct HubWorkspaceTasks {
    public let goals: [HubWorkspaceTask]
    public let routines: [HubWorkspaceTask]
    public let routinesRevision: Int?
}

public struct HubGoalEditorData {
    public struct Character: Decodable, Identifiable {
        public let id: String
        public let name: String
        public let route: HubChatModelSelection?
    }
    public struct Milestone: Codable, Equatable, Identifiable {
        public enum Status: String, Codable, CaseIterable { case pending, working, done }
        public let id: String
        public var title: String
        public var status: Status
        public var dependsOn: [String]
        public let evidence: [String]

        public init(title: String = "") {
            id = "milestone-\(UUID().uuidString.lowercased())"
            self.title = title
            status = .pending
            dependsOn = []
            evidence = []
        }
    }
    public struct WorkingHours: Codable, Equatable {
        public var start: Int
        public var end: Int
        public var days: [Int]
        public var timezone: String

        public init(start: Int = 540, end: Int = 1_080, days: [Int] = [1, 2, 3, 4, 5],
                    timezone: String = TimeZone.current.identifier) {
            self.start = start
            self.end = end
            self.days = days
            self.timezone = timezone
        }

        public var isValid: Bool {
            (0...1439).contains(start) && (0...1439).contains(end) && start != end && !days.isEmpty &&
            days.allSatisfy { (0...6).contains($0) } && TimeZone(identifier: timezone) != nil
        }
    }
    public struct Schedule: Codable, Equatable {
        public enum Recurrence: String, Codable { case `continue`, fresh }
        public enum Missed: String, Codable { case catchUp = "catch-up", skip }

        public var trigger: HubRoutineEditorData.Trigger
        public var recurrence: Recurrence
        public var missed: Missed

        private enum CodingKeys: String, CodingKey {
            case trigger, recurrence = "repeat", missed
        }
    }
    public struct Draft {
        public var title: String
        public var objective: String
        public var criteria: [String]
        public var characterID: String
        public var approach: String
        public var instructions: String
        public var humanApproval: Bool
        public var activeMinutes: Int
        public var knowledge: Bool
        public var browser: Bool
        public var maxRounds: Int?
        public var dailyRounds: Int?
        public var maxSteps: Int?
        public var maxOutputTokens: Int?
        public var dailyBudget: Double?
        public var totalBudget: Double?
        public var inputPrice: Double?
        public var outputPrice: Double?
        public var deadline: Date?
        public var recovery: String?
        public var helpers: [String]?
        public var fallbacks: [String]?
        public var verifierID: String?
        public var folders: [String]?
        public var files: [String]?
        public var writeFolders: [String]?
        public var tools: [String]?
        public var knowledgeOutput: Bool?
        public var milestones: [Milestone]?
        public var workingHours: WorkingHours?
        public var schedule: Schedule?
        public var notification: String?
    }
    public let draft: Draft
    public let characters: [Character]
    public let isResearch: Bool
    fileprivate let original: [String: Any]
    fileprivate let id: String?
    fileprivate let revision: Int
}

public struct HubRoutineEditorData {
    public struct Trigger: Codable, Equatable {
        public enum Kind: String, Codable, CaseIterable { case manual, once, interval, calendar, watch, event }
        public var kind: Kind = .once
        public var at: Int64?
        public var seconds: Int?
        public var hour: Int?
        public var minute: Int?
        public var days: [Int]?
        public var timezone: String?
        public var url: String?
        public var rule: String?
        public var value: String?
        public var jsonPath: String?
        public var fireOnFirst: Bool?
        public var event: String?
        public var path: String?
        public var operatorName: String?

        private enum CodingKeys: String, CodingKey {
            case kind, at, seconds, hour, minute, days, timezone, url, rule, value, jsonPath, fireOnFirst, event, path
            case operatorName = "operator"
        }
        public init(kind: Kind) { self.kind = kind }

        public func normalized() -> Self {
            var value = self
            if value.operatorName == "" { value.operatorName = nil }
            if value.jsonPath == "" { value.jsonPath = nil }
            if value.path == "" { value.path = nil }
            return value
        }
    }

    public struct Draft: Codable {
        public var title: String
        public var prompt: String
        public var characterId: String
        public var trigger: Trigger
        public var missed: String
        public var tools: [String]
        public var allowWrites: Bool
        public var maxOutputTokens: Int
        public var maxSteps: Int
        public var dailyMaxRuns: Int
        public var dailyBudget: Double
        public var inputPrice: Double
        public var outputPrice: Double
        public var notification: String
        public var sourceSessionId: String?
        public var goalId: String?

        fileprivate static func new(character: String) -> Self {
            var trigger = Trigger(kind: .once)
            trigger.at = Int64(Date().addingTimeInterval(3_600).timeIntervalSince1970 * 1_000)
            return Self(title: "", prompt: "", characterId: character, trigger: trigger, missed: "catch-up",
                        tools: ["web_search", "web_fetch", "camofox_search", "camofox_open", "camofox_snapshot", "camofox_close",
                                "hub_knowledge_search", "hub_knowledge_read"],
                        allowWrites: false, maxOutputTokens: 2_048, maxSteps: 3, dailyMaxRuns: 6,
                        dailyBudget: 0.2, inputPrice: 0.1, outputPrice: 0.5, notification: "pwa")
        }
    }

    public let draft: Draft
    public let characters: [HubGoalEditorData.Character]
    fileprivate let revision: Int
    fileprivate let id: String?
}

struct HubChatStreamFrame: Decodable {
    struct Entry: Decodable {
        struct Event: Decodable {
            struct Payload: Decodable {
                struct Block: Decodable {
                    let type: String
                    let text: String?
                    let attachment: HubChatMessage.Photo?
                    let toolCallId: String?
                    let isError: Bool?
                    let content: Inner?
                }
                /// What a tool gave back: its picture and its words. An
                /// unknown shape is skipped, never an error.
                struct Inner: Decodable {
                    private struct Item: Decodable { let type: String?; let attachment: HubChatMessage.Photo?; let text: String? }
                    private struct Lenient: Decodable {
                        let item: Item?
                        init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
                    }
                    let photo: HubChatMessage.Photo?
                    let text: String?
                    init(from decoder: Decoder) throws {
                        let items = (try? [Lenient](from: decoder)) ?? []
                        text = items.compactMap(\.item).first { $0.type == "text" }?.text
                        photo = items.compactMap(\.item).last { $0.type == "image" && $0.attachment != nil }?.attachment
                    }
                }
                struct Message: Decodable { let content: [Block]? }
                struct Source: Decodable { let kind: String; let plugin: String? }
                struct Metadata: Decodable {
                    let kind: String?
                    let name: String?
                    let bytes: Int?
                    let sha256: String?
                    /// A web search or research result (HUB 1.10.49+). Read
                    /// leniently: a malformed one is dropped, never the event.
                    let research: HubWebSources?
                    let results: [HubResultCard]?
                    let visual: HubVisual?
                    let started: HubStartedThread?
                    let skill: HubUsedSkill?
                    private enum Keys: String, CodingKey { case kind, name, bytes, sha256 }
                    init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: Keys.self)
                        kind = try? container.decodeIfPresent(String.self, forKey: .kind)
                        name = try? container.decodeIfPresent(String.self, forKey: .name)
                        bytes = try? container.decodeIfPresent(Int.self, forKey: .bytes)
                        sha256 = try? container.decodeIfPresent(String.self, forKey: .sha256)
                        research = kind == "hub-research" ? (try? HubWebSources(from: decoder))?.validated : nil
                        started = kind == "hub-thread" ? (try? HubStartedThread(from: decoder))?.valid : nil
                        skill = kind == "hub-skill" ? (try? HubUsedSkill(from: decoder))?.valid : nil
                        results = kind == "hub-results" ? (try? HubResultCard.List(from: decoder))?.cards : nil
                        visual = kind == "hub-visual" ? (try? HubVisual.Received(from: decoder))?.visual : nil
                    }
                }
                struct Chunk: Decodable {
                    let type: String
                    let index: Int?
                    let text: String?
                }
                struct Reason: Decodable {
                    let kind: String
                    let message: String?
                }
                struct RequestHeader: Decodable {
                    let system: String?
                    let config: HubChatModelSelection?
                }
                struct ToolError: Decodable { let name: String?; let code: String? }
                struct RetryFailure: Decodable { let message: String?; let code: String? }
                struct Usage: Decodable {
                    let inputTokens: Int?
                    let outputTokens: Int?
                    let cacheReadTokens: Int?
                    let cacheWriteTokens: Int?
                }
                let message: Message?
                let content: [Block]?
                let source: Source?
                let chunk: Chunk?
                let texts: [String]?
                let index: Int?
                let reason: Reason?
                let turn: Int?
                let meta: Metadata?
                let header: RequestHeader?
                let name: String?
                let callId: String?
                let arguments: String?
                let error: ToolError?
                let title: String?
                let usage: Usage?
                let args: String?
                let kind: String?
                let text: String?
                let retry: Int?
                let maxRetries: Int?
                let delayMs: Double?
                let failure: RetryFailure?
                let policyKey: String?
            }
            let type: String
            let seq: Int
            let message: HubChatMessage?
            let delta: (index: Int, text: String)?
            /// Live reasoning text from models that share their thinking.
            let thinking: (index: Int, text: String)?
            let failure: String?
            let wasStopped: Bool
            let announcesScreenshot: Bool
            let sentFile: HubChatSentFile?
            let activity: HubChatActivity?
            let replacement: Replacement?
            let title: String?
            let modelSelection: HubChatModelSelection?
            let modelRequest: HubChatModelSelection?
            let usage: (turn: Int, receipt: Payload.Usage)?

            struct Replacement: Decodable { let op: String; let start: Int; let end: Int }
            private enum CodingKeys: String, CodingKey { case type, seq, data, surfaceOp, time }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                type = try values.decode(String.self, forKey: .type)
                seq = try values.decode(Int.self, forKey: .seq)
                let payload = try? values.decode(Payload.self, forKey: .data)
                title = type == "session/title" ? payload?.title : nil
                modelSelection = type == "model/selection" ? (try? values.decode(HubChatModelSelection.self, forKey: .data)) : nil
                modelRequest = type == "request/header" ? payload?.header?.config : nil
                if type == "assistant/message", let turn = payload?.turn, let receipt = payload?.usage {
                    usage = (turn, receipt)
                } else {
                    usage = nil
                }
                replacement = try? values.decode(Replacement.self, forKey: .surfaceOp)
                if let chunk = payload?.chunk, chunk.type == "text-delta", let index = chunk.index, let text = chunk.text {
                    delta = (index, text)
                } else if type == "chunkrow/text-chunks", let index = payload?.index, let texts = payload?.texts {
                    delta = (index, texts.joined())
                } else {
                    delta = nil
                }
                if let chunk = payload?.chunk, chunk.type == "reasoning-delta", let index = chunk.index, let text = chunk.text {
                    thinking = (index, text)
                } else if type == "chunkrow/reasoning-chunks", let index = payload?.index, let texts = payload?.texts {
                    thinking = (index, texts.joined())
                } else {
                    thinking = nil
                }
                wasStopped = type == "turn/end" && payload?.reason?.kind == "aborted"
                failure = type == "turn/end" && payload?.reason?.kind == "error"
                    ? HubPlainFailure.text(payload?.reason?.message) : nil
                announcesScreenshot = type == "tool/result" && payload?.meta?.kind == "hub-screenshot"
                if type == "tool/result", let payload, payload.meta?.kind == "hub-file",
                   let result = payload.message?.content?.first, result.type == "tool-result", result.isError == false,
                   let callID = result.toolCallId, !callID.isEmpty, callID.utf8.count <= 1_024,
                   callID.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                   let turn = payload.turn, turn > 0,
                   let name = payload.meta?.name, let count = payload.meta?.bytes, let sha = payload.meta?.sha256 {
                    let file = HubConversationFile(id: HubAttachmentStore.digest(Data(("sent:" + callID).utf8)),
                                                   name: name, bytes: count, sha256: sha)
                    sentFile = HubConversationAPI.validConversationFile(file)
                        ? HubChatSentFile(file: file, turn: turn, sequence: seq) : nil
                } else { sentFile = nil }
                let activityTitle: String?
                let detail: String?
                let returned = type == "tool/result" ? payload?.message?.content?.first?.content : nil
                switch type {
                case "request/header":
                    activityTitle = payload?.header?.system?.isEmpty == false ? "System prompt" : nil
                    detail = payload?.header?.system
                case "tool/call":
                    activityTitle = payload?.name ?? "Tool call"
                    detail = payload?.arguments
                case "tool/result":
                    activityTitle = payload?.error == nil ? "Tool result" : "Tool failed"
                    detail = (payload?.error?.code).map { code -> String in
                        // A bare code such as "TOOL_ERROR" is no reason; what the tool said is.
                        guard !code.contains(" "), let said = returned?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else { return code }
                        return String((said.hasPrefix("Error: ") ? String(said.dropFirst(7)) : said).prefix(300))
                    } ?? payload?.meta?.research?.summary
                        ?? (payload?.meta?.kind == "hub-desktop" ? payload?.meta?.name : nil)
                case "request/context":
                    activityTitle = "Context updated"
                    detail = nil
                case "llm/retry" where HubModelSwitch(policyKey: payload?.policyKey) != nil:
                    activityTitle = HubModelSwitch.title
                    detail = payload?.failure?.message
                case "llm/retry" where HubModelSwitch.isReturn(payload?.policyKey):
                    activityTitle = HubModelSwitch.returned
                    detail = payload?.failure?.message
                case "llm/retry", "llm/retry-started":
                    activityTitle = type == "llm/retry" ? "Waiting to retry model request" : HubChatActivity.retryingTitle
                    let attempt = payload?.retry.map { retry in
                        payload?.maxRetries.map { "Attempt \(retry) of \($0)" } ?? "Attempt \(retry)"
                    }
                    let delay = payload?.delayMs.flatMap { milliseconds -> String? in
                        guard milliseconds.isFinite, milliseconds >= 0, milliseconds <= 86_400_000 else { return nil }
                        return "\(Int((milliseconds / 1_000).rounded(.up))) s delay"
                    }
                    detail = [attempt, delay, payload?.failure?.message ?? payload?.failure?.code].compactMap { $0 }.joined(separator: " · ")
                case "command/run":
                    activityTitle = "Command started"
                    detail = (payload?.name).map { "/" + $0 + (payload?.args ?? "") }
                case "command/done":
                    activityTitle = payload?.kind == "error" ? "Command failed" : "Command finished"
                    detail = payload?.text
                case "turn/end":
                    activityTitle = failure == nil ? nil : "This turn failed"
                    detail = failure == nil ? nil : payload?.reason?.message ?? failure
                case "assistant/message":
                    let thought = (payload?.message?.content ?? payload?.content ?? [])
                        .filter { $0.type == "reasoning" }.compactMap(\.text).joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    activityTitle = thought.isEmpty ? nil : HubChatActivity.thinkingTitle
                    detail = thought.isEmpty ? nil : String(thought.prefix(HubChatActivity.thinkingLimit))
                default:
                    activityTitle = nil
                    detail = nil
                }
                if let activityTitle {
                    activity = HubChatActivity(sequence: seq, title: activityTitle, detail: detail,
                                               turn: payload?.turn, failed: failure != nil || payload?.error != nil ||
                                                (type == "command/done" && payload?.kind == "error"),
                                               web: type == "tool/result" && payload?.error == nil ? payload?.meta?.research : nil,
                                               results: type == "tool/result" && payload?.error == nil ? payload?.meta?.results : nil,
                                               visual: type == "tool/result" && payload?.error == nil ? payload?.meta?.visual : nil,
                                               started: type == "tool/result" && payload?.error == nil ? payload?.meta?.started : nil,
                                               skill: type == "tool/result" && payload?.error == nil ? payload?.meta?.skill : nil,
                                               callID: type == "tool/call" ? payload?.callId : type == "tool/result" ? payload?.message?.content?.first?.toolCallId : nil,
                                               photo: returned?.photo,
                                               controls: payload?.meta?.kind == "hub-desktop" ? returned?.text.flatMap(HubComputerWords.controls) : nil,
                                               switched: type == "llm/retry" ? HubModelSwitch(policyKey: payload?.policyKey) : nil)
                } else {
                    activity = nil
                }
                if type == "command/run" || type == "command/done" {
                    let role = payload?.kind == "error" ? "command-error" : "command"
                    message = HubChatMessage(id: String(seq), role: role,
                                             text: detail ?? (activityTitle ?? ""), turn: nil, photos: [])
                    return
                }
                if type == "user/message", payload?.source?.kind == "plugin", payload?.source?.plugin == HubThreadOrigins.plugin {
                    let note = (payload?.content ?? payload?.message?.content ?? []).first { $0.type == "text" }?.text ?? ""
                    if let thread = HubThreadOrigins.sessionID(in: note) {
                        message = HubChatMessage(id: String(seq), role: HubThreadOrigins.role, text: thread, turn: nil, photos: [])
                    } else { message = nil }
                    return
                }
                guard type == "user/message" || type == "assistant/message",
                      let payload,
                      type != "user/message" || payload.source?.kind == "user" else {
                    message = nil
                    return
                }
                let content = payload.message?.content ?? payload.content ?? []
                let text = content.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
                // HUB's own note that resumes work after a subscription limit
                // is for the model, not a message the user wrote.
                if type == "user/message" && text.hasPrefix("[HUB subscription continuation at recorded turn") {
                    message = nil
                    return
                }
                var seen: Set<String> = []
                let photos = content.filter { $0.type == "image" }.compactMap(\.attachment)
                    .filter { seen.insert($0.attachmentId).inserted }
                message = text.isEmpty && photos.isEmpty ? nil : HubChatMessage(
                    id: String(seq), role: type == "user/message" ? "user" : "assistant",
                    text: type == "user/message" ? HubSentFiles.shown(text) : text, turn: payload.turn, photos: photos,
                    at: (try? values.decodeIfPresent(Double.self, forKey: .time)) ?? nil)
            }
        }
        let event: Event
    }
    struct Value: Decodable {
        struct Projections: Decodable {
            struct Values: Decodable {
                struct ModelProjection: Decodable {
                    let next: HubChatModelSelection?
                    let lastUsed: HubChatModelSelection?
                }
                let title: String?
                let modelSelection: ModelProjection?
            }
            let values: Values
        }
        let type: String
        let records: [Entry]?
        let hasMore: Bool?
        let event: Entry.Event?
        let cursor: Int?
        let projections: Projections?
    }
    let streamId: String?
    let type: String
    let value: Value?
}

struct HubChatTimeline {
    private var messages: [HubChatMessage] = []
    private var sentFiles: [HubChatSentFile] = []
    private var blocks: [Int: String] = [:]
    private var thoughts: [Int: String] = [:]
    private var running = false
    private var failure: String?
    private var lastTurnEndSequence: Int?
    private var lastTurnWasStopped = false
    private var hasMore = false
    private var lastSequence = -1
    private var latestScreenshotSequence: Int?
    private var historyCursor: Int?
    private var firstSequence: Int?
    private var activity: [HubChatActivity] = []
    private var title: String?
    private var model: HubChatModelSelection?
    private var pendingModel: HubChatModelSelection?
    private var usageReceipts: [Int: (turn: Int, receipt: HubChatStreamFrame.Entry.Event.Payload.Usage)] = [:]
    private var invalidations: [HubChatInvalidation] = []

    mutating func start(_ frame: HubChatStreamFrame.Value) {
        hasMore = frame.hasMore ?? false
        historyCursor = frame.cursor
        firstSequence = frame.records?.first?.event.seq
        for record in frame.records ?? [] { apply(record.event) }
        title = frame.projections?.values.title ?? title
        if let projection = frame.projections?.values.modelSelection {
            model = projection.next
            pendingModel = projection.next == projection.lastUsed ? nil : projection.next
        }
    }

    mutating func apply(_ event: HubChatStreamFrame.Entry.Event) {
        guard event.seq > lastSequence else { return }
        lastSequence = event.seq
        if let replace = event.replacement, replace.op == "replace", replace.start <= replace.end {
            if replace.start >= 0, replace.start < replace.end {
                invalidations.append(HubChatInvalidation(start: replace.start, end: replace.end))
            }
            messages.removeAll {
                guard let sequence = Int($0.id) else { return false }
                return sequence >= replace.start && sequence < replace.end
            }
            activity.removeAll { $0.sequence >= replace.start && $0.sequence < replace.end }
            sentFiles.removeAll { $0.sequence >= replace.start && $0.sequence < replace.end }
            usageReceipts = usageReceipts.filter { !(replace.start..<replace.end).contains($0.key) }
            blocks.removeAll(); thoughts.removeAll()
        }
        if event.announcesScreenshot { latestScreenshotSequence = event.seq }
        if let file = event.sentFile, !sentFiles.contains(where: { $0.id == file.id }) { sentFiles.append(file) }
        if let entry = event.activity { activity.append(entry) }
        if let usage = event.usage { usageReceipts[event.seq] = usage }
        if let title = event.title { self.title = title }
        if let selection = event.modelSelection { pendingModel = selection; model = selection }
        if let used = event.modelRequest {
            if pendingModel == used { pendingModel = nil }
            model = pendingModel ?? used
        }
        switch event.type {
        case "turn/start":
            running = true
            failure = nil
            lastTurnWasStopped = false
            blocks.removeAll(); thoughts.removeAll()
        case "step/start", "assistant/message", "llm/retry":
            blocks.removeAll(); thoughts.removeAll()
        case "turn/end":
            running = false
            failure = event.failure
            lastTurnEndSequence = event.seq
            lastTurnWasStopped = event.wasStopped
            blocks.removeAll(); thoughts.removeAll()
        default: break
        }
        if let message = event.message { messages.append(message) }
        if let delta = event.delta, (0..<256).contains(delta.index) {
            let current = blocks[delta.index, default: ""]
            if current.utf8.count + delta.text.utf8.count <= 512_000 {
                blocks[delta.index] = current + delta.text
            }
        }
        if let thinking = event.thinking, (0..<256).contains(thinking.index) {
            let current = thoughts[thinking.index, default: ""]
            if current.utf8.count + thinking.text.utf8.count <= 256_000 {
                thoughts[thinking.index] = current + thinking.text
            }
        }
    }

    var snapshot: HubChatSnapshot {
        var totals: [Int: HubChatTurnUsage] = [:]
        for record in usageReceipts.values {
            totals[record.turn, default: HubChatTurnUsage()].add(record.receipt)
        }
        return HubChatSnapshot(messages: messages, hasMore: hasMore, running: running,
                        partial: blocks.keys.sorted().compactMap { blocks[$0] }.joined(), failure: failure,
                        lastTurnEndSequence: lastTurnEndSequence, lastTurnWasStopped: lastTurnWasStopped,
                        latestScreenshotSequence: latestScreenshotSequence, sentFiles: sentFiles, historyCursor: historyCursor,
                        firstSequence: firstSequence, activity: activity, title: title, model: model, usageByTurn: totals, invalidations: invalidations,
                        thinking: thoughts.keys.sorted().compactMap { thoughts[$0] }.joined())
    }
}

public struct HubHomePlanner: Decodable {
    public enum Horizon: String {
        case near, later
    }

    public struct Item: Decodable, Identifiable {
        public let id: String
        public let title: String
        public let kind: String
        public let state: String
        public let deleted: Bool
        public let date: String?
        public let start: String?
        public let end: String?
        public let details: String?
        public let sourceSessionId: String?
        public let version: Int?
        public let timeZone: String?
        public let horizon: String?
        public let updatedAt: Double?
        /// "yearly", "monthly" or "weekly" for an event that comes back.
        public let `repeat`: String?
        /// Where an event happens, as the user or assistant wrote it.
        public let location: String?

        public var repeats: Bool { ["yearly", "monthly", "weekly"].contains(`repeat` ?? "") }

        /// The item's first day as year, month and day.
        public var firstDay: DateComponents? {
            if let day = date {
                let parts = day.split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3 else { return nil }
                return DateComponents(year: parts[0], month: parts[1], day: parts[2])
            }
            guard let start, let instant = HubPlannerDraft.parseInstant(start) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            if let timeZone, let zone = TimeZone(identifier: timeZone) { calendar.timeZone = zone }
            return calendar.dateComponents([.year, .month, .day], from: instant)
        }

        /// On its own day, and for a repeating event on every later day it
        /// comes back: yearly on the same date (29 February on the 28th in
        /// other years), monthly on the same day or the month's last, weekly
        /// on the same weekday.
        public func occurs(on date: Date) -> Bool {
            let calendar = Calendar(identifier: .gregorian)
            let selected = calendar.dateComponents([.year, .month, .day], from: date)
            guard let first = firstDay, let fy = first.year, let fm = first.month, let fd = first.day,
                  let y = selected.year, let m = selected.month, let d = selected.day else { return false }
            if (fy, fm, fd) == (y, m, d) { return true }
            guard repeats, (y, m, d) > (fy, fm, fd) else { return false }
            let monthStart = calendar.date(from: DateComponents(year: y, month: m, day: 1)) ?? date
            let last = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 31
            switch `repeat` {
            case "weekly":
                guard let a = calendar.date(from: first), let b = calendar.date(from: DateComponents(year: y, month: m, day: d)) else { return false }
                return (calendar.dateComponents([.day], from: a, to: b).day ?? 1) % 7 == 0
            case "monthly": return d == min(fd, last)
            default: return m == fm && d == min(fd, last)
            }
        }

        /// The next day on or after `from` this item falls on, within two years.
        public func nextOccurrence(from: Date = Date()) -> Date? {
            let calendar = Calendar(identifier: .gregorian)
            var day = calendar.startOfDay(for: from)
            if !repeats {
                guard let first = firstDay, let date = calendar.date(from: first), date >= day else { return nil }
                return date
            }
            for _ in 0..<731 {
                if occurs(on: day) { return day }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
                day = next
            }
            return nil
        }
    }

    public let revision: Int?
    public let items: [Item]
}

public enum HubChatSendError: Error, Equatable {
    case invalidDraft
    case signInRequired
    case rejected
    case unknownDelivery(sessionID: String)
}

/// Fixed, authenticated endpoints. Sending is explicit and never retried by HUB.
public final class HubConversationAPI {
    let server: HubServer
    let cookies: () async -> [HTTPCookie]
    let session: URLSession
    #if DEBUG && targetEnvironment(simulator)
    public var simulatorChatFrames: ((String) -> AsyncThrowingStream<Data, Error>)?
    #endif
    public init(server: HubServer, configuration: URLSessionConfiguration = .ephemeral, cookies: @escaping () async -> [HTTPCookie]) {
        self.server = server; self.cookies = cookies
        let config = configuration.copy() as! URLSessionConfiguration
        HubAccessHeaders.apply(to: config, server: server)
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCache = nil
        // Every request shares this session, so they share its open connection;
        // each one brings its own time limit (see HubTimedRequest).
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 600
        session = URLSession(configuration: config, delegate: HubNoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    func requestData(_ path: String, headers: [String: String], query: [URLQueryItem] = [], body: Data? = nil,
                             mediaTypes: Set<String> = ["application/json"], maxBytes: Int = 1_048_576,
                             operationTimeout: TimeInterval? = nil, contentType: String = "application/json") async throws -> Data {
        var components = URLComponents(url: server.origin.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw HubAttachmentError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: url))
        request.setValue(mediaTypes.sorted().joined(separator: ", "), forHTTPHeaderField: "Accept")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        request.timeoutInterval = operationTimeout ?? 12
        let (data, response) = try await HubTimedRequest.data(for: request, on: session, within: operationTimeout ?? 18)
        guard let response = response as? HTTPURLResponse, response.url == url else { throw HubAttachmentError.invalidResponse }
        switch response.statusCode {
        case 200: break
        case 300...399, 401, 403: throw HubAttachmentError.signInRequired
        case 410 where path == "api/hub/artifacts" && headers["x-hub-artifact-format"] == "file":
            throw HubConversationFileError.versionUnavailable
        case 404 where path == "api/hub/threads": throw HubThreadsMissing()
        case 409 where path == "api/hub/threads": throw HubThreadFailure(answer: data)
        case 409 where path == "api/hub/schedule" && body != nil: throw HubScheduleFailure(answer: data)
        case 409 where path == "api/hub/skills" && body != nil: throw HubSkillFailure(answer: data)
        case 400...499 where path.hasPrefix("api/hub/pc"), 507 where path.hasPrefix("api/hub/pc"): throw HubPCFailure(answer: data)
        case 400...499 where path.hasPrefix("api/hub/files"), 507 where path.hasPrefix("api/hub/files"): throw HubPCFailure(answer: data)
        case let status where path == "api/hub/backup" && [400, 500, 507].contains(status): throw HubPCFailure(answer: data)
        case let status where headers["x-hub-mode-change"] == "1" && [400, 409].contains(status): throw HubModeFailure(answer: data)
        case 400...599 where path == "api/hub/builds": throw HubBuildFailure(answer: data)
        case let status where path == "api/hub/uploads/send" && [400, 404, 409, 413, 422, 501].contains(status): throw HubSendFailure(answer: data)
        default: throw HubAttachmentError.unavailable
        }
        guard let mimeType = response.mimeType, mediaTypes.contains(mimeType), data.count <= maxBytes else {
            throw HubAttachmentError.invalidResponse
        }
        // Found threads are not the list of threads.
        if headers["x-hub-thread-query"] == nil,
           let page = HubSavedPage.page(path: path, query: query, isChange: body != nil) { savedPages.write(data, for: page) }
        return data
    }
    var savedPages: HubSavedPages { HubSavedPages(origin: server.origin) }
    public func list(search: String = "") async throws -> HubConversationCatalog {
        guard search.count <= 120 else { throw HubAttachmentError.invalidResponse }
        let encoded = search.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")) ?? ""
        let data = try await requestData("api/hub/conversations", headers: ["x-hub-daily-use":"1", "x-hub-session-query":encoded])
        let value = try JSONDecoder().decode(HubConversationCatalog.self, from: data)
        guard value.conversations.count <= 50, Set(value.conversations.map(\.sessionId)).count == value.conversations.count,
              value.conversations.allSatisfy({ HubVoiceAPI.validID($0.sessionId) && !$0.title.isEmpty && $0.title.utf8.count <= 960 && $0.updatedAt.isFinite && $0.updatedAt >= 0 }) else { throw HubAttachmentError.invalidResponse }
        return value
    }
    /// Gmail status and this chat's email drafts (HUB 1.10.21+).
    public func mail(sessionID: String? = nil) async throws -> HubMailState {
        var query: [URLQueryItem] = []
        if let sessionID, HubVoiceAPI.validID(sessionID) { query.append(URLQueryItem(name: "sessionId", value: sessionID)) }
        let data = try await requestData("api/hub/mail", headers: ["x-hub-mail": "1"], query: query)
        return try JSONDecoder().decode(HubMailState.self, from: data)
    }

    /// Saves (after a test login), removes the account, or dismisses a draft.
    public func changeMail(_ command: [String: String]) async throws -> HubMailState {
        let body = try JSONSerialization.data(withJSONObject: command)
        let data = try await requestData("api/hub/mail", headers: ["x-hub-mail": "1"], body: body, operationTimeout: 45)
        return try JSONDecoder().decode(HubMailState.self, from: data)
    }

    /// One fresh picture of the PC's whole screen, for the live view (HUB 1.10.26+).
    public func screenFrame() async throws -> Data {
        try await requestData("api/hub/screen-view", headers: ["x-hub-screen-view": "1"], mediaTypes: ["image/png"],
                              maxBytes: 12_000_000, operationTimeout: 15)
    }
    /// Scheduled jobs and the heartbeat (HUB 1.10.24+).
    public func schedule() async throws -> HubSchedule {
        let data = try await requestData("api/hub/schedule", headers: ["x-hub-schedule": "1"])
        return try JSONDecoder().decode(HubSchedule.self, from: data)
    }

    public func changeSchedule(_ command: [String: Any]) async throws -> HubSchedule {
        guard JSONSerialization.isValidJSONObject(command) else { throw HubAttachmentError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: command)
        let data = try await requestData("api/hub/schedule", headers: ["x-hub-schedule": "1"], body: body, operationTimeout: 30)
        return try JSONDecoder().decode(HubSchedule.self, from: data)
    }
    /// What a helper was asked, the steps it took and what it wrote.
    public func helperWork(sessionID: String) async throws -> HubHelperWork {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/helper", headers: ["x-hub-daily-use": "1", "x-hub-session": sessionID])
        return try JSONDecoder().decode(HubHelperWork.self, from: data)
    }

    public func workActivity() async throws -> HubHomeWork {
        let data = try await requestData("api/hub/activity", headers: ["x-hub-daily-use": "1"])
        let work = try JSONDecoder().decode(HubHomeWork.self, from: data)
        guard work.byId.keys.allSatisfy(HubVoiceAPI.validID) else { throw HubAttachmentError.invalidResponse }
        return work
    }

    public func chatBookmarks() async throws -> HubChatBookmarks {
        try await bookmarksRequest()
    }

    public func voiceHistory() async throws -> [HubVoiceHistoryItem] {
        struct History: Decodable { let conversations: [HubVoiceHistoryItem] }
        let data = try await requestData("api/hub/voice/history", headers: [:], maxBytes: 5_242_880)
        let records = try JSONDecoder().decode(History.self, from: data).conversations
        guard records.count <= 20_000, Set(records.map(\.sessionId)).count == records.count,
              records.allSatisfy({ HubVoiceAPI.validID($0.sessionId) && $0.createdAt >= 0 }) else {
            throw HubAttachmentError.invalidResponse
        }
        return records.sorted { $0.createdAt > $1.createdAt }
    }

    public enum VoiceProfileChange {
        case select(UUID)
        case create(HubVoiceProfiles.Profile.Settings)
        case edit(UUID, HubVoiceProfiles.Profile.Settings)
        case duplicate(UUID, name: String)
        case delete(UUID)
    }

    public func voiceProfiles() async throws -> HubVoiceProfiles {
        try await voiceProfilesRequest()
    }

    public func voiceProfileCatalog() async throws -> HubVoiceProfileCatalog {
        let data = try await requestData("api/hub/voice/catalog", headers: [:])
        let catalog = try JSONDecoder().decode(HubVoiceProfileCatalog.self, from: data)
        guard Self.validVoiceCatalogIDs(catalog.providers.map(\.id)),
              Self.validVoiceCatalogIDs(catalog.tools.map(\.id)) else { throw HubAttachmentError.invalidResponse }
        return catalog
    }

    public func voiceProfileModels(provider: String) async throws -> [HubVoiceProfileCatalog.Model] {
        struct Catalog: Decodable { let models: [HubVoiceProfileCatalog.Model] }
        guard Self.validVoiceCatalogIDs([provider]) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/voice/catalog", headers: [:],
                                         query: [URLQueryItem(name: "provider", value: provider)], maxBytes: 4_194_304)
        let models = try JSONDecoder().decode(Catalog.self, from: data).models
        guard Self.validVoiceCatalogIDs(models.map(\.id)), models.allSatisfy({
            $0.provider == provider && Self.validVoiceCatalogIDs($0.efforts.map(\.id))
        }) else { throw HubAttachmentError.invalidResponse }
        return models
    }

    private static func validVoiceCatalogIDs(_ ids: [String]) -> Bool {
        Set(ids).count == ids.count && ids.allSatisfy { (1...200).contains($0.utf16.count) }
    }

    public func changeVoiceProfile(_ change: VoiceProfileChange, revision: Int) async throws -> HubVoiceProfiles {
        struct Command: Encodable {
            let type: String
            let revision: Int
            var id: String? = nil
            var name: String? = nil
            var profile: HubVoiceProfiles.Profile.Settings? = nil
        }
        guard (0..<9_007_199_254_740_991).contains(revision) else { throw HubAttachmentError.invalidResponse }
        let command: Command
        switch change {
        case .select(let id): command = .init(type: "select", revision: revision, id: id.uuidString.lowercased())
        case .create(let profile): command = .init(type: "create", revision: revision, profile: profile)
        case .edit(let id, let profile): command = .init(type: "edit", revision: revision, id: id.uuidString.lowercased(), profile: profile)
        case .duplicate(let id, let name): command = .init(type: "duplicate", revision: revision, id: id.uuidString.lowercased(), name: name)
        case .delete(let id): command = .init(type: "delete", revision: revision, id: id.uuidString.lowercased())
        }
        return try await voiceProfilesRequest(JSONEncoder().encode(command))
    }

    private func voiceProfilesRequest(_ body: Data? = nil) async throws -> HubVoiceProfiles {
        let headers = body == nil ? [:] : ["x-hub-voice-profiles": "1", "Origin": String(server.origin.absoluteString.dropLast())]
        let data = try await requestData("api/hub/voice/profiles", headers: headers, body: body, maxBytes: 10_000_000)
        let value = try JSONDecoder().decode(HubVoiceProfiles.self, from: data)
        let ids = Set(value.profiles.map(\.id))
        guard (1...50).contains(value.profiles.count), ids.count == value.profiles.count, ids.contains(value.selectedId),
              (0..<9_007_199_254_740_991).contains(value.revision),
              value.profiles.allSatisfy({ (1...60).contains($0.settings.name.utf16.count) && $0.settings.instructions.utf16.count <= 12_000 })
        else { throw HubAttachmentError.invalidResponse }
        return value
    }

    public func saveVoiceConversation(sessionID: String) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        struct Receipt: Decodable { let sessionId: String; let saved: Bool; let kind: String }
        let data = try await requestData("api/hub/voice/history", headers: ["x-hub-voice-history": "1"],
                                         body: JSONEncoder().encode(["sessionId": sessionID]))
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.sessionId == sessionID, receipt.saved, receipt.kind == "voice" else {
            throw HubAttachmentError.invalidResponse
        }
    }

    public func setChatPinned(sessionID: String, pinned: Bool) async throws -> HubChatBookmarks {
        guard Self.validBookmarkID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: [
            "changes": [["sessionId": sessionID, "pinned": pinned]],
        ])
        return try await bookmarksRequest(body)
    }

    private func bookmarksRequest(_ body: Data? = nil) async throws -> HubChatBookmarks {
        let data = try await requestData("hub/bookmarks", headers: ["x-hub-bookmarks": "1"], body: body, maxBytes: 6_000_000)
        let value = try JSONDecoder().decode(HubChatBookmarks.self, from: data)
        guard value.revision >= 0, value.sessionIds.count <= 20_000,
              value.sessionIds.allSatisfy(Self.validBookmarkID) else { throw HubAttachmentError.invalidResponse }
        return value
    }

    private static func validBookmarkID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 256 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    public func modelCatalog(refresh: Bool = false) async throws -> HubModelCatalog {
        try await modelRequest(refresh ? ["action": "refresh"] : nil)
    }

    public func toolCatalog() async throws -> HubToolCatalog {
        let data = try await requestData("api/hub/tools", headers: ["x-hub-tools": "1"], maxBytes: 4_194_304)
        return try JSONDecoder().decode(HubToolCatalog.self, from: data)
    }

    public func speechSettings() async throws -> HubSpeechSettings {
        try await speechSettingsRequest(nil)
    }

    public func saveSpeechSettings(_ value: HubSpeechSettings) async throws -> HubSpeechSettings {
        try await speechSettingsRequest(JSONEncoder().encode(value))
    }

    private func speechSettingsRequest(_ body: Data?) async throws -> HubSpeechSettings {
        let data = try await requestData("api/hub/voice/settings", headers: ["x-hub-speech-settings": "1"], body: body)
        return try JSONDecoder().decode(HubSpeechSettings.self, from: data)
    }

    public func speechCatalog() async throws -> HubSpeechCatalog {
        struct Catalog: Decodable { let speech: HubSpeechCatalog }
        let data = try await requestData("api/hub/voice/catalog", headers: [:])
        return try JSONDecoder().decode(Catalog.self, from: data).speech
    }

    public func speechDownload(_ option: HubSpeechCatalog.Option? = nil) async throws -> HubSpeechDownload? {
        struct Status: Decodable { let download: HubSpeechDownload? }
        let body = try option.map { try JSONEncoder().encode(["engine": $0.engine, "model": $0.model]) }
        let data = try await requestData("api/hub/voice/speech-models", headers: ["x-hub-speech-models": "1"], body: body)
        return try JSONDecoder().decode(Status.self, from: data).download
    }

    /// A recording of the voice, or with `exact` a new one with its speed, rests and quality.
    public func speechPreview(_ voice: HubCharacterSettings.Character.Speech.Engine, language: String, exact: Bool = false) async throws -> Data {
        struct Sample: Encodable { let tts: HubCharacterSettings.Character.Speech.Engine; let language: String; let exact: Bool? }
        guard ["en", "tr"].contains(language) else { throw HubAttachmentError.invalidResponse }
        return try await requestData("api/hub/voice/preview", headers: ["x-hub-speech-preview": "1"],
                                     body: JSONEncoder().encode(Sample(tts: voice, language: language, exact: exact ? true : nil)),
                                     mediaTypes: ["audio/wav"], maxBytes: 4_194_304, operationTimeout: exact ? 60 : nil)
    }

    public func sonioxConnection(key: String? = nil) async throws -> Bool {
        struct Connection: Decodable { let configured: Bool }
        if let key, !(16...512).contains(key.utf8.count) { throw HubAttachmentError.invalidResponse }
        let body = try key.map { try JSONEncoder().encode(["apiKey": $0]) }
        let data = try await requestData("api/hub/voice/soniox", headers: ["x-hub-speech-settings": "1"], body: body)
        return try JSONDecoder().decode(Connection.self, from: data).configured
    }

    /// Starts one voice-typing take. HUB answers with a short-lived key; no
    /// voice call or chat turn is created.
    public func dictationSession() async throws -> HubDictationSession {
        let data = try await requestData("api/hub/voice/dictation", headers: ["x-hub-dictation": "1"],
                                         body: Data("{}".utf8), maxBytes: 8_192, operationTimeout: 15)
        return try HubDictationSession(data: data)
    }

    public func setModelFavorite(_ model: HubModelCatalog.Model, selected: Bool) async throws -> HubModelCatalog {
        try await modelRequest(["action": "favorite", "provider": model.provider, "model": model.modelID, "selected": selected])
    }

    public func enableCatalogModel(_ model: HubModelCatalog.Model) async throws {
        struct Availability: Decodable {
            struct Selection: Decodable { let provider: String; let model: String }
            let available: Selection
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "enable", "provider": model.provider, "model": model.modelID,
        ])
        let data = try await requestData("api/hub/models", headers: ["x-hub-models": "1"], body: body)
        let receipt = try JSONDecoder().decode(Availability.self, from: data)
        guard receipt.available.provider == model.provider, receipt.available.model == model.modelID else {
            throw HubAttachmentError.invalidResponse
        }
    }

    private func modelRequest(_ command: [String: Any]?) async throws -> HubModelCatalog {
        let body = try command.map { try JSONSerialization.data(withJSONObject: $0) }
        let data = try await requestData("api/hub/models", headers: ["x-hub-models": "1"], body: body, maxBytes: 4_194_304)
        return try JSONDecoder().decode(HubModelCatalog.self, from: data)
    }

    public func instructions(sessionID: String? = nil) async throws -> HubInstructionCatalog {
        var query: [URLQueryItem] = []
        if let sessionID {
            guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
            query.append(URLQueryItem(name: "sessionId", value: sessionID))
        }
        let data = try await requestData("api/hub/instructions", headers: ["x-hub-instructions": "1"], query: query)
        return try JSONDecoder().decode(HubInstructionCatalog.self, from: data)
    }

    public func saveInstruction(_ file: HubInstructionCatalog.File, content: String) async throws -> HubInstructionCatalog {
        guard file.editable, let hash = file.hash, Self.isScreenshotID(hash),
              file.id == "SOUL.md" || file.id == "USER.md" || file.id.hasPrefix("character:") else {
            throw HubAttachmentError.invalidResponse
        }
        let body = try JSONSerialization.data(withJSONObject: ["id": file.id, "hash": hash, "content": content])
        guard body.count <= 80_000 else { throw HubAttachmentError.tooLarge }
        let data = try await requestData("api/hub/instructions", headers: ["x-hub-instructions": "1"], body: body)
        return try JSONDecoder().decode(HubInstructionCatalog.self, from: data)
    }

    /// Sends step notes (no audio, images, transcripts or credentials) so phone-only failures can be traced on HUB.
    public func reportDiagnostics(_ notes: [HubDiagnosticNote]) async throws {
        guard !notes.isEmpty, notes.count <= 50 else { return }
        let body = try JSONEncoder().encode(["notes": notes])
        _ = try await requestData("api/hub/phone/diagnostics", headers: ["x-hub-diagnostics": "1"], body: body, maxBytes: 4_096)
    }

    /// Whether HUB has a Hugging Face token for photo-to-3D (the token itself never comes back).
    public func threeDSettings() async throws -> HubThreeDSettings {
        try await threeDRequest(nil)
    }

    /// Saves a Hugging Face read token, or removes it when empty.
    public func saveHuggingFaceToken(_ token: String) async throws -> HubThreeDSettings {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.isEmpty || value.range(of: #"^hf_[A-Za-z0-9]{20,80}$"#, options: .regularExpression) != nil else {
            throw HubAttachmentError.invalidResponse
        }
        return try await threeDRequest(["token": value])
    }

    private func threeDRequest(_ command: [String: String]?) async throws -> HubThreeDSettings {
        let body = try command.map { try JSONEncoder().encode($0) }
        let data = try await requestData("api/hub/3d", headers: ["x-hub-3d": "1"], body: body)
        return try JSONDecoder().decode(HubThreeDSettings.self, from: data)
    }

    public func chatCharacters(sessionID: String) async throws -> HubChatCharacterPicker {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/characters", headers: ["x-hub-characters": "1"], query: [
            URLQueryItem(name: "view", value: "picker"), URLQueryItem(name: "sessionId", value: sessionID),
        ])
        return try JSONDecoder().decode(HubChatCharacterPicker.self, from: data)
    }

    public func characterSettings() async throws -> HubCharacterSettings {
        let data = try await requestData("api/hub/characters", headers: ["x-hub-characters": "1"])
        return try JSONDecoder().decode(HubCharacterSettings.self, from: data)
    }

    /// Sends the phone's latest context (location, surroundings, device) so
    /// assistants can answer "where am I" and "what is around me".
    public func sendPhoneContext(_ context: HubPhoneContext) async throws {
        let body = try JSONEncoder().encode(context)
        guard body.count <= 16_000 else { throw HubAttachmentError.invalidResponse }
        _ = try await requestData("api/hub/phone/context", headers: ["x-hub-phone-context": "1"], body: body, maxBytes: 4_096)
    }

    /// True while an assistant is waiting for a fresh phone reading.
    public func phoneContextRequested() async throws -> Bool {
        struct State: Decodable { let requested: Bool }
        let data = try await requestData("api/hub/phone/context", headers: ["x-hub-phone-context": "1"], maxBytes: 1_024)
        return try JSONDecoder().decode(State.self, from: data).requested
    }

    /// Lets organization work saved in a restored Knowledge copy run again
    /// under the current Knowledge AI settings.
    public func resumeRestoredKnowledgeWork() async throws {
        struct Receipt: Decodable { let resumed: Bool }
        let body = try JSONEncoder().encode(["action": "resume-restored-work"])
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, operationTimeout: 60)
        guard try JSONDecoder().decode(Receipt.self, from: data).resumed else { throw HubAttachmentError.invalidResponse }
    }

    /// Adds earlier HUB conversations to the Knowledge queue. Conversations
    /// already queued or organized are counted as duplicates, not repeated.
    public func queueEarlierConversationsForKnowledge() async throws -> HubKnowledgeHistoryImport {
        let body = try JSONEncoder().encode(["action": "import-hub"])
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, operationTimeout: 150)
        let value = try JSONDecoder().decode(HubKnowledgeHistoryImport.self, from: data)
        guard value.queued >= 0, value.duplicates >= 0, value.skipped >= 0 else { throw HubAttachmentError.invalidResponse }
        return value
    }

    /// The complete request HUB last sent to a model for this character.
    /// Reading it never calls a model.
    public func characterRequest(id: String) async throws -> HubCharacterRequest {
        guard UUID(uuidString: id) != nil else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/character-request", headers: ["x-hub-characters": "1"],
                                         query: [URLQueryItem(name: "characterId", value: id)],
                                         maxBytes: 80 * 1_048_576, operationTimeout: 30)
        let value = try JSONDecoder().decode(HubCharacterRequest.self, from: data)
        if let record = value.record {
            guard record.characterId == id, record.at.isFinite, record.at >= 0 else { throw HubAttachmentError.invalidResponse }
        }
        return value
    }

    /// Renames the assistant (the main character); it uses the new name everywhere it introduces itself.
    public func renameAssistant(_ name: String, revision: Int) async throws -> HubCharacterSettings {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60, revision >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await characterCommand(["action": "name", "revision": revision, "name": trimmed])
    }

    private func characterCommand(_ command: [String: Any]) async throws -> HubCharacterSettings {
        let body = try JSONSerialization.data(withJSONObject: command)
        let data = try await requestData("api/hub/characters", headers: ["x-hub-characters": "1"], body: body)
        return try JSONDecoder().decode(HubCharacterSettings.self, from: data)
    }

    public func selectChatCharacter(sessionID: String, id: String, revision: Int) async throws -> Bool {
        guard HubVoiceAPI.validID(sessionID), HubVoiceAPI.validID(id), revision >= 0 else {
            throw HubAttachmentError.invalidResponse
        }
        struct Receipt: Decodable { let pending: Bool }
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "select", "id": id, "sessionId": sessionID, "revision": revision,
        ])
        let data = try await requestData("api/hub/characters", headers: ["x-hub-characters": "1"], body: body)
        return try JSONDecoder().decode(Receipt.self, from: data).pending
    }

    public func researchCatalog(sessionID: String) async throws -> HubResearchCatalog {
        try await researchRequest(sessionID: sessionID)
    }

    public func researchJob(sessionID: String, id: String) async throws -> HubResearchJob {
        guard HubVoiceAPI.validID(id) else { throw HubAttachmentError.invalidResponse }
        let job: HubResearchJob = try await researchRequest(sessionID: sessionID, id: id)
        guard job.id == id else { throw HubAttachmentError.invalidResponse }
        return job
    }

    public func startResearch(sessionID: String, draft: HubResearchDraft, requestID: UUID) async throws -> HubResearchJob {
        let query = draft.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.utf16.count <= 12_000, HubVoiceAPI.validID(draft.characterID) else {
            throw HubAttachmentError.invalidResponse
        }
        return try await researchRequest(sessionID: sessionID, command: [
            "action": "start", "query": query, "requestId": requestID.uuidString.lowercased(),
            "depth": draft.depth.rawValue, "sources": draft.sources.rawValue,
            "freshness": draft.freshness.rawValue, "characterId": draft.characterID,
        ])
    }

    public func changeResearch(sessionID: String, job: HubResearchJob, action: HubResearchAction) async throws -> HubResearchJob {
        guard HubVoiceAPI.validID(job.id), job.revision >= 0 else { throw HubAttachmentError.invalidResponse }
        let result: HubResearchJob = try await researchRequest(sessionID: sessionID, command: [
            "action": action.rawValue, "id": job.id, "revision": job.revision,
        ])
        guard result.id == job.id else { throw HubAttachmentError.invalidResponse }
        return result
    }

    private func researchRequest<Value: Decodable>(sessionID: String, id: String? = nil, command: [String: Any]? = nil) async throws -> Value {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        var query = [URLQueryItem(name: "sessionId", value: sessionID)]
        if let id { query.append(URLQueryItem(name: "id", value: id)) }
        var body: Data?
        if var command {
            command["sessionId"] = sessionID
            body = try JSONSerialization.data(withJSONObject: command)
            query = []
        }
        let data = try await requestData("api/hub/research", headers: ["x-hub-research": "1"], query: query, body: body)
        return try JSONDecoder().decode(Value.self, from: data)
    }
    public func knowledge() async throws -> HubHomeKnowledge {
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [URLQueryItem(name: "view", value: "graph")],
                                         maxBytes: 4 * 1_048_576)
        let value = try JSONDecoder().decode(HubHomeKnowledge.self, from: data)
        guard value.nodes.count <= 5_000, value.edges.count <= 15_000,
              Set(value.nodes.map(\.id)).count == value.nodes.count else { throw HubAttachmentError.invalidResponse }
        return value
    }

    public func planner() async throws -> HubHomePlanner {
        let data = try await requestData("api/hub/planner", headers: ["x-hub-planner": "1"])
        return try JSONDecoder().decode(HubHomePlanner.self, from: data)
    }

    public func workspaceTasks() async throws -> HubWorkspaceTasks {
        struct Goals: Decodable { let goals: [HubWorkspaceTask] }
        struct Routines: Decodable {
            let automations: [HubWorkspaceTask]
            let revision: Int?
        }
        async let goals = requestData("api/hub/goals", headers: ["x-hub-goals": "1"], maxBytes: 8_388_608)
        async let routines = requestData("api/hub/automations", headers: ["x-hub-automations": "1"], maxBytes: 8_388_608)
        let (goalData, routineData) = try await (goals, routines)
        let decoder = JSONDecoder()
        let routineCatalog = try decoder.decode(Routines.self, from: routineData)
        return try HubWorkspaceTasks(goals: decoder.decode(Goals.self, from: goalData).goals,
                                     routines: routineCatalog.automations, routinesRevision: routineCatalog.revision)
    }

    public func goalEditor(id: String? = nil) async throws -> HubGoalEditorData {
        if let id, !HubVoiceAPI.validID(id) { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/goals", headers: ["x-hub-goals": "1"], maxBytes: 8_388_608)
        guard let snapshot = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = snapshot["characters"] as? [[String: Any]] else { throw HubAttachmentError.invalidResponse }
        let characters = try JSONDecoder().decode([HubGoalEditorData.Character].self, from: JSONSerialization.data(withJSONObject: choices))
        let definition: [String: Any]
        let revision: Int
        if let id {
            guard let value = (snapshot["goals"] as? [[String: Any]])?.first(where: { $0["id"] as? String == id }),
                  let current = value["revision"] as? Int,
                  !["stopped", "archived"].contains(value["state"] as? String ?? "") else {
                throw HubAttachmentError.unavailable
            }
            definition = value
            revision = current
        } else {
            guard let defaults = snapshot["defaults"] as? [String: Any], let current = snapshot["revision"] as? Int else {
                throw HubAttachmentError.invalidResponse
            }
            definition = defaults
            revision = current
        }
        guard revision >= 0, let limits = definition["limits"] as? [String: Any], let active = limits["activeMinutes"] as? Int,
              let resources = definition["resources"] as? [String: Any], let knowledge = resources["knowledge"] as? Bool,
              let browser = resources["browser"] as? Bool, let approach = definition["approach"] as? String,
              let approval = definition["humanApproval"] as? Bool else { throw HubAttachmentError.invalidResponse }
        let defaultCharacter = characters.first { $0.name == "HUB" && $0.route != nil } ?? characters.first { $0.route != nil }
        var draft = HubGoalEditorData.Draft(title: definition["title"] as? String ?? "", objective: definition["objective"] as? String ?? "",
            criteria: definition["criteria"] as? [String] ?? [], characterID: definition["characterId"] as? String ?? defaultCharacter?.id ?? "",
            approach: approach, instructions: definition["instructions"] as? String ?? "", humanApproval: approval,
            activeMinutes: active, knowledge: knowledge, browser: browser)
        draft.maxRounds = limits["maxRounds"] as? Int
        draft.dailyRounds = limits["dailyRounds"] as? Int
        draft.maxSteps = limits["maxSteps"] as? Int
        draft.maxOutputTokens = limits["maxOutputTokens"] as? Int
        draft.dailyBudget = limits["dailyBudget"] as? Double
        draft.totalBudget = limits["totalBudget"] as? Double
        draft.inputPrice = limits["inputPrice"] as? Double
        draft.outputPrice = limits["outputPrice"] as? Double
        if let deadline = limits["deadline"] as? Double { draft.deadline = Date(timeIntervalSince1970: deadline / 1_000) }
        if let hours = limits["workingHours"] as? [String: Any],
           let start = hours["start"] as? Int, let end = hours["end"] as? Int,
           let days = hours["days"] as? [Int], let zone = hours["timezone"] as? String {
            draft.workingHours = HubGoalEditorData.WorkingHours(start: start, end: end, days: days, timezone: zone)
        }
        if let schedule = definition["schedule"] as? [String: Any] {
            draft.schedule = try? JSONDecoder().decode(HubGoalEditorData.Schedule.self,
                                                       from: JSONSerialization.data(withJSONObject: schedule))
        }
        draft.notification = definition["notification"] as? String
        draft.recovery = definition["recovery"] as? String
        draft.helpers = definition["helpers"] as? [String]
        draft.fallbacks = definition["fallbacks"] as? [String]
        draft.verifierID = definition["verifierId"] as? String
        draft.folders = resources["folders"] as? [String]
        draft.files = resources["files"] as? [String]
        draft.writeFolders = resources["writeFolders"] as? [String]
        draft.tools = resources["tools"] as? [String]
        draft.knowledgeOutput = resources["knowledgeOutput"] as? Bool
        if let plan = definition["plan"] {
            let data = try JSONSerialization.data(withJSONObject: plan, options: [.fragmentsAllowed])
            draft.milestones = try? JSONDecoder().decode([HubGoalEditorData.Milestone].self, from: data)
        } else if id == nil {
            draft.milestones = []
        }
        let fields: Set<String> = ["research", "title", "objective", "criteria", "characterId", "approach",
            "instructions", "helpers", "verifierId", "fallbacks", "resources", "limits", "schedule", "recovery",
            "humanApproval", "notification", "sourceSessionId"]
        return HubGoalEditorData(draft: draft, characters: characters, isResearch: definition["research"] is [String: Any],
            original: definition.filter { fields.contains($0.key) }, id: id, revision: revision)
    }

    public func saveGoal(_ draft: HubGoalEditorData.Draft, from loaded: HubGoalEditorData) async throws -> String {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let objective = draft.objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.utf16.count <= 160, !objective.isEmpty, objective.utf16.count <= 12_000,
              (1...20).contains(draft.criteria.count), draft.criteria.allSatisfy({ !$0.isEmpty && $0.utf16.count <= 2_000 }),
              ["quick", "balanced", "thorough", "custom"].contains(draft.approach), draft.instructions.utf16.count <= 12_000,
              !draft.characterID.isEmpty, (1...10_080).contains(draft.activeMinutes),
              var resources = loaded.original["resources"] as? [String: Any],
              var limits = loaded.original["limits"] as? [String: Any] else { throw HubAttachmentError.invalidResponse }
        var value = loaded.original
        value["title"] = title
        value["objective"] = draft.objective
        value["criteria"] = draft.criteria
        value["characterId"] = draft.characterID
        value["approach"] = draft.approach
        value["instructions"] = draft.instructions
        value["humanApproval"] = draft.humanApproval
        if !loaded.isResearch {
            resources["knowledge"] = draft.knowledge
            resources["browser"] = draft.browser
            limits["activeMinutes"] = draft.activeMinutes
            for (key, amount) in [
                ("maxRounds", draft.maxRounds), ("dailyRounds", draft.dailyRounds), ("maxSteps", draft.maxSteps),
                ("maxOutputTokens", draft.maxOutputTokens),
            ] { if let amount { limits[key] = amount } }
            for (key, amount) in [
                ("dailyBudget", draft.dailyBudget), ("totalBudget", draft.totalBudget),
                ("inputPrice", draft.inputPrice), ("outputPrice", draft.outputPrice),
            ] { if let amount { limits[key] = amount } }
            if let stamp = draft.deadline?.timeIntervalSince1970 {
                guard stamp.isFinite, stamp > 0, stamp <= 9_007_199_254_740 else { throw HubAttachmentError.invalidResponse }
                limits["deadline"] = Int64((stamp * 1_000).rounded())
            } else { limits.removeValue(forKey: "deadline") }
            if draft.workingHours != loaded.draft.workingHours {
                if let hours = draft.workingHours {
                    guard hours.isValid else { throw HubAttachmentError.invalidResponse }
                    limits["workingHours"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(hours))
                } else { limits.removeValue(forKey: "workingHours") }
            }
            if var schedule = draft.schedule, schedule != loaded.draft.schedule {
                schedule.trigger = schedule.trigger.normalized()
                value["schedule"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(schedule))
            }
            for (key, entries) in [
                ("folders", draft.folders), ("files", draft.files), ("writeFolders", draft.writeFolders), ("tools", draft.tools),
            ] { if let entries { resources[key] = entries } }
            if let flag = draft.knowledgeOutput { resources["knowledgeOutput"] = flag }
            if let recovery = draft.recovery { value["recovery"] = recovery }
            if let helpers = draft.helpers { value["helpers"] = helpers }
            if let fallbacks = draft.fallbacks { value["fallbacks"] = fallbacks }
            if let verifierID = draft.verifierID, !verifierID.isEmpty { value["verifierId"] = verifierID }
            else { value.removeValue(forKey: "verifierId") }
        }
        if let notification = draft.notification, notification != loaded.draft.notification {
            guard notification == "pwa" else { throw HubAttachmentError.invalidResponse }
            value["notification"] = notification
        }
        value["resources"] = resources
        value["limits"] = limits
        var command: [String: Any] = ["action": "save", "revision": loaded.revision, "goal": value]
        if let id = loaded.id { command["id"] = id }
        if let milestones = draft.milestones, milestones != loaded.draft.milestones {
            let ids = Set(milestones.map(\.id))
            guard loaded.draft.milestones != nil, milestones.count <= 80, ids.count == milestones.count,
                  milestones.allSatisfy({ milestone in
                      !milestone.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && milestone.title.utf16.count <= 1_000 &&
                      !milestone.id.isEmpty && milestone.id.utf16.count <= 80 &&
                      milestone.dependsOn.allSatisfy { $0 != milestone.id && ids.contains($0) }
                  }) else { throw HubAttachmentError.invalidResponse }
            command["plan"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(milestones))
        }
        let body = try JSONSerialization.data(withJSONObject: command)
        guard body.count <= 100_000 else { throw HubAttachmentError.tooLarge }
        let data = try await requestData("api/hub/goals", headers: ["x-hub-goals": "1"], body: body, maxBytes: 8_388_608)
        struct Receipt: Decodable { let changedId: String }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard HubVoiceAPI.validID(receipt.changedId), loaded.id == nil || loaded.id == receipt.changedId else {
            throw HubAttachmentError.invalidResponse
        }
        return receipt.changedId
    }

    public func routineEditor(id: String? = nil) async throws -> HubRoutineEditorData {
        struct Catalog: Decodable {
            struct Record: Decodable {
                let id: String
                let status: String
                let draft: HubRoutineEditorData.Draft

                init(from decoder: Decoder) throws {
                    let box = try decoder.container(keyedBy: CodingKeys.self)
                    id = try box.decode(String.self, forKey: .id)
                    status = try box.decode(String.self, forKey: .status)
                    draft = try HubRoutineEditorData.Draft(from: decoder)
                }
                private enum CodingKeys: String, CodingKey { case id, status }
            }
            let revision: Int
            let characters: [HubGoalEditorData.Character]
            let automations: [Record]
        }
        if let id, !HubVoiceAPI.validID(id) { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/automations", headers: ["x-hub-automations": "1"], maxBytes: 8_388_608)
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        guard catalog.revision >= 0 else { throw HubAttachmentError.invalidResponse }
        let draft: HubRoutineEditorData.Draft
        if let id {
            guard let job = catalog.automations.first(where: { $0.id == id }),
                  !["running", "checking"].contains(job.status) else { throw HubAttachmentError.unavailable }
            draft = job.draft
        } else {
            draft = .new(character: catalog.characters.first(where: { $0.route != nil })?.id ?? "")
        }
        return HubRoutineEditorData(draft: draft, characters: catalog.characters, revision: catalog.revision, id: id)
    }

    public func saveRoutine(_ draft: HubRoutineEditorData.Draft, from loaded: HubRoutineEditorData) async throws {
        struct Command: Encodable {
            let action = "save"
            let id: String?
            let revision: Int
            let automation: HubRoutineEditorData.Draft
        }
        struct Receipt: Decodable { let revision: Int }
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.title.utf16.count <= 160,
              !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.prompt.utf16.count <= 12_000,
              draft.trigger.kind != .manual,
              loaded.characters.contains(where: { $0.id == draft.characterId && $0.route != nil }),
              draft.sourceSessionId == loaded.draft.sourceSessionId else { throw HubAttachmentError.invalidResponse }
        let body = try JSONEncoder().encode(Command(id: loaded.id, revision: loaded.revision, automation: draft))
        guard body.count <= 50_000 else { throw HubAttachmentError.tooLarge }
        let response = try await requestData("api/hub/automations", headers: ["x-hub-automations": "1"],
                                             body: body, maxBytes: 8_388_608)
        let receipt = try JSONDecoder().decode(Receipt.self, from: response)
        guard receipt.revision > loaded.revision else { throw HubAttachmentError.invalidResponse }
    }

    public func workspaceTaskOutput(goalID: String, evidence: HubWorkspaceTask.Evidence) async throws -> HubWorkspaceTask.OutputFile {
        guard HubVoiceAPI.validID(goalID), HubVoiceAPI.validID(evidence.id), evidence.kind == "file",
              let hash = evidence.sha256, Self.isScreenshotID(hash) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/goals", headers: ["x-hub-goals": "1"], query: [
            URLQueryItem(name: "view", value: "artifact"), URLQueryItem(name: "id", value: goalID),
            URLQueryItem(name: "evidenceId", value: evidence.id),
        ], maxBytes: 34_000_000, operationTimeout: 60)
        let file = try JSONDecoder().decode(HubWorkspaceTask.OutputFile.self, from: data)
        guard !file.name.isEmpty, file.name.utf8.count <= 255, file.name != ".", file.name != "..",
              file.name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil,
              file.data.count <= 25_000_000, file.sha256 == hash, HubAttachmentStore.digest(file.data) == hash else {
            throw HubAttachmentError.invalidResponse
        }
        return file
    }

    public func changeWorkspaceTask(_ action: HubWorkspaceTaskAction, id: String, revision: Int,
                                    routine: Bool, approvalID: String? = nil) async throws {
        guard HubVoiceAPI.validID(id), revision >= 0 else { throw HubAttachmentError.invalidResponse }
        if let approvalID {
            guard !routine, action == .approve || action == .deny, HubVoiceAPI.validID(approvalID) else {
                throw HubAttachmentError.invalidResponse
            }
        }
        let resource = routine ? "automations" : "goals"
        var command: [String: Any] = ["action": action.rawValue, "id": id, "revision": revision]
        if let approvalID { command["approvalId"] = approvalID }
        let data = try JSONSerialization.data(withJSONObject: command)
        _ = try await requestData("api/hub/" + resource, headers: ["x-hub-" + resource: "1"], body: data, maxBytes: 8_388_608)
    }

    public func usage() async throws -> HubUsageSnapshot {
        let data = try await requestData("minke/api/usage", headers: [:])
        return try JSONDecoder().decode(HubUsageSnapshot.self, from: data)
    }

    public func knowledgeNote(id: String) async throws -> HubKnowledgeNote {
        guard !id.isEmpty, id.utf8.count <= 1_024 else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "note"), URLQueryItem(name: "id", value: id),
        ])
        let note = try JSONDecoder().decode(HubKnowledgeNote.self, from: data)
        guard note.id == id else { throw HubAttachmentError.invalidResponse }
        return note
    }

    public func knowledgeOriginalSource(id: String) async throws -> HubKnowledgeOriginalSource {
        guard !id.isEmpty else { throw HubAttachmentError.invalidResponse }
        let source: HubKnowledgeOriginalSource = try await readKnowledge("source", arguments: ["id": id])
        guard source.id == id else { throw HubAttachmentError.invalidResponse }
        return source
    }

    public func searchKnowledge(_ query: String, scope: HubHomeKnowledge.SearchScope) async throws -> [HubHomeKnowledge.Node] {
        struct SearchPage: Decodable { let nodes: [HubHomeKnowledge.Node] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 200 else { throw HubAttachmentError.invalidResponse }
        let page: SearchPage = try await readKnowledge("search", arguments: ["q": text, "scope": scope.rawValue])
        guard page.nodes.count <= 100, Set(page.nodes.map(\.id)).count == page.nodes.count,
              page.nodes.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 1_024 }) else {
            throw HubAttachmentError.invalidResponse
        }
        return page.nodes
    }

    public static let knowledgeAssetLimit = 25_000_000

    public func knowledgeAssets() async throws -> [HubKnowledgeAsset] {
        struct Catalog: Decodable { let assets: [HubKnowledgeAsset] }
        let catalog: Catalog = try await readKnowledge("assets", arguments: [:])
        guard catalog.assets.count <= 500, Set(catalog.assets.map(\.id)).count == catalog.assets.count,
              catalog.assets.allSatisfy(Self.validKnowledgeAsset) else { throw HubAttachmentError.invalidResponse }
        return catalog.assets
    }

    public func knowledgeAssetBytes(_ asset: HubKnowledgeAsset) async throws -> Data {
        guard Self.validKnowledgeAsset(asset) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "asset"), URLQueryItem(name: "id", value: asset.id)
        ], mediaTypes: [asset.mediaType], maxBytes: asset.bytes)
        guard data.count == asset.bytes, HubAttachmentStore.digest(data) == asset.id else {
            throw HubAttachmentError.invalidResponse
        }
        return data
    }

    /// A saved HTML app, wrapped by HUB in its sealed frame. It travels as
    /// JSON, which proxies such as a Cloudflare tunnel leave untouched; raw
    /// HTML can be rewritten on the way and then fails its checksum.
    public func knowledgeAppDocument(_ asset: HubKnowledgeAsset) async throws -> String {
        struct Document: Decodable { let document: String }
        guard Self.validKnowledgeAsset(asset) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "app-document"), URLQueryItem(name: "id", value: asset.id)
        ], maxBytes: 16_000_000, operationTimeout: 30)
        let value = try JSONDecoder().decode(Document.self, from: data)
        guard !value.document.isEmpty else { throw HubAttachmentError.invalidResponse }
        return value.document
    }

    public func uploadKnowledgeAsset(_ bytes: Data, name: String, attachingTo note: HubKnowledgeNote? = nil) async throws -> HubKnowledgeAssetReceipt {
        guard (1...Self.knowledgeAssetLimit).contains(bytes.count), !name.isEmpty, name.utf8.count <= 960,
              !name.contains("/"), !name.contains("\\"),
              let encoded = name.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")) else {
            throw HubAttachmentError.invalidFile
        }
        var query = [URLQueryItem(name: "action", value: "upload-asset")]
        if let note {
            guard note.protected != true, note.kind != "conversation", let hash = note.hash, Self.isScreenshotID(hash),
                  !note.id.isEmpty, note.id.utf8.count <= 1_024 else { throw HubAttachmentError.invalidResponse }
            query += [URLQueryItem(name: "noteId", value: note.id), URLQueryItem(name: "hash", value: hash)]
        }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1", "x-hub-filename": encoded],
                                         query: query, body: bytes, operationTimeout: 60, contentType: "application/octet-stream")
        let receipt = try JSONDecoder().decode(HubKnowledgeAssetReceipt.self, from: data)
        guard Self.validKnowledgeAsset(receipt.asset), receipt.asset.bytes == bytes.count,
              receipt.asset.id == HubAttachmentStore.digest(bytes), receipt.note?.id == note?.id else {
            throw HubAttachmentError.invalidResponse
        }
        return receipt
    }

    private static func validKnowledgeAsset(_ asset: HubKnowledgeAsset) -> Bool {
        isScreenshotID(asset.id) && (1...knowledgeAssetLimit).contains(asset.bytes) && !asset.name.isEmpty &&
            asset.name.utf8.count <= 960 && !asset.name.contains("/") && !asset.name.contains("\\") &&
            asset.mediaType.range(of: #"\A[a-z0-9.+-]+/[a-z0-9.+-]+\z"#, options: .regularExpression) != nil
    }

    public func knowledgeSkills() async throws -> HubKnowledgeSkillCatalog {
        try await knowledgeSkillCatalog(body: nil)
    }

    public func knowledgeSkill(name: String) async throws -> HubKnowledgeSkillCatalog.Skill {
        struct Receipt: Decodable { let skill: HubKnowledgeSkillCatalog.Skill }
        guard HubKnowledgeSkillDraft.validName(name) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/skills", headers: ["x-hub-skills": "1"],
                                         query: [URLQueryItem(name: "name", value: name)], maxBytes: 80_000)
        let skill = try JSONDecoder().decode(Receipt.self, from: data).skill
        guard skill.name == name, !skill.id.isEmpty, Self.isScreenshotID(skill.hash), skill.content != nil else {
            throw HubAttachmentError.invalidResponse
        }
        return skill
    }

    public func saveKnowledgeSkill(_ draft: HubKnowledgeSkillDraft) async throws -> HubKnowledgeSkillCatalog {
        guard draft.isValid, draft.expectedHash.map(Self.isScreenshotID) ?? true else { throw HubAttachmentError.invalidFile }
        let body = try JSONEncoder().encode(draft)
        guard body.count <= 80_000 else { throw HubAttachmentError.tooLarge }
        let catalog = try await knowledgeSkillCatalog(body: body)
        guard catalog.skills.contains(where: { $0.name == draft.name }) else { throw HubAttachmentError.invalidResponse }
        return catalog
    }

    /// Off hides a skill from the assistant. Nothing of it is changed or deleted.
    public func setKnowledgeSkill(_ name: String, on: Bool) async throws -> HubKnowledgeSkillCatalog {
        struct Command: Encodable { let action = "set"; let name: String; let enabled: Bool }
        guard HubKnowledgeSkillDraft.validName(name) else { throw HubAttachmentError.invalidFile }
        let catalog = try await knowledgeSkillCatalog(body: JSONEncoder().encode(Command(name: name, enabled: on)))
        guard catalog.skills.first(where: { $0.name == name })?.enabled == on else { throw HubAttachmentError.invalidResponse }
        return catalog
    }

    /// Brings back a skill as it comes with HUB, in place of the user's version.
    public func resetKnowledgeSkill(_ name: String) async throws -> HubKnowledgeSkillCatalog {
        struct Command: Encodable { let action = "reset"; let name: String }
        guard HubKnowledgeSkillDraft.validName(name) else { throw HubAttachmentError.invalidFile }
        let catalog = try await knowledgeSkillCatalog(body: JSONEncoder().encode(Command(name: name)))
        guard catalog.skills.first(where: { $0.name == name })?.original == true else { throw HubAttachmentError.invalidResponse }
        return catalog
    }

    private func knowledgeSkillCatalog(body: Data?) async throws -> HubKnowledgeSkillCatalog {
        let data = try await requestData("api/hub/skills", headers: ["x-hub-skills": "1"], body: body, maxBytes: 4_194_304)
        let catalog = try JSONDecoder().decode(HubKnowledgeSkillCatalog.self, from: data)
        guard catalog.skills.allSatisfy({ !$0.id.isEmpty && HubKnowledgeSkillDraft.validName($0.name) && Self.isScreenshotID($0.hash) }),
              Set(catalog.skills.map(\.id)).count == catalog.skills.count else { throw HubAttachmentError.invalidResponse }
        return catalog
    }

    public func knowledgeNeighbors(id: String, cursor: String = "") async throws -> HubKnowledgeNeighborhood {
        guard !id.isEmpty else { throw HubAttachmentError.invalidResponse }
        let page: HubKnowledgeNeighborhood = try await readKnowledge("neighbors", arguments: ["id": id, "cursor": cursor])
        guard page.recordId == id, page.total >= page.items.count, page.items.allSatisfy({ $0.node != nil }),
              page.nextCursor.map({ !$0.isEmpty && $0 != cursor && $0 == page.items.last?.id }) ?? true else {
            throw HubAttachmentError.invalidResponse
        }
        return page
    }

    public func searchKnowledgeRecords(_ search: String) async throws -> [HubHomeKnowledge.Node] {
        struct SearchPage: Decodable { let nodes: [HubHomeKnowledge.Node] }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.utf16.count <= 200 else { throw HubAttachmentError.invalidResponse }
        let page: SearchPage = try await readKnowledge("search", arguments: ["q": query])
        return page.nodes
    }

    public func knowledgeConnectionPath(from source: String, to target: String) async throws -> HubKnowledgeConnectionPath {
        guard !source.isEmpty, !target.isEmpty else { throw HubAttachmentError.invalidResponse }
        let path: HubKnowledgeConnectionPath = try await readKnowledge("path", arguments: ["id": source, "target": target])
        guard path.sourceId == source, path.targetId == target else { throw HubAttachmentError.invalidResponse }
        if path.found {
            guard path.nodes.first?.id == source, path.nodes.last?.id == target, path.nodes.count == path.relations.count + 1 else {
                throw HubAttachmentError.invalidResponse
            }
        }
        return path
    }

    public func knowledgeSourceEvidence(relation: String, index: Int) async throws -> HubKnowledgeSourceEvidence {
        guard !relation.isEmpty, index >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await readKnowledge("evidence", arguments: ["relation": relation, "index": String(index)])
    }

    private func readKnowledge<Value: Decodable>(_ view: String, arguments: [String: String]) async throws -> Value {
        guard arguments.values.allSatisfy({ $0.utf8.count <= 1_024 }) else { throw HubAttachmentError.invalidResponse }
        let query = [URLQueryItem(name: "view", value: view)] + arguments.map { URLQueryItem(name: $0.key, value: $0.value) }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: query)
        return try JSONDecoder().decode(Value.self, from: data)
    }

    public func saveKnowledgeNote(_ note: HubKnowledgeNote, content: String) async throws -> HubKnowledgeNote {
        guard !note.id.isEmpty, note.id.utf8.count <= 1_024, note.kind != "conversation", note.protected != true,
              let hash = note.hash, Self.isScreenshotID(hash) else { throw HubAttachmentError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "save-note", "id": note.id, "hash": hash, "content": content,
        ])
        guard body.count <= 200_000 else { throw HubAttachmentError.tooLarge }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
        let saved = try JSONDecoder().decode(HubKnowledgeNote.self, from: data)
        guard saved.id == note.id else { throw HubAttachmentError.invalidResponse }
        return saved
    }

    public func forgetKnowledgePassage(_ passage: String, from note: HubKnowledgeNote) async throws -> HubKnowledgeNote {
        guard !note.id.isEmpty, note.id.utf8.count <= 1_024, note.protected != true, note.kind != "conversation",
              let hash = note.hash, Self.isScreenshotID(hash),
              !passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw HubAttachmentError.invalidResponse }
        let body = try JSONEncoder().encode(["action": "forget", "id": note.id, "hash": hash, "passage": passage])
        guard body.count <= 200_000 else { throw HubAttachmentError.tooLarge }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
        let updated = try JSONDecoder().decode(HubKnowledgeNote.self, from: data)
        guard updated.id == note.id, updated.hash != hash else { throw HubAttachmentError.invalidResponse }
        return updated
    }

    public func knowledgeActivity(offset: Int = 0) async throws -> HubKnowledgeActivity {
        guard offset >= 0 else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "activity"), URLQueryItem(name: "offset", value: String(offset)),
        ])
        let page = try JSONDecoder().decode(HubKnowledgeActivity.self, from: data)
        guard page.nextOffset.map({ $0 > offset }) ?? true else { throw HubAttachmentError.invalidResponse }
        return page
    }

    public func knowledgeStatus() async throws -> HubKnowledgeStatus {
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"])
        return try JSONDecoder().decode(HubKnowledgeStatus.self, from: data)
    }

    public func checkKnowledgeModel(provider: String, model: String, effort: String) async throws {
        struct Receipt: Decodable {
            let ok: Bool
            let provider: String
            let model: String
            let reasoningEffort: String
        }
        let body = try JSONEncoder().encode(["action": "model-check"])
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, operationTimeout: 60)
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.ok, receipt.provider == provider, receipt.model == model, receipt.reasoningEffort == effort else {
            throw HubAttachmentError.invalidResponse
        }
    }

    public func knowledgeCurationReview(_ entry: HubKnowledgeActivity.Entry) async throws -> HubKnowledgeCurationReview {
        guard entry.status == "review", !entry.id.isEmpty else { throw HubAttachmentError.invalidResponse }
        let review: HubKnowledgeCurationReview = try await readKnowledge("review", arguments: ["id": entry.id])
        guard Self.isScreenshotID(review.reviewHash) else { throw HubAttachmentError.invalidResponse }
        return review
    }

    public func decideKnowledgeCuration(_ entry: HubKnowledgeActivity.Entry, review: HubKnowledgeCurationReview, approve: Bool) async throws {
        guard entry.status == "review", !entry.id.isEmpty, entry.id.utf8.count <= 1_024 else { throw HubAttachmentError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: ["action": "review", "id": entry.id, "approve": approve, "reviewHash": review.reviewHash])
        _ = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, operationTimeout: 60)
    }

    public func knowledgeProfileReview() async throws -> HubKnowledgeProfileReview {
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "organization"),
        ], maxBytes: 12_000_000)
        return try JSONDecoder().decode(HubKnowledgeProfileReview.self, from: data)
    }

    public func decideKnowledgeProfile(_ suggestion: HubKnowledgeProfileReview.Suggestion, decision: HubKnowledgeProfileReview.Decision) async throws {
        guard !suggestion.id.isEmpty, suggestion.id.utf8.count <= 1_024,
              suggestion.status == (decision == .undo ? "applied" : "pending") else { throw HubAttachmentError.invalidResponse }
        let command = ["action": "profile-review", "id": suggestion.id, "decision": decision.rawValue]
        let body = try JSONSerialization.data(withJSONObject: command)
        _ = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
    }

    /// Applies (or sets aside) the library plan Knowledge AI proposed.
    public func decideLibraryPlan(id: String, approve: Bool) async throws {
        guard !id.isEmpty, id.utf8.count <= 100 else { throw HubAttachmentError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: ["action": "library-decide", "id": id, "approve": approve] as [String: Any])
        _ = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, operationTimeout: 60)
    }

    public func processKnowledgeQueue() async throws -> HubKnowledgeStatus {
        let body = try JSONSerialization.data(withJSONObject: ["action": "process"])
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
        return try JSONDecoder().decode(HubKnowledgeStatus.self, from: data)
    }

    public func retryFailedKnowledge() async throws -> Int {
        struct Receipt: Decodable { let queued: Int }
        let body = try JSONSerialization.data(withJSONObject: ["action": "retry-failed"])
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
        return try JSONDecoder().decode(Receipt.self, from: data).queued
    }

    public func knowledgeBackups(offset: Int = 0) async throws -> HubKnowledgeBackups {
        guard offset >= 0 else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "backups"), URLQueryItem(name: "offset", value: String(offset)),
        ], operationTimeout: 60)
        let page = try JSONDecoder().decode(HubKnowledgeBackups.self, from: data)
        guard page.total >= 0, page.items.count <= 30, page.nextOffset.map({ $0 > offset }) ?? true,
              Set(page.items.map(\.id)).count == page.items.count,
              page.items.allSatisfy({ $0.at.isFinite && (0...9_007_199_254_740_991).contains($0.at) && $0.records >= 0 && $0.bytes >= 0 }) else {
            throw HubAttachmentError.invalidResponse
        }
        return page
    }

    public func createKnowledgeBackup() async throws -> HubKnowledgeBackups.Copy {
        struct Receipt: Decodable { let verified: Bool }
        let data = try await knowledgeBackupOperation(["action": "backup-create"])
        let decoder = JSONDecoder()
        guard try decoder.decode(Receipt.self, from: data).verified else { throw HubAttachmentError.invalidResponse }
        return try decoder.decode(HubKnowledgeBackups.Copy.self, from: data)
    }

    public func verifyKnowledgeBackup(_ id: UUID) async throws -> Int {
        struct Receipt: Decodable { let id: UUID; let verified: Bool; let files: Int }
        let data = try await knowledgeBackupOperation(["action": "backup-verify", "id": id.uuidString.lowercased()])
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.id == id, receipt.verified, receipt.files >= 0 else { throw HubAttachmentError.invalidResponse }
        return receipt.files
    }

    public func restoreKnowledgeBackupCopy(_ id: UUID) async throws -> HubKnowledgeRestoredCopy {
        let data = try await knowledgeBackupOperation(["action": "backup-restore-copy", "id": id.uuidString.lowercased()])
        let restored = try JSONDecoder().decode(HubKnowledgeRestoredCopy.self, from: data)
        guard !restored.activated, restored.backgroundWork == "paused-for-review",
              !restored.vault.isEmpty, !restored.root.isEmpty else { throw HubAttachmentError.invalidResponse }
        return restored
    }

    private func knowledgeBackupOperation(_ command: [String: String]) async throws -> Data {
        try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: JSONEncoder().encode(command),
                              operationTimeout: 180)
    }

    private func archiveRead(_ view: String, arguments: [URLQueryItem], offset: Int) async throws -> Data {
        guard offset >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: view), URLQueryItem(name: "offset", value: String(offset)),
        ] + arguments, operationTimeout: 60)
    }

    public func knowledgeArchives(offset: Int = 0) async throws -> HubKnowledgeArchivePage {
        let data = try await archiveRead("import-batches", arguments: [], offset: offset)
        let page = try JSONDecoder().decode(HubKnowledgeArchivePage.self, from: data)
        guard page.nextOffset.map({ $0 > offset }) ?? true else { throw HubAttachmentError.invalidResponse }
        return page
    }

    public func knowledgeArchive(_ id: UUID, offset: Int = 0) async throws -> HubKnowledgeArchivePreview {
        let data = try await archiveRead("import-batch", arguments: [
            URLQueryItem(name: "id", value: id.uuidString.lowercased()),
        ], offset: offset)
        let preview = try decodeArchivePreview(data, offset: offset)
        guard preview.id == id else { throw HubAttachmentError.invalidResponse }
        return preview
    }

    public func knowledgeArchiveMessages(_ id: UUID, recordID: String, offset: Int = 0) async throws -> HubKnowledgeArchiveMessages {
        guard !recordID.isEmpty, recordID.utf8.count <= 512 else { throw HubAttachmentError.invalidResponse }
        let data = try await archiveRead("import-record", arguments: [
            URLQueryItem(name: "id", value: id.uuidString.lowercased()), URLQueryItem(name: "record", value: recordID),
        ], offset: offset)
        let page = try JSONDecoder().decode(HubKnowledgeArchiveMessages.self, from: data)
        guard page.id == recordID, page.messages.count <= 8, page.nextOffset.map({ $0 > offset }) ?? true else {
            throw HubAttachmentError.invalidResponse
        }
        return page
    }


    public func keepKnowledgeArchivePrivate(_ id: UUID) async throws {
        _ = try await archiveCommand(["action": "archive-import", "id": id.uuidString.lowercased()])
    }

    public func admitKnowledgeArchive(_ preview: HubKnowledgeArchivePreview, recordIDs: [String]) async throws -> HubKnowledgeArchiveAdmission {
        guard preview.state != "failed", Self.isScreenshotID(preview.previewHash), (1...50).contains(recordIDs.count),
              Set(recordIDs).count == recordIDs.count,
              recordIDs.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 }) else { throw HubAttachmentError.invalidResponse }
        let data = try await archiveCommand(["action": "start-import", "id": preview.id.uuidString.lowercased(),
                                             "previewHash": preview.previewHash, "recordIds": recordIDs])
        return try JSONDecoder().decode(HubKnowledgeArchiveAdmission.self, from: data)
    }

    public func withdrawKnowledgeArchive(_ id: UUID) async throws -> HubKnowledgeArchiveWithdrawal {
        let data = try await archiveCommand(["action": "withdraw-import", "id": id.uuidString.lowercased()])
        return try JSONDecoder().decode(HubKnowledgeArchiveWithdrawal.self, from: data)
    }

    private func archiveCommand(_ command: [String: Any]) async throws -> Data {
        try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"],
                              body: JSONSerialization.data(withJSONObject: command), operationTimeout: 180)
    }

    func decodeArchivePreview(_ data: Data, offset: Int) throws -> HubKnowledgeArchivePreview {
        let preview = try JSONDecoder().decode(HubKnowledgeArchivePreview.self, from: data)
        guard preview.records.count <= 50, Set(preview.records.map(\.id)).count == preview.records.count,
              preview.nextOffset.map({ $0 > offset }) ?? true else { throw HubAttachmentError.invalidResponse }
        return preview
    }

    public func knowledgeDomains() async throws -> HubKnowledgeDomains {
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "domains"),
        ], maxBytes: 12_000_000)
        let value = try JSONDecoder().decode(HubKnowledgeDomains.self, from: data)
        guard value.revision >= 0, Set(value.domains.map(\.id)).count == value.domains.count,
              Set(value.nodes.map(\.id)).count == value.nodes.count else { throw HubAttachmentError.invalidResponse }
        return value
    }

    public func changeKnowledgeDomains(_ changes: [HubKnowledgeDomains.Change], revision: Int, maxActiveDomains: Int? = nil) async throws {
        let operations = changes.flatMap(\.operations)
        guard revision >= 0, !operations.isEmpty || maxActiveDomains != nil else { throw HubAttachmentError.invalidResponse }
        var command: [String: Any] = ["action": "domains", "revision": revision, "operations": operations]
        if let maxActiveDomains { command["maxActiveDomains"] = maxActiveDomains }
        try await writeKnowledgeDomainChange(command)
    }

    public func knowledgeDomainPreview(_ id: String) async throws -> HubKnowledgeDomains.Preview {
        guard !id.isEmpty, id.utf8.count <= 1_024 else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], query: [
            URLQueryItem(name: "view", value: "domain-preview"), URLQueryItem(name: "id", value: id),
        ], maxBytes: 12_000_000)
        let preview = try JSONDecoder().decode(HubKnowledgeDomains.Preview.self, from: data)
        guard preview.id == id, preview.revision >= 0, preview.affectedRecords >= 0,
              Self.isScreenshotID(preview.previewHash), preview.proposal.status == "pending" else {
            throw HubAttachmentError.invalidResponse
        }
        return preview
    }

    public func reviewKnowledgeDomain(_ preview: HubKnowledgeDomains.Preview, approve: Bool) async throws {
        var command: [String: Any] = ["action": "domain-review", "revision": preview.revision, "id": preview.id, "approve": approve]
        if approve { command["previewHash"] = preview.previewHash }
        try await writeKnowledgeDomainChange(command)
    }

    public func undoKnowledgeDomain(_ change: HubKnowledgeDomains.Audit, revision: Int) async throws {
        guard revision >= 0, change.undone != true, !change.id.isEmpty else { throw HubAttachmentError.invalidResponse }
        try await writeKnowledgeDomainChange(["action": "domain-undo", "revision": revision, "id": change.id])
    }

    public func knowledgeOrganizationExcerpt(_ id: String, offset: Int = 0) async throws -> HubKnowledgeDomains.SourceExcerpt {
        guard !id.isEmpty, offset >= 0 else { throw HubAttachmentError.invalidResponse }
        let excerpt: HubKnowledgeDomains.SourceExcerpt = try await readKnowledge("organization-source", arguments: ["id": id, "offset": String(offset)])
        guard excerpt.nodeId == id, Self.isScreenshotID(excerpt.hash), excerpt.start >= 0,
              excerpt.start <= offset, offset - excerpt.start <= 1, excerpt.end > excerpt.start,
              excerpt.end <= excerpt.totalChars, excerpt.end - excerpt.start == excerpt.content.utf16.count,
              excerpt.nextOffset.map({ $0 == excerpt.end && $0 < excerpt.totalChars }) ?? true else {
            throw HubAttachmentError.invalidResponse
        }
        return excerpt
    }

    public func knowledgeSuggestedGroups(offset: Int = 0) async throws -> HubKnowledgeDomains.SuggestedGroups {
        guard offset >= 0 else { throw HubAttachmentError.invalidResponse }
        let page: HubKnowledgeDomains.SuggestedGroups = try await readKnowledge("communities", arguments: ["offset": String(offset)])
        guard Self.isScreenshotID(page.inputHash), page.nextOffset.map({ $0 > offset }) ?? true else {
            throw HubAttachmentError.invalidResponse
        }
        return page
    }

    public func knowledgeSuggestedSources(id: String, version: String, offset: Int = 0) async throws -> HubKnowledgeDomains.SuggestedSources {
        guard !id.isEmpty, Self.isScreenshotID(version), offset >= 0 else { throw HubAttachmentError.invalidResponse }
        let page: HubKnowledgeDomains.SuggestedSources = try await readKnowledge("community", arguments: ["id": id, "version": version, "offset": String(offset)])
        guard page.id == id, page.inputHash == version, page.nextOffset.map({ $0 > offset }) ?? true else {
            throw HubAttachmentError.invalidResponse
        }
        return page
    }

    public func queueKnowledgeOrganization(notes: Set<String>, excerpts: [HubKnowledgeDomains.SourceExcerpt]) async throws -> HubKnowledgeDomains.OrganizationReceipt {
        let excerptIDs = Set(excerpts.map(\.nodeId))
        guard (1...10).contains(notes.count), excerptIDs.count == excerpts.count, excerptIDs.isSubset(of: notes),
              notes.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1_024 }) else { throw HubAttachmentError.invalidResponse }
        let windows = excerpts.sorted { $0.nodeId < $1.nodeId }.map { excerpt -> [String: Any] in
            ["nodeId": excerpt.nodeId, "hash": excerpt.hash, "start": excerpt.start, "end": excerpt.end]
        }
        let command: [String: Any] = ["action": "reorganize", "nodeIds": notes.sorted(), "windows": windows]
        let body = try JSONSerialization.data(withJSONObject: command)
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body)
        let receipt = try JSONDecoder().decode(HubKnowledgeDomains.OrganizationReceipt.self, from: data)
        guard receipt.queued == notes.count else { throw HubAttachmentError.invalidResponse }
        return receipt
    }

    private func writeKnowledgeDomainChange(_ command: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: command)
        guard body.count <= 200_000 else { throw HubAttachmentError.invalidResponse }
        _ = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"], body: body, maxBytes: 12_000_000)
    }

    public func saveKnowledgeSettings(_ settings: HubKnowledgeSettings) async throws -> HubKnowledgeStatus {
        struct Command: Encodable { let action = "settings"; let settings: HubKnowledgeSettings }
        let data = try await requestData("api/hub/memory", headers: ["x-hub-memory": "1"],
                                         body: JSONEncoder().encode(Command(settings: settings)))
        return try JSONDecoder().decode(HubKnowledgeStatus.self, from: data)
    }

    public func addTodo(id: UUID, title: String, horizon: HubHomePlanner.Horizon = .near) async throws -> HubHomePlanner {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.utf16.count <= 180 else { throw HubAttachmentError.invalidResponse }
        return try await changePlanner([
            "action": "save", "item": [
                "id": id.uuidString.lowercased(), "version": 0, "kind": "todo", "title": title,
                "details": "", "horizon": horizon.rawValue, "timeZone": TimeZone.current.identifier,
            ],
        ])
    }

    public func completeTodo(_ item: HubHomePlanner.Item) async throws -> HubHomePlanner {
        guard HubVoiceAPI.validID(item.id), item.kind == "todo", item.state == "open",
              !item.deleted, let version = item.version, version >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await changePlanner(["action": "complete", "id": item.id, "version": version])
    }

    public func restorePlannerItem(_ item: HubHomePlanner.Item) async throws -> HubHomePlanner {
        guard HubVoiceAPI.validID(item.id), item.deleted || item.state == "done",
              let version = item.version, version >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await changePlanner(["action": item.deleted ? "restore" : "reopen", "id": item.id, "version": version])
    }

    public func removePlannerItem(_ item: HubHomePlanner.Item) async throws -> HubHomePlanner {
        guard UUID(uuidString: item.id) != nil, !item.deleted, let version = item.version, version >= 0 else {
            throw HubAttachmentError.invalidResponse
        }
        return try await changePlanner(["action": "remove", "id": item.id, "version": version])
    }

    public func savePlannerItem(_ draft: HubPlannerDraft) async throws -> HubHomePlanner {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: draft.id) != nil, draft.version >= 0, !title.isEmpty, title.utf16.count <= 180,
              draft.details.utf16.count <= 4_000, let zone = TimeZone(identifier: draft.timeZone),
              draft.kind != .event || draft.date != nil || draft.start != nil else {
            throw HubAttachmentError.invalidResponse
        }
        if let end = draft.end {
            guard let start = draft.start, end > start else { throw HubAttachmentError.invalidResponse }
        }
        var value: [String: Any] = ["id": draft.id, "version": draft.version, "kind": draft.kind.rawValue,
                                    "title": title, "details": draft.details, "horizon": draft.horizon.rawValue, "timeZone": zone.identifier]
        let formatter = ISO8601DateFormatter()
        if let start = draft.start {
            value["start"] = formatter.string(from: start)
            if let end = draft.end { value["end"] = formatter.string(from: end) }
        } else if let date = draft.date {
            let dateOnly = DateFormatter()
            dateOnly.calendar = Calendar(identifier: .gregorian)
            dateOnly.locale = Locale(identifier: "en_US_POSIX")
            dateOnly.timeZone = zone
            dateOnly.dateFormat = "yyyy-MM-dd"
            value["date"] = dateOnly.string(from: date)
        }
        if draft.kind == .event, let repeats = draft.repeats, ["yearly", "monthly", "weekly"].contains(repeats) {
            value["repeat"] = repeats
        }
        let place = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.kind == .event, !place.isEmpty, place.count <= 200 { value["location"] = place }
        return try await changePlanner(["action": "save", "item": value])
    }

    /// Deletes a finished or removed item for good.
    public func purgePlannerItem(_ item: HubHomePlanner.Item) async throws -> HubHomePlanner {
        guard UUID(uuidString: item.id) != nil, let version = item.version, version >= 0 else { throw HubAttachmentError.invalidResponse }
        return try await changePlanner(["action": "purge", "id": item.id, "version": version])
    }

    /// Deletes every finished and removed item for good; open ones stay.
    public func clearPlannerHistory() async throws -> HubHomePlanner {
        try await changePlanner(["action": "clear"])
    }

    private func changePlanner(_ command: [String: Any]) async throws -> HubHomePlanner {
        let body = try JSONSerialization.data(withJSONObject: command)
        let data = try await requestData("api/hub/planner", headers: ["x-hub-planner": "1"], body: body)
        return try JSONDecoder().decode(HubHomePlanner.self, from: data)
    }

    public func sendNewChat(_ draft: String) async throws -> String {
        _ = try promptText(draft)
        let sessionID = try await createChat()
        try Task.checkCancellation()
        try await sendChat(draft, sessionID: sessionID)
        return sessionID
    }

    /// Asking again with the same id finds the same chat.
    public func createChat(workspaceID: String? = nil, sessionID chosen: String? = nil) async throws -> String {
        let sessionID = chosen ?? "session-" + UUID().uuidString.lowercased()
        var request = ["sessionId": sessionID]
        if let workspaceID {
            guard HubVoiceAPI.validID(workspaceID) else { throw HubChatSendError.rejected }
            request["workspaceId"] = workspaceID
        }
        let created = try await rpc("session/create", request: request)
        guard created["sessionId"] as? String == sessionID else { throw HubChatSendError.rejected }
        return sessionID
    }

    public func chatModels() async throws -> HubChatModels {
        let response = try await rpc("session/modelCatalog", arguments: [:], maxBytes: 8_388_608)
        return try JSONDecoder().decode(HubChatModels.self, from: JSONSerialization.data(withJSONObject: response))
    }

    public func selectChatModel(sessionID: String, provider: String, model: String, effort: String?) async throws -> HubChatModelSelection {
        guard HubVoiceAPI.validID(sessionID), !provider.isEmpty, provider.utf8.count <= 200,
              !model.isEmpty, model.utf8.count <= 512, (effort?.utf8.count ?? 0) <= 200 else { throw HubChatSendError.rejected }
        var request = ["sessionId": sessionID, "provider": provider, "model": model]
        if let effort, !effort.isEmpty { request["reasoningEffort"] = effort }
        let response = try await rpc("session/selectModel", request: request)
        guard let selected = response["selected"] as? [String: Any] else { throw HubAttachmentError.invalidResponse }
        return try JSONDecoder().decode(HubChatModelSelection.self, from: JSONSerialization.data(withJSONObject: selected))
    }

    public func renameChat(sessionID: String, title: String) async throws -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HubVoiceAPI.validID(sessionID), !name.isEmpty, name.utf8.count <= 960 else { throw HubChatSendError.rejected }
        let response = try await rpc("session/rename", request: ["sessionId": sessionID, "title": name])
        guard let saved = response["title"] as? String, !saved.isEmpty else { throw HubAttachmentError.invalidResponse }
        return saved
    }

    public func branchChat(sessionID: String, at sequence: Int) async throws -> String {
        guard HubVoiceAPI.validID(sessionID), (0...9_007_199_254_740_991).contains(sequence) else {
            throw HubChatSendError.rejected
        }
        let result = try await rpc("session/fork", request: ["sessionId": sessionID, "atSeq": sequence])
        guard let branch = result["sessionId"] as? String, HubVoiceAPI.validID(branch), branch != sessionID else {
            throw HubAttachmentError.invalidResponse
        }
        return branch
    }

    func promptText(_ draft: String) throws -> String {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 32_768 else { throw HubChatSendError.invalidDraft }
        return text
    }

    public func chatCommands(sessionID: String) async throws -> [HubChatCommand] {
        guard HubVoiceAPI.validID(sessionID),
              let value = try await rpcValue("commands/list", arguments: ["agentId": sessionID], maxBytes: 524_288) as? [Any] else {
            throw HubAttachmentError.invalidResponse
        }
        return try JSONDecoder().decode([HubChatCommand].self, from: JSONSerialization.data(withJSONObject: value))
    }

    public func chatSkills(sessionID: String) async throws -> [HubChatSkill] {
        struct Catalog: Decodable { let skills: [HubChatSkill] }
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let value = try await rpc("skills/list", request: ["sessionId": sessionID], maxBytes: 524_288)
        return try JSONDecoder().decode(Catalog.self, from: JSONSerialization.data(withJSONObject: value)).skills
    }

    public func runChatCommand(_ line: String, sessionID: String, photos: [HubChatPhoto]) async throws -> HubChatCommandReceipt? {
        guard HubVoiceAPI.validID(sessionID), HubChatCommand.leadingName(in: line) != nil,
              line.utf8.count <= 32_768, photos.count <= 8,
              photos.allSatisfy(Self.validChatPhoto) else { throw HubChatSendError.invalidDraft }
        let images = photos.map { ["mediaType": $0.mediaType, "name": $0.name, "data": $0.data.base64EncodedString()] }
        do {
            let value = try await rpcValue("commands/execute", arguments: ["agentId": sessionID, "line": line, "images": images],
                                           maxBytes: 524_288)
            if value == nil || value is NSNull { return nil }
            guard let receipt = value as? [String: Any] else { throw HubAttachmentError.invalidResponse }
            return try JSONDecoder().decode(HubChatCommandReceipt.self, from: JSONSerialization.data(withJSONObject: receipt))
        } catch HubChatSendError.signInRequired {
            throw HubChatSendError.signInRequired
        } catch {
            throw HubChatSendError.unknownDelivery(sessionID: sessionID)
        }
    }

    private static func validChatPhoto(_ photo: HubChatPhoto) -> Bool {
        ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(photo.mediaType) &&
            !photo.data.isEmpty && photo.data.count <= 20 * 1_024 * 1_024 && photo.name.utf8.count <= 240
    }

    public func sendChat(_ draft: String, sessionID: String, files: [String] = [], photos: [HubChatPhoto] = [],
                         delivery: HubChatPreferences.Delivery = .queue) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubChatSendError.rejected }
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.utf8.count <= 32_768, !input.isEmpty || !files.isEmpty || !photos.isEmpty,
              files.count + photos.count <= 8, files.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 262_144 }),
              photos.allSatisfy(Self.validChatPhoto) else { throw HubChatSendError.invalidDraft }
        if photos.isEmpty, let uploads = HubSentFiles.uploads(files) {
            return try await sendUploads(input, sessionID: sessionID, uploads: uploads, delivery: delivery)
        }
        let text = ([input].filter { !$0.isEmpty } + files).joined(separator: "\n\n")
        var content = text.isEmpty ? [] : [["type": "text", "text": text]]
        content.append(contentsOf: photos.map {
            ["type": "image", "mediaType": $0.mediaType, "name": $0.name, "data": $0.data.base64EncodedString()]
        })
        do {
            let receipt = try await rpc("session/prompt", request: [
                "requestId": UUID().uuidString.lowercased(),
                "sessionId": sessionID,
                "mode": delivery.rawValue,
                "content": content,
                "clientTimeZone": TimeZone.current.identifier,
            ])
            guard receipt["accepted"] as? Bool == true else {
                throw HubChatSendError.unknownDelivery(sessionID: sessionID)
            }
        } catch HubChatSendError.signInRequired {
            throw HubChatSendError.signInRequired
        } catch HubChatSendError.rejected {
            throw HubChatSendError.rejected
        } catch {
            throw HubChatSendError.unknownDelivery(sessionID: sessionID)
        }
    }

    public func cancelChat(sessionID: String) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubChatSendError.rejected }
        let receipt = try await rpc("session/cancel", request: ["sessionId": sessionID])
        guard receipt["accepted"] as? Bool == true else { throw HubChatSendError.rejected }
    }

    public func updateChatQueue(sessionID: String, item: HubQueuedChatMessage, action: HubChatQueueAction) async throws {
        guard HubVoiceAPI.validID(sessionID), !item.id.isEmpty, item.id.utf8.count <= 512,
              item.placement != .context else { throw HubChatSendError.invalidDraft }
        let operation: [String: Any]
        switch action {
        case .edit(let text):
            guard item.canEdit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= 32_768 else { throw HubChatSendError.invalidDraft }
            operation = ["kind": "edit", "content": [["type": "text", "text": text]]]
        case .remove:
            operation = ["kind": "remove"]
        case .steer:
            guard item.placement == .queued else { throw HubChatSendError.invalidDraft }
            operation = ["kind": "steer"]
        }
        let receipt = try await rpc("session/updateQueue", request: ["sessionId": sessionID, "itemId": item.id, "action": operation])
        guard receipt["accepted"] as? Bool == true else { throw HubAttachmentError.invalidResponse }
    }

    public func chatScreenshots(sessionID: String) async throws -> [HubChatScreenshot] {
        try await chatArtifacts(sessionID: sessionID).screenshots
    }

    public func chatArtifacts(sessionID: String) async throws -> HubChatArtifacts {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/artifacts", headers: ["x-hub-daily-use": "1", "x-hub-session": sessionID])
        let catalog = try JSONDecoder().decode(HubChatArtifacts.self, from: data)
        guard catalog.screenshots.allSatisfy({ Self.isScreenshotID($0.id) }),
              Set(catalog.screenshots.map(\.id)).count == catalog.screenshots.count,
              catalog.artifacts?.allSatisfy({ Self.isScreenshotID($0.id) }) != false else {
            throw HubAttachmentError.invalidResponse
        }
        return catalog
    }

    public func chatAppDocument(sessionID: String, id: String) async throws -> HubConversationAppDocument {
        guard HubVoiceAPI.validID(sessionID), Self.isScreenshotID(id) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/artifacts", headers: [
            "x-hub-daily-use": "1", "x-hub-session": sessionID, "x-hub-artifact": id,
        ], maxBytes: 10_000_000)
        let document = try JSONDecoder().decode(HubConversationAppDocument.self, from: data)
        guard document.document.hasPrefix("<!doctype html><html><head>"), document.document.utf8.count <= 6_000_000 else {
            throw HubAttachmentError.invalidResponse
        }
        return document
    }

    public func conversationFiles(sessionID: String) async throws -> [HubConversationFile]? {
        struct Catalog: Decodable { let files: [HubConversationFile]? }
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/artifacts", headers: [
            "x-hub-daily-use": "1", "x-hub-session": sessionID, "x-hub-artifact-format": "file",
        ], maxBytes: 1_048_576)
        guard let files = try JSONDecoder().decode(Catalog.self, from: data).files else { return nil }
        guard files.count <= 250, Set(files.map(\.id)).count == files.count,
              files.allSatisfy(Self.validConversationFile) else { throw HubAttachmentError.invalidResponse }
        return files
    }

    public func conversationFileBytes(sessionID: String, file: HubConversationFile) async throws -> Data {
        struct Receipt: Decodable {
            let id: String
            let name: String
            let bytes: Int
            let sha256: String
            let data: String
        }
        guard HubVoiceAPI.validID(sessionID), Self.validConversationFile(file) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/artifacts", headers: [
            "x-hub-daily-use": "1", "x-hub-session": sessionID, "x-hub-artifact-format": "file", "x-hub-artifact": file.id,
        ], maxBytes: 28_500_000, operationTimeout: 90)
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.id == file.id, receipt.name == file.name, receipt.bytes == file.bytes, receipt.sha256 == file.sha256,
              let bytes = Data(base64Encoded: receipt.data), bytes.count == file.bytes,
              HubAttachmentStore.digest(bytes) == file.sha256 else { throw HubAttachmentError.invalidResponse }
        return bytes
    }

    fileprivate static func validConversationFile(_ file: HubConversationFile) -> Bool {
        Self.isScreenshotID(file.id) && Self.isScreenshotID(file.sha256) && (0...20_971_520).contains(file.bytes) &&
            !file.name.isEmpty && file.name.utf8.count <= 1_024 && file.name != "." && file.name != ".." &&
            !file.name.contains("/") && !file.name.contains("\\") &&
            file.name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    public func chatPresentation(sessionID: String) async throws -> HubChatPresentation? {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/presentation", headers: ["x-hub-session": sessionID], maxBytes: 4_096)
        return try JSONDecoder().decode(HubChatPresentation.Summary.self, from: data).presentation
    }

    public func chatPresentationDocument(sessionID: String, id: UUID) async throws -> String {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidResponse }
        let data = try await requestData("api/hub/presentation-document", headers: [
            "x-hub-session": sessionID, "x-hub-presentation": id.uuidString.lowercased(),
        ], maxBytes: 10_000_000)
        return try HubChatPresentation.decodeDocument(data)
    }

    public func browserTabs() async throws -> [HubBrowserTab] {
        let body = Data(#"{"type":"list"}"#.utf8)
        let data = try await requestData("api/hub/browser-view", headers: ["x-hub-browser-view": "1"],
                                         body: body, maxBytes: 5_000_000)
        let tabs = try JSONDecoder().decode([HubBrowserTab].self, from: data)
        guard tabs.count <= 32, tabs.allSatisfy(\.isValid), Set(tabs.map(\.id)).count == tabs.count else {
            throw HubAttachmentError.invalidResponse
        }
        return tabs
    }

    public func browserFrame(for tab: HubBrowserTab) async throws -> HubBrowserFrame {
        struct Frame: Decodable {
            let tab: HubBrowserTab
            let capturedAt: Int64
            let width: Int
            let height: Int
            let mimeType: String
            let data: String
        }
        guard tab.isValid else { throw HubAttachmentError.invalidResponse }
        let body = try JSONEncoder().encode([
            "type": "frame", "sessionId": tab.sessionId, "ownerSessionId": tab.ownerSessionId,
        ])
        let data = try await requestData("api/hub/browser-view", headers: ["x-hub-browser-view": "1"],
                                         body: body, maxBytes: 3_300_000)
        let frame = try JSONDecoder().decode(Frame.self, from: data)
        guard frame.tab.isValid, frame.tab.id == tab.id, frame.mimeType == "image/jpeg",
              (0...9_007_199_254_740_991).contains(frame.capturedAt), (1...1_024).contains(frame.width),
              (1...4_096).contains(frame.height), frame.data.utf8.count <= 3_000_000,
              let jpeg = Data(base64Encoded: frame.data), jpeg.starts(with: [0xff, 0xd8, 0xff]) else {
            throw HubAttachmentError.invalidResponse
        }
        return HubBrowserFrame(tab: frame.tab, width: frame.width, height: frame.height, jpeg: jpeg)
    }

    public func chatPreferences() async throws -> HubChatPreferences {
        let description = try await rpc("settings/describe", arguments: [:], maxBytes: 4_194_304)
        guard let namespaces = description["namespaces"] as? [[String: Any]],
              let writable = description["writable"] as? Bool else { throw HubAttachmentError.invalidResponse }
        var fields: [String: [String: Any]] = [:]
        var revisions: [String: Int] = [:]
        for item in namespaces {
            guard let name = item["ns"] as? String, ["ui-theme", "ui-conversation", "ui-chat", "locale"].contains(name),
                  let value = item["value"] as? [String: Any], let revision = item["revision"] as? Int, revision >= 0 else { continue }
            guard revisions[name] == nil else { throw HubAttachmentError.invalidResponse }
            fields[name] = value
            revisions[name] = revision
        }
        guard let size = fields["ui-theme"]?["fontSize"] as? Int, (12...17).contains(size),
              let enter = fields["ui-conversation"]?["busyEnter"] as? String, let delivery = HubChatPreferences.Delivery(rawValue: enter),
              let view = fields["ui-chat"]?["transcriptView"] as? String, let transcript = HubChatPreferences.Transcript(rawValue: view) else {
            throw HubAttachmentError.invalidResponse
        }
        let appearance = (fields["ui-theme"]?["preference"] as? String).flatMap(HubChatPreferences.Appearance.init(rawValue:)) ?? .system
        let locale = fields["locale"]?["preference"] as? String
        let language = locale?.range(of: "^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$", options: .regularExpression) != nil ? locale : nil
        return HubChatPreferences(fontSize: size, busyEnter: delivery, transcript: transcript, appearance: appearance,
                                  interfaceLanguage: language, writable: writable, revisions: revisions)
    }

    public func updateChatPreferences(_ change: HubChatPreferences.Change, from preferences: HubChatPreferences) async throws -> HubChatPreferences {
        let field = change.field
        guard preferences.writable, let revision = preferences.revisions[field.namespace] else { throw HubChatSendError.rejected }
        if case .fontSize(let size) = change, !(12...17).contains(size) { throw HubChatSendError.rejected }
        let receipt = try await rpc("settings/update", arguments: [
            "ns": field.namespace, "patch": [field.key: field.value], "expectedRevision": revision,
        ])
        guard receipt["ns"] as? String == field.namespace else { throw HubAttachmentError.invalidResponse }
        return try await chatPreferences()
    }

    public struct WorkspaceSnapshot: Decodable {
        public let items: [HubWorkspaceItem]
        public let archivedSessionIds: [String]
    }

    public func workspaces() async throws -> WorkspaceSnapshot {
        struct Baseline: Decodable {
            let type: String
            let value: WorkspaceSnapshot
        }
        let (socket, streamSession) = try await remoteSocket()
        defer { streamSession.invalidateAndCancel() }
        let streamID = UUID().uuidString.lowercased()
        let frame = try Self.remoteOpen(streamID: streamID, endpoint: "workspace/follow", arguments: [:])
        let deadline = Task {
            try await Task.sleep(nanoseconds: 12_000_000_000)
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { deadline.cancel(); socket.cancel(with: .normalClosure, reason: nil) }
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            socket.resume()
            try await socket.send(.string(frame))
            while !Task.isCancelled {
                guard case .string(let text) = try await socket.receive(),
                      let envelope = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                    throw HubAttachmentError.invalidResponse
                }
                guard envelope["streamId"] as? String == streamID else { continue }
                guard envelope["type"] as? String == "item", let item = envelope["value"] as? [String: Any] else {
                    throw HubAttachmentError.unavailable
                }
                let baseline = try JSONDecoder().decode(Baseline.self, from: JSONSerialization.data(withJSONObject: item))
                let workspaces = baseline.value.items
                guard baseline.type == "baseline", workspaces.allSatisfy(\.isValid),
                      Set(workspaces.map(\.id)).count == workspaces.count,
                      baseline.value.archivedSessionIds.allSatisfy(HubVoiceAPI.validID) else { throw HubAttachmentError.invalidResponse }
                return baseline.value
            }
            throw CancellationError()
        }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
    }

    public func moveWorkspace(_ id: String, before anchor: String?) async throws -> [String] {
        guard HubVoiceAPI.validID(id), anchor != id, anchor.map(HubVoiceAPI.validID) ?? true else {
            throw HubAttachmentError.invalidFile
        }
        var request = ["workspaceId": id]
        if let anchor { request["beforeWorkspaceId"] = anchor }
        let value = try await rpc("workspace/insertBefore", request: request, maxBytes: 4_194_304)
        guard let order = value["workspaceIds"] as? [String], order.contains(id), order.allSatisfy(HubVoiceAPI.validID),
              Set(order).count == order.count else { throw HubAttachmentError.invalidResponse }
        return order
    }

    public func moveWorkspaceSession(_ id: String, in workspaceID: String, before anchor: String?) async throws -> HubWorkspaceItem {
        guard HubVoiceAPI.validID(id), HubVoiceAPI.validID(workspaceID), anchor != id, anchor.map(HubVoiceAPI.validID) ?? true else {
            throw HubAttachmentError.invalidFile
        }
        var request = ["workspaceId": workspaceID, "sessionId": id]
        if let anchor { request["beforeSessionId"] = anchor }
        let workspace = try Self.workspaceMutation(await rpc("workspace/insertSessionBefore", request: request, maxBytes: 4_194_304))
        guard workspace.id == workspaceID, workspace.sessionIds.contains(id) else { throw HubAttachmentError.invalidResponse }
        return workspace
    }

    public func archiveWorkspaceSession(_ id: String) async throws -> Set<String> {
        guard HubVoiceAPI.validID(id) else { throw HubAttachmentError.invalidFile }
        let value = try await rpc("workspace/archiveSession", request: ["sessionId": id], maxBytes: 4_194_304)
        guard let archived = value["archivedSessionIds"] as? [String], archived.contains(id),
              archived.allSatisfy(HubVoiceAPI.validID) else { throw HubAttachmentError.invalidResponse }
        return Set(archived)
    }

    public func createWorkspaceDirectory(parent: String, name: String) async throws -> String {
        let segment = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !parent.isEmpty, parent.utf8.count <= 32_768, !segment.isEmpty, segment.utf8.count <= 255,
              segment != ".", segment != "..", !segment.contains("/"), !segment.contains("\\"),
              segment.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw HubAttachmentError.invalidFile
        }
        let method = "directoryPicker/createDirectory"
        guard let path = try await rpcValue(method, arguments: ["path": parent, "name": segment]) as? String,
              !path.isEmpty, path.utf8.count <= 32_768, path != parent else { throw HubAttachmentError.invalidResponse }
        return path
    }

    public func workspaceChatTitles() async throws -> [String: HubConversationChoice] {
        struct Catalog: Decodable {
            let items: [Item]
            struct Item: Decodable {
                let sessionId: String
                let updatedAt: Double
                let projections: Projection?
                struct Projection: Decodable {
                    let values: Values?
                    struct Values: Decodable { let title: String? }
                }
            }
        }
        // The host's descriptor names this argument `_request` (an unused,
        // reserved list request); sending `request` is rejected.
        let result = try await rpc("session/list", arguments: ["_request": [String: Any]()], maxBytes: 16_777_216)
        let catalog = try JSONDecoder().decode(Catalog.self, from: JSONSerialization.data(withJSONObject: result))
        return catalog.items.reduce(into: [:]) { byID, item in
            guard HubVoiceAPI.validID(item.sessionId), item.updatedAt.isFinite, item.updatedAt >= 0 else { return }
            let title = item.projections?.values?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            byID[item.sessionId] = HubConversationChoice(sessionId: item.sessionId,
                title: title.isEmpty ? "Untitled conversation" : String(title.prefix(240)), updatedAt: item.updatedAt)
        }
    }

    // MARK: Projects

    public func projects() async throws -> HubProjectsSnapshot {
        let data = try await requestData("api/hub/projects", headers: ["x-hub-projects": "1"], maxBytes: 8_388_608)
        return try JSONDecoder().decode(HubProjectsSnapshot.self, from: data)
    }

    public func changeProject(_ change: HubProjectChange) async throws -> HubProjectsSnapshot {
        let body = try JSONSerialization.data(withJSONObject: change.command)
        guard body.count <= 60_000 else { throw HubAttachmentError.tooLarge }
        let data = try await requestData("api/hub/projects", headers: ["x-hub-projects": "1"], body: body, maxBytes: 8_388_608)
        return try JSONDecoder().decode(HubProjectsSnapshot.self, from: data)
    }

    // MARK: Archived chats

    public func archivedSessionIDs() async throws -> [String] {
        let data = try await requestData("api/hub/archive", headers: ["x-hub-archive": "1"], maxBytes: 2_097_152)
        return try Self.archived(data)
    }

    /// Brings an archived chat back into the lists, in its old place.
    public func unarchive(_ sessionID: String) async throws -> [String] {
        guard HubVoiceAPI.validID(sessionID) else { throw HubAttachmentError.invalidFile }
        let body = try JSONSerialization.data(withJSONObject: ["action": "unarchive", "sessionId": sessionID])
        let data = try await requestData("api/hub/archive", headers: ["x-hub-archive": "1"], body: body, maxBytes: 2_097_152)
        let ids = try Self.archived(data)
        guard !ids.contains(sessionID) else { throw HubAttachmentError.invalidResponse }
        return ids
    }

    private static func archived(_ data: Data) throws -> [String] {
        struct Archive: Decodable { let archivedSessionIds: [String] }
        let ids = try JSONDecoder().decode(Archive.self, from: data).archivedSessionIds
        guard ids.allSatisfy(HubVoiceAPI.validID) else { throw HubAttachmentError.invalidResponse }
        return ids
    }

    // MARK: Apps page

    public func apps() async throws -> HubAppsSnapshot {
        let data = try await requestData("api/hub/apps", headers: ["x-hub-apps": "1"], maxBytes: 2_097_152)
        return try JSONDecoder().decode(HubAppsSnapshot.self, from: data)
    }

    /// The app's HTML, to run in the app's sealed web view.
    public func appHTML(_ app: HubApp) async throws -> String {
        guard UUID(uuidString: app.id) != nil else { throw HubAttachmentError.invalidFile }
        let data = try await requestData("apps/run/\(app.id.lowercased())", headers: [:], mediaTypes: ["text/html"], maxBytes: 4_200_000)
        guard let html = String(data: data, encoding: .utf8) else { throw HubAttachmentError.invalidResponse }
        return html
    }

    public enum AppAction {
        case share(hours: Int), unshare, remove, restore, rename(String), accountKey(String)
    }

    public func change(_ app: HubApp?, _ action: AppAction) async throws -> HubAppsSnapshot {
        var body: [String: Any] = [:]
        if let app { body["id"] = app.id }
        switch action {
        case .share(let hours): body["action"] = "share"; body["hours"] = min(720, max(1, hours))
        case .unshare: body["action"] = "unshare"
        case .remove: body["action"] = "remove"
        case .restore: body["action"] = "restore"
        case .rename(let title): body["action"] = "rename"; body["title"] = String(title.prefix(60))
        case .accountKey(let key): body["action"] = "key"; body["apiKey"] = key
        }
        let data = try await requestData("api/hub/apps", headers: ["x-hub-apps": "1"], body: JSONSerialization.data(withJSONObject: body),
                                         maxBytes: 2_097_152, operationTimeout: 60)
        return try JSONDecoder().decode(HubAppsSnapshot.self, from: data)
    }

    public func createWorkspace(path: String) async throws -> HubWorkspaceItem {
        guard !path.isEmpty, path.utf8.count <= 32_768, !path.contains("\0") else { throw HubChatSendError.rejected }
        let value = try await rpc("workspace/create", request: ["path": path], maxBytes: 4_194_304)
        return try Self.workspaceMutation(value)
    }

    public func renameWorkspace(id: String, title: String) async throws -> HubWorkspaceItem {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HubVoiceAPI.validID(id), !name.isEmpty, name.utf8.count <= 4_096 else { throw HubChatSendError.rejected }
        let value = try await rpc("workspace/rename", request: ["workspaceId": id, "title": name], maxBytes: 4_194_304)
        let item = try Self.workspaceMutation(value)
        guard item.id == id else { throw HubAttachmentError.invalidResponse }
        return item
    }

    public func removeWorkspace(id: String) async throws {
        guard HubVoiceAPI.validID(id) else { throw HubChatSendError.rejected }
        let value = try await rpc("workspace/delete", request: ["workspaceId": id])
        guard value["deleted"] as? Bool == true else { throw HubAttachmentError.invalidResponse }
    }

    private static func workspaceMutation(_ value: [String: Any]) throws -> HubWorkspaceItem {
        guard let record = value["workspace"] as? [String: Any] else { throw HubAttachmentError.invalidResponse }
        let item = try JSONDecoder().decode(HubWorkspaceItem.self, from: JSONSerialization.data(withJSONObject: record))
        guard item.isValid else { throw HubAttachmentError.invalidResponse }
        return item
    }

    public func chatScreenshot(sessionID: String, id: String) async throws -> Data {
        guard HubVoiceAPI.validID(sessionID), Self.isScreenshotID(id) else { throw HubAttachmentError.invalidResponse }
        return try await requestData("api/hub/artifacts", headers: [
            "x-hub-daily-use": "1", "x-hub-session": sessionID, "x-hub-screenshot": id,
        ], mediaTypes: ["image/png", "image/jpeg", "image/webp"], maxBytes: 8 * 1024 * 1024)
    }

    public func chatPhoto(sessionID: String, photo: HubChatMessage.Photo) async throws -> Data {
        let maxBytes = 20 * 1_024 * 1_024
        guard HubVoiceAPI.validID(sessionID), photo.attachmentId.hasPrefix("sha256:"),
              Self.isScreenshotID(String(photo.attachmentId.dropFirst(7))),
              (1...maxBytes).contains(photo.bytes),
              ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(photo.mediaType) else {
            throw HubAttachmentError.invalidResponse
        }
        let response = try await rpc("session/attachment", request: [
            "sessionId": sessionID, "attachmentId": photo.attachmentId,
        ], maxBytes: maxBytes * 2)
        guard let ref = response["attachment"] as? [String: Any], ref["attachmentId"] as? String == photo.attachmentId,
              ref["mediaType"] as? String == photo.mediaType, ref["bytes"] as? Int == photo.bytes,
              let encoded = response["data"] as? String, let bytes = Data(base64Encoded: encoded),
              bytes.count == photo.bytes else { throw HubAttachmentError.invalidResponse }
        return bytes
    }

    static func isScreenshotID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// The live screen: what the assistant does, its picture, and control of the PC.
    public func liveScreenSocket() async throws -> (URLSessionWebSocketTask, URLSession) {
        try await remoteSocket("api/hub/live-screen", headers: ["x-hub-live-screen": "1"])
    }

    private func remoteSocket(_ path: String = "api/remote.mux", headers: [String: String] = [:]) async throws -> (URLSessionWebSocketTask, URLSession) {
        let httpsURL = server.origin.appendingPathComponent(path)
        guard var components = URLComponents(url: httpsURL, resolvingAgainstBaseURL: false) else {
            throw HubAttachmentError.invalidResponse
        }
        components.scheme = "wss"
        guard let url = components.url else { throw HubAttachmentError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: httpsURL))
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let streamConfiguration = session.configuration
        streamConfiguration.timeoutIntervalForResource = 604_800
        let streamSession = URLSession(configuration: streamConfiguration, delegate: HubNoRedirects(), delegateQueue: nil)
        let socket = streamSession.webSocketTask(with: request)
        socket.maximumMessageSize = 16 * 1_024 * 1_024
        return (socket, streamSession)
    }

    private static func remoteOpen(streamID: String, endpoint: String, arguments: [String: Any]) throws -> String {
        let envelope: [String: Any] = [
            "type": "open", "streamId": streamID, "endpoint": endpoint, "payload": ["args": arguments],
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: envelope), as: UTF8.self)
    }

    public func followChat(sessionID: String, queue: (@MainActor ([HubQueuedChatMessage]?) -> Void)? = nil,
                           update: @MainActor (HubChatSnapshot) async -> Void) async throws {
        guard HubVoiceAPI.validID(sessionID) else { throw HubChatSendError.rejected }
        #if DEBUG && targetEnvironment(simulator)
        if let simulatorChatFrames {
            var timeline = HubChatTimeline()
            await queue?([])
            for try await data in simulatorChatFrames(sessionID) {
                try Task.checkCancellation()
                if let change = try? Self.chatQueueUpdate(data, sessionID: sessionID) { await queue?(change.items); continue }
                let value = try JSONDecoder().decode(HubChatStreamFrame.Value.self, from: data)
                if value.type == "snapshot" { timeline.start(value) }
                else if value.type == "event", let event = value.event { timeline.apply(event) }
                await update(timeline.snapshot)
            }
            return
        }
        #endif
        let (socket, streamSession) = try await remoteSocket()
        defer { streamSession.invalidateAndCancel() }
        let streamID = UUID().uuidString.lowercased()
        let controlID = UUID().uuidString.lowercased()
        let message = try Self.remoteOpen(streamID: streamID, endpoint: "session/follow", arguments: [
            // A short opening window arrives fast; older messages come from the
            // compact history pages. 200 raw messages were 3-6 MB on busy chats.
            "request": ["address": ["kind": "session", "sessionId": sessionID], "maxMessages": 40],
        ])
        let deadline = Task {
            try await Task.sleep(nanoseconds: 12_000_000_000)
            socket.cancel(with: .goingAway, reason: nil)
        }
        // A line that died without a goodbye (Wi-Fi to mobile data, a sleeping
        // phone) looks open for minutes; asking for a sign of life finds it.
        let pulse = Task { await HubSocketPulse.watch(socket) }
        defer { deadline.cancel(); pulse.cancel(); socket.cancel(with: .normalClosure, reason: nil) }
        try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            socket.resume()
            try await socket.send(.string(message))
            if queue != nil {
                let control = try Self.remoteOpen(streamID: controlID, endpoint: "session/control", arguments: [:])
                try await socket.send(.string(control))
            }
            var timeline = HubChatTimeline()
            var opened = false
            // Text arrives a few characters at a time; redrawing the whole chat
            // for every piece made long answers stutter. Text pieces are shown
            // at most ~16 times a second; every other event shows at once.
            var lastShown: TimeInterval = 0
            struct Envelope: Decodable { let streamId: String? }
            let decoder = JSONDecoder()
            while !Task.isCancelled {
                guard case .string(let text) = try await socket.receive() else { throw HubAttachmentError.invalidResponse }
                let data = Data(text.utf8)
                if queue != nil, try decoder.decode(Envelope.self, from: data).streamId == controlID {
                    do {
                        if let change = try Self.chatQueueUpdate(data, sessionID: sessionID) { await queue?(change.items) }
                    } catch {
                        await queue?(nil)
                    }
                    continue
                }
                let frame = try decoder.decode(HubChatStreamFrame.self, from: data)
                guard frame.streamId == streamID else { continue }
                if frame.type == "error" || frame.type == "end" { throw HubAttachmentError.unavailable }
                guard frame.type == "item", let value = frame.value else { continue }
                if !opened, value.type == "snapshot", value.records != nil {
                    timeline.start(value)
                    opened = true
                    deadline.cancel()
                } else if opened, value.type == "event", let event = value.event {
                    timeline.apply(event)
                    if event.delta != nil, ProcessInfo.processInfo.systemUptime - lastShown < 0.06 { continue }
                } else {
                    continue
                }
                lastShown = ProcessInfo.processInfo.systemUptime
                await update(timeline.snapshot)
            }
            throw CancellationError()
        }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
    }

    struct ChatQueueUpdate {
        let items: [HubQueuedChatMessage]?
    }

    static func chatQueueUpdate(_ data: Data, sessionID: String) throws -> ChatQueueUpdate? {
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HubAttachmentError.invalidResponse
        }
        if let type = envelope["type"] as? String, type == "error" || type == "end" {
            return ChatQueueUpdate(items: nil)
        }
        guard let frame = envelope["value"] as? [String: Any] else { return nil }
        let records: [Any]
        switch frame["type"] as? String {
        case "baseline":
            guard let value = frame["value"] as? [String: Any], let queues = value["queues"] as? [String: Any] else {
                throw HubAttachmentError.invalidResponse
            }
            if let entry = queues[sessionID] {
                guard let items = entry as? [Any] else { throw HubAttachmentError.invalidResponse }
                records = items
            } else {
                records = []
            }
        case "queue":
            guard frame["sessionId"] as? String == sessionID else { return nil }
            guard let items = frame["items"] as? [Any] else { throw HubAttachmentError.invalidResponse }
            records = items
        default: return nil
        }
        let items = try JSONDecoder().decode([HubQueuedChatMessage].self, from: JSONSerialization.data(withJSONObject: records))
        let visible = items.filter { $0.placement != .context }
        guard Set(visible.map(\.id)).count == visible.count else { throw HubAttachmentError.invalidResponse }
        return ChatQueueUpdate(items: visible)
    }

    private enum HistoryResponseError: Error { case tooLarge }

    public func chatHistory(sessionID: String, through cursor: Int, before sequence: Int, maxRecords: Int = 200) async throws -> HubChatHistoryPage {
        guard HubVoiceAPI.validID(sessionID), sequence > 0, cursor >= sequence else {
            throw HubAttachmentError.invalidResponse
        }
        struct Page: Decodable {
            let records: [HubChatStreamFrame.Entry]
            let hasMore: Bool
        }
        guard (1...200).contains(maxRecords) else { throw HubAttachmentError.invalidResponse }
        // HUB's compact page holds about a dozen of the user's prompts in a
        // fraction of the size of a generic session page (which carried
        // streaming rows, system prompts and tool output, 3-6 MB for one or two
        // prompts). An older HUB without it falls back to the session page.
        var compact: Page?
        if maxRecords == 200 {
            do {
                let data = try await requestData("api/hub/chat-history", headers: ["x-hub-history": "1"], query: [
                    URLQueryItem(name: "session", value: sessionID), URLQueryItem(name: "through", value: String(cursor)),
                    URLQueryItem(name: "before", value: String(sequence)), URLQueryItem(name: "turns", value: "12"),
                ], maxBytes: 3 * 1_024 * 1_024, operationTimeout: 20)
                compact = try JSONDecoder().decode(Page.self, from: data)
            } catch HubAttachmentError.signInRequired {
                throw HubChatSendError.signInRequired
            } catch {
                try Task.checkCancellation()
                compact = nil
            }
        }
        let page: Page
        if let compact {
            page = compact
        } else {
            let value: [String: Any]
            do {
                value = try await rpc("session/page", request: [
                    "address": ["kind": "session", "sessionId": sessionID], "throughSeq": cursor,
                    "beforeSeq": sequence, "maxMessages": maxRecords,
                ], maxBytes: 4 * 1_024 * 1_024)
            } catch HistoryResponseError.tooLarge where maxRecords > 8 {
                try Task.checkCancellation()
                return try await chatHistory(sessionID: sessionID, through: cursor, before: sequence, maxRecords: maxRecords / 5)
            }
            page = try JSONDecoder().decode(Page.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let events = page.records.map(\.event)
        guard events.allSatisfy({ (0..<sequence).contains($0.seq) }),
              zip(events, events.dropFirst()).allSatisfy({ $0.0.seq < $0.1.seq }),
              !page.hasMore || !events.isEmpty else { throw HubAttachmentError.invalidResponse }
        var timeline = HubChatTimeline()
        for event in events { timeline.apply(event) }
        let snapshot = timeline.snapshot
        return HubChatHistoryPage(messages: snapshot.messages, hasMore: page.hasMore,
                                  firstSequence: events.first?.seq, activity: snapshot.activity, usageByTurn: snapshot.usageByTurn, sentFiles: snapshot.sentFiles,
                                  invalidations: snapshot.invalidations)
    }

    private func rpc(_ method: String, request payload: [String: Any], maxBytes: Int = 65_536) async throws -> [String: Any] {
        try await rpc(method, arguments: ["request": payload], maxBytes: maxBytes)
    }

    private func rpc(_ method: String, arguments: [String: Any], maxBytes: Int = 65_536) async throws -> [String: Any] {
        guard let value = try await rpcValue(method, arguments: arguments, maxBytes: maxBytes) as? [String: Any] else {
            throw HubAttachmentError.invalidResponse
        }
        return value
    }

    private func rpcValue(_ method: String, arguments: [String: Any], maxBytes: Int = 65_536) async throws -> Any? {
        let url = server.origin.appendingPathComponent("api/" + method)
        let rpcID = UUID().uuidString.lowercased()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if method == "session/page" { request.timeoutInterval = 15 }
        request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: server.cookies(await cookies(), for: url))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "client-request", "rpcId": rpcID, "method": method,
            "payload": ["args": arguments],
        ])
        try Task.checkCancellation()
        let (data, response) = try await HubTimedRequest.data(for: request, on: session, within: 18)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw HubAttachmentError.invalidResponse }
        if (300...399).contains(http.statusCode) || [401, 403].contains(http.statusCode) {
            throw HubChatSendError.signInRequired
        }
        if method == "session/page", http.statusCode == 200, data.count > maxBytes { throw HistoryResponseError.tooLarge }
        guard http.statusCode == 200, http.mimeType == "application/json", data.count <= maxBytes,
              let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["type"] as? String == "server-response", envelope["rpcId"] as? String == rpcID,
              let result = envelope["result"] as? [String: Any], let ok = result["ok"] as? Bool else {
            throw HubAttachmentError.invalidResponse
        }
        if !ok {
            let error = result["error"] as? [String: Any]
            let code = error?["code"] as? String
            if method != "session/prompt" || [
                "gateway/input-invalid", "session/invalid-time-zone", "session/model-unavailable",
                "session/attachment-invalid", "session/agent-busy", "session/not-found",
            ].contains(code ?? "") {
                throw HubChatSendError.rejected
            }
            throw HubAttachmentError.invalidResponse
        }
        return result["value"]
    }

    /// Only a draft already bound to this server and text conversation may
    /// become a URL; web content cannot supply a native destination or command.
    public func draftURL(_ draft: HubAttachmentDraft) throws -> URL {
        guard draft.origin == server.origin.absoluteString, draft.callID == "text-composer", HubVoiceAPI.validID(draft.sessionID) else { throw HubAttachmentError.wrongConversation }
        var url = URLComponents(url: server.origin, resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "hubSession", value: draft.sessionID), URLQueryItem(name: "hubUpload", value: draft.id.uuidString.lowercased())]
        return url.url!
    }
    public func confirmedDraftURL(_ draft: HubAttachmentDraft) async throws -> URL {
        let url = try draftURL(draft)
        struct Receipt: Decodable { let id: UUID; let sessionId: String; let name: String; let bytes: Int }
        let data = try await requestData("api/hub/uploads/draft", headers: ["x-hub-upload":"1", "x-hub-upload-id":draft.id.uuidString.lowercased(), "x-hub-session":draft.sessionID])
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.id == draft.id, receipt.sessionId == draft.sessionID, receipt.name == draft.name, receipt.bytes == draft.bytes else { throw HubAttachmentError.invalidResponse }
        return url
    }
}

/// HUB's scheduled jobs and heartbeat, modelled on OpenClaw: a reminder sends
/// the user's own words at a time, a task is run by HUB at a time, and the
/// heartbeat checks a short checklist and stays silent unless something needs
/// the user.
public struct HubSchedule: Decodable, Equatable {
    public struct When: Decodable, Equatable {
        public let kind: String
        public let at: Double?
        public let minutes: Int?
        public let hour: Int?
        public let minute: Int?
        public let days: [Int]?
        /// For a yearly (month and day) or monthly (day) job.
        public let month: Int?
        public let day: Int?
        public let timezone: String?
        public let summary: String?
    }
    public struct Run: Decodable, Equatable {
        public let at: Double
        public let status: String
        public let text: String?
        /// It looked and had nothing to tell (HUB 1.10.81 and later).
        public let quiet: Bool?
        /// It went on with the second model of its mode.
        public let switched: HubModelSwitch?
    }
    /// What a task runs on: "automatic", "mode" or "model" (HUB 1.10.81 and later).
    public struct Runner: Decodable, Equatable {
        public let kind: String
        public let modeId: String?
        public let title: String?
        public let icon: String?
        public let route: HubCharacterSettings.Character.Route?
    }
    /// A page HUB looks at without a model, until something there changes.
    public struct Watch: Decodable, Equatable {
        public let url: String
        public let minutes: Int
        public let rule: String
        public let value: String?
    }
    /// When a task ends by itself.
    public struct Stop: Decodable, Equatable {
        public let told: Bool?
        public let at: Double?
        public init(told: Bool? = nil, at: Double? = nil) { self.told = told; self.at = at }
    }
    /// An email HUB waits for, checked without a model.
    public struct Mail: Decodable, Equatable, Identifiable {
        public struct Found: Decodable, Equatable { public let from: String; public let subject: String }
        public let id: String
        public let what: String
        /// "waiting", "arrived" or "expired".
        public let status: String
        public let createdAt: Double
        public let until: Double
        public let checkedAt: Double?
        public let account: String?
        /// The chat that asked for it and is told when it comes.
        public let sessionId: String
        public let found: Found?
        /// It goes on after the first one, until the user stops it (HUB 1.10.83 and later).
        public let repeats: Bool?
        /// The mailbox could not be searched for over an hour.
        public let failing: Bool?
    }
    /// A program on the PC that a job names; it runs only after the user's yes.
    public struct Script: Decodable, Equatable, Identifiable {
        public let path: String
        public let approved: Double?
        public let denied: Double?
        public var id: String { path }
        public var name: String { path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path }
        public var waits: Bool { approved == nil && denied == nil }
    }
    public struct Job: Decodable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let kind: String
        public let text: String
        public let when: When
        public let enabled: Bool
        public let state: String
        public let status: String
        public let nextAt: Double?
        public let last: Run?
        public let error: String?
        public let sessionId: String?
        /// For a reminder: the chat it was set in (HUB 1.10.41 and later).
        public let sourceSessionId: String?
        /// For a task: the chat it was asked for in (HUB 1.10.83 and later).
        public let askedIn: String?
        /// For a task: the model it runs on (HUB 1.10.79 and later).
        public let runsOn: String?
        public let runner: Runner?
        /// It looks out for something and is quiet until then.
        public let watching: Bool?
        public let watch: Watch?
        public let checkedAt: Double?
        /// What is worth a message, in the user's words.
        public let tellWhen: String?
        public let stop: Stop?
        public let scripts: [Script]?
        public var isReminder: Bool { kind == "reminder" }
    }
    public struct Heartbeat: Decodable, Equatable {
        public let id: String?
        public let scripts: [Script]?
        public let enabled: Bool
        public let everyMinutes: Int
        public let start: String
        public let end: String
        public let timezone: String
        public let checklist: String
        public let nextAt: Double?
        public let last: Run?
        public let error: String?
    }
    public let revision: Int
    /// True when HUB can change one setting of a job at a time (HUB 1.10.81 and later).
    public let settings: Bool?
    public let heartbeat: Heartbeat
    public let jobs: [Job]
    public let mail: [Mail]?
}

/// One job as the phone edits it.
public struct HubScheduleDraft: Equatable {
    public enum Kind: String, CaseIterable, Identifiable { case reminder, task; public var id: String { rawValue } }
    public enum Repeat: String, CaseIterable, Identifiable { case once, daily, monthly, yearly, every; public var id: String { rawValue } }
    public var id: String?
    public var name = ""
    public var kind = Kind.reminder
    public var text = ""
    public var repeats = Repeat.once
    public var at = Date().addingTimeInterval(3_600)
    public var everyMinutes = 60
    /// 0 is Sunday.
    public var days: Set<Int> = Set(0...6)

    public init() {}

    public init(_ job: HubSchedule.Job, calendar: Calendar = .current) {
        id = job.id
        name = job.name
        kind = job.isReminder ? .reminder : .task
        text = job.text
        switch job.when.kind {
        case "every":
            repeats = .every
            everyMinutes = max(5, job.when.minutes ?? 60)
        case "daily":
            repeats = .daily
            let today = calendar.startOfDay(for: Date())
            at = calendar.date(byAdding: .minute, value: (job.when.hour ?? 9) * 60 + (job.when.minute ?? 0), to: today) ?? Date()
            days = Set(job.when.days ?? Array(0...6))
        case "monthly", "yearly":
            repeats = job.when.kind == "yearly" ? .yearly : .monthly
            // The day in a month that has it, so the 31st stays the 31st.
            var parts = DateComponents()
            parts.year = 2028
            parts.month = job.when.month ?? 1
            parts.day = job.when.day ?? 1
            parts.hour = job.when.hour ?? 9
            parts.minute = job.when.minute ?? 0
            at = calendar.date(from: parts) ?? Date()
        default:
            repeats = .once
            if let ms = job.when.at { at = Date(timeIntervalSince1970: ms / 1_000) }
        }
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (repeats != .every || everyMinutes >= 5) && (repeats != .daily || !days.isEmpty)
    }

    /// Only when it happens, as HUB takes it.
    public func when(calendar: Calendar = .current) -> [String: Any] {
        var when: [String: Any]
        switch repeats {
        case .once:
            when = ["kind": "once", "at": Int64(at.timeIntervalSince1970 * 1_000)]
        case .every:
            when = ["kind": "every", "minutes": everyMinutes]
        case .daily:
            let parts = calendar.dateComponents([.hour, .minute], from: at)
            when = ["kind": "daily", "hour": parts.hour ?? 9, "minute": parts.minute ?? 0, "days": days.sorted(),
                    "timezone": calendar.timeZone.identifier]
        case .monthly, .yearly:
            let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: at)
            when = ["kind": repeats.rawValue, "day": parts.day ?? 1, "hour": parts.hour ?? 9, "minute": parts.minute ?? 0,
                    "timezone": calendar.timeZone.identifier]
            if repeats == .yearly { when["month"] = parts.month ?? 1 }
        }
        return when
    }

    /// The save command for the host.
    public func command(calendar: Calendar = .current) -> [String: Any] {
        var job: [String: Any] = ["name": name.trimmingCharacters(in: .whitespacesAndNewlines), "kind": kind.rawValue,
                                  "text": text.trimmingCharacters(in: .whitespacesAndNewlines), "when": when(calendar: calendar)]
        if let id { job["id"] = id }
        return ["action": "save", "job": job]
    }
}
/// The latest messages of recently opened chats, kept on the phone so a chat
/// shows at once while HUB sends its live copy. Only text and photo references
/// are stored (no photo bytes), in the app's caches folder.
struct HubChatCacheFile: Codable {
    struct Photo: Codable { let attachmentId: String; let name: String?; let bytes: Int; let mediaType: String }
    struct Message: Codable { let id: String; let role: String; let text: String; let turn: Int?; let photos: [Photo] }
    let savedAt: Date
    let messages: [Message]
    var transcript: HubChatSnapshot? = nil
    var readingMessageID: String? = nil
    var readingLatest: Bool? = nil
    var readingOffset: Double? = nil
}

public struct HubChatCachedTranscript {
    public let snapshot: HubChatSnapshot
    public let readingMessageID: String?
    public let readingLatest: Bool
    public let readingOffset: Double
}

extension HubConversationAPI {
    static let cachedChatLimit = 40
    static let cachedMessageLimit = 400
    static let chatCacheQueue = DispatchQueue(label: "hub.chat-cache", qos: .utility)

    public func cachedTranscript(sessionID: String) -> HubChatCachedTranscript? {
        guard let url = chatCacheURL(sessionID), let data = try? Data(contentsOf: url), data.count <= 8 * 1_024 * 1_024,
              let file = try? JSONDecoder().decode(HubChatCacheFile.self, from: data), let snapshot = file.transcript else { return nil }
        return HubChatCachedTranscript(snapshot: snapshot, readingMessageID: file.readingMessageID,
                                       readingLatest: file.readingLatest ?? true, readingOffset: file.readingOffset ?? 0)
    }

    private static var chatCacheFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("hub-chats", isDirectory: true)
    }

    /// Forgets every chat kept on the phone; for signing out.
    public static func forgetSavedChats() {
        let folder = chatCacheFolder
        chatCacheQueue.async { try? FileManager.default.removeItem(at: folder) }
    }

    private func chatCacheURL(_ sessionID: String) -> URL? {
        guard HubVoiceAPI.validID(sessionID) else { return nil }
        // One file per server and chat; the name reveals neither.
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in (server.origin.absoluteString + "\n" + sessionID).utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return Self.chatCacheFolder.appendingPathComponent(String(hash, radix: 16) + ".json")
    }

    /// The messages saved the last time this chat was open, if any.
    public func cachedChat(sessionID: String) -> [HubChatMessage]? {
        guard let url = chatCacheURL(sessionID), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(HubChatCacheFile.self, from: data), !file.messages.isEmpty else { return nil }
        return file.messages.map { message in
            HubChatMessage(id: message.id, role: message.role, text: message.text, turn: message.turn,
                           photos: message.photos.map { HubChatMessage.Photo(attachmentId: $0.attachmentId, name: $0.name, bytes: $0.bytes, mediaType: $0.mediaType) })
        }
    }

    /// Saves the newest messages of a chat and keeps only the most recent chats.
    public func cacheTranscript(_ snapshot: HubChatSnapshot, sessionID: String, readingMessageID: String?, readingLatest: Bool, readingOffset: Double = 0) {
        cacheChat(snapshot.messages, sessionID: sessionID, transcript: snapshot,
                  readingMessageID: readingMessageID, readingLatest: readingLatest, readingOffset: readingOffset)
    }

    public func cacheChat(_ messages: [HubChatMessage], sessionID: String, transcript: HubChatSnapshot? = nil,
                          readingMessageID: String? = nil, readingLatest: Bool = true, readingOffset: Double = 0) {
        guard let url = chatCacheURL(sessionID), transcript != nil || !messages.isEmpty else { return }
        var file = HubChatCacheFile(savedAt: Date(), messages: messages.suffix(Self.cachedMessageLimit).map { message in
            HubChatCacheFile.Message(id: message.id, role: message.role, text: message.text, turn: message.turn,
                                     photos: message.photos.map { HubChatCacheFile.Photo(attachmentId: $0.attachmentId, name: $0.name, bytes: $0.bytes, mediaType: $0.mediaType) })
        })
        file.transcript = transcript.map { value in
            HubChatSnapshot(messages: value.messages, hasMore: value.hasMore, running: value.running,
                partial: value.partial, failure: value.failure, lastTurnEndSequence: value.lastTurnEndSequence,
                lastTurnWasStopped: value.lastTurnWasStopped, latestScreenshotSequence: value.latestScreenshotSequence,
                sentFiles: value.sentFiles, historyCursor: value.historyCursor, firstSequence: value.firstSequence,
                activity: value.activity.filter { $0.title != "System prompt" }, title: value.title,
                model: value.model, usageByTurn: value.usageByTurn, invalidations: value.invalidations)
        }
        file.readingMessageID = readingMessageID
        file.readingLatest = readingLatest
        file.readingOffset = readingOffset.isFinite ? readingOffset : 0
        let savedFile = file
        let folder = Self.chatCacheFolder
        Self.chatCacheQueue.async {
            let manager = FileManager.default
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(savedFile), data.count <= 8 * 1_024 * 1_024 else { return }
            #if os(iOS)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: url, options: [.atomic])
            #endif
            let files = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .sorted { a, b in
                    let x = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let y = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return x > y
                }
            var retainedBytes = 0
            for (index, cached) in files.enumerated() {
                let bytes = (try? cached.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if index >= HubConversationAPI.cachedChatLimit || retainedBytes + bytes > 48 * 1_024 * 1_024 {
                    try? manager.removeItem(at: cached)
                } else { retainedBytes += bytes }
            }
        }
    }
}