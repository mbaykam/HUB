import SwiftUI
import UIKit
import HubNative

/// What each project page showed last, so opening it again shows it at once.
@MainActor
enum HubChannelPages {
    static var files: [String: [HubChannelFile]] = [:]
    static var chats: [String: [HubConversationChoice]] = [:]
    static func key(_ api: HubConversationAPI, _ id: String) -> String { "\(ObjectIdentifier(api).hashValue)/\(id)" }
}

/// A channel's info page: its instructions and note, sub-channels, the files
/// kept in it and the old chats filed under it (newest first, read-only).
struct HubChannelInfoView: View {
    let channel: HubChannelRef
    let api: HubConversationAPI
    @ObservedObject var channels: HubChannelsModel
    var pushed: Bool
    let open: (HubChannelRef) -> Void
    let openOldChat: (HubConversationChoice) -> Void
    let save: (HubProjectChange) async throws -> HubProjectsSnapshot?
    let create: (String, HubChannelRef?) async -> Bool
    @State private var naming: HubChannelNaming?

    @State private var files: [HubChannelFile]?
    @State private var filesFailed = false
    @State private var oldChats: [HubConversationChoice]?
    @State private var chatsFailed = false

    var project: HubProject? { channels.snapshot?.projects.first { $0.id == channel.id } }
    var subChannels: [HubProject] {
        guard let snapshot = channels.snapshot, !channel.isMain else { return [] }
        let tree = snapshot.channelTree
        guard let start = tree.firstIndex(where: { $0.channel.id == channel.id }) else { return [] }
        let depth = tree[start].depth
        return tree[(start + 1)...].prefix { $0.depth > depth }.map(\.channel)
    }
    var depth: Int { channels.snapshot?.channelTree.first { $0.channel.id == channel.id }?.depth ?? 0 }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                Section {
                    if let project {
                        NavigationLink {
                            HubProjectSettingsView(project: project, pushed: true, save: save)
                        } label: {
                            Label("Instructions and note", systemImage: "text.alignleft")
                        }
                    } else {
                        Text("Everything that is not in a project is kept here.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if project != nil {
                    Section("Projects inside") {
                        ForEach(subChannels) { sub in
                            Button { open(HubChannelRef(sub)) } label: {
                                Label(sub.name, systemImage: "arrow.turn.down.right").frame(minHeight: 44, alignment: .leading)
                            }
                            .contextMenu {
                                Button { open(HubChannelRef(sub)) } label: { Label("Open", systemImage: "arrow.up.forward") }
                            }
                        }
                        if depth < 2 {
                            Button { naming = HubChannelNaming(parent: channel) } label: {
                                Label("New project inside", systemImage: "plus").frame(minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                }
                Section {
                    if let files {
                        if files.isEmpty {
                            Text("Files you send or HUB makes in this project are kept here.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(files.prefix(100)) { file in
                            NavigationLink {
                                HubChannelFilePage(api: api, channelID: channel.id, file: file)
                            } label: { fileRow(file) }
                            .contextMenu {
                                Button { UIPasteboard.general.string = file.name } label: { Label("Copy name", systemImage: "doc.on.doc") }
                            }
                        }
                    } else if filesFailed {
                        Button("Retry loading files") { Task { await loadFiles() } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading files")
                    }
                } header: { Text("Files") }
                Section {
                    if let oldChats {
                        if oldChats.isEmpty {
                            Text("No older chats.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(oldChats, id: \.sessionId) { chat in
                            Button { openOldChat(chat) } label: {
                                HStack {
                                    Text(chat.title).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(Self.time(chat.updatedAt)).font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { openOldChat(chat) } label: { Label("Open", systemImage: "arrow.up.forward") }
                                Button { UIPasteboard.general.string = chat.title } label: { Label("Copy title", systemImage: "doc.on.doc") }
                            }
                            .accessibilityIdentifier("hub.oldChat.\(chat.sessionId)")
                        }
                    } else if chatsFailed {
                        Button("Retry loading chats") { Task { await loadChats() } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading chats")
                    }
                } header: { Text("Older chats") } footer: {
                    Text("For reading. New messages go in the ongoing conversation.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(project?.name ?? (channel.isMain ? HubAssistantName.current : channel.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed { Button("Done") { channels.info = nil } }
                }
            }
        }
        .hubChannelNaming($naming, create: create)
        .task(id: channel.id) {
            let key = HubChannelPages.key(api, channel.id)
            if files == nil { files = HubChannelPages.files[key] }
            if oldChats == nil { oldChats = HubChannelPages.chats[key] }
            await loadFiles()
            await loadChats()
        }
    }

    func fileRow(_ file: HubChannelFile) -> some View {
        let owner = file.channelId == channel.id ? nil : channels.snapshot?.projects.first { $0.id == file.channelId }?.name
        return VStack(alignment: .leading, spacing: 2) {
            Text(file.name).lineLimit(1)
            Text([Self.time(file.modifiedAt), ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file), owner]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minHeight: 44, alignment: .leading)
    }

    func loadFiles() async {
        filesFailed = false
        do {
            let value = try await api.channelFiles(channel.id)
            files = value
            HubChannelPages.files[HubChannelPages.key(api, channel.id)] = value
        } catch { if files == nil { filesFailed = true } }
    }

    func loadChats() async {
        chatsFailed = false
        do {
            let all = try await api.list().conversations
            let threads = channels.snapshot?.threadSessionIDs ?? []
            let filed = Set(channels.snapshot?.projects.flatMap(\.sessionIds) ?? [])
            let own = Set(project?.sessionIds ?? [])
            let isMain = channel.isMain
            var found = all.filter { chat in
                !threads.contains(chat.sessionId) && (isMain ? !filed.contains(chat.sessionId) : own.contains(chat.sessionId))
            }
            // The recent list holds 50 chats; a channel's older ones are looked up by id.
            let missing = own.subtracting(found.map(\.sessionId)).subtracting(threads)
            if !missing.isEmpty, let titles = try? await api.workspaceChatTitles() {
                found += missing.compactMap { titles[$0] }
            }
            let sorted = found.sorted { $0.updatedAt > $1.updatedAt }
            oldChats = sorted
            HubChannelPages.chats[HubChannelPages.key(api, channel.id)] = sorted
        } catch { if oldChats == nil { chatsFailed = true } }
    }

    static func time(_ updatedAt: Double) -> String {
        let date = Date(timeIntervalSince1970: updatedAt / 1_000)
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// One file of a channel, previewed on the phone.
struct HubChannelFilePage: View {
    let api: HubConversationAPI
    let channelID: String
    let file: HubChannelFile
    @State private var bytes: Data?
    @State private var failed = false

    var body: some View {
        Group {
            if let bytes {
                HubQuickLookFileView(bytes: bytes, name: file.name)
            } else if failed {
                VStack(spacing: 12) {
                    Text("This file could not be opened.").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
            } else {
                ProgressView().accessibilityLabel("Opening \(file.name)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .hubBackdrop()
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    func load() async {
        failed = false
        do {
            guard let data = try await api.channelFile(channelID, path: file.path).content else { throw HubAttachmentError.invalidResponse }
            bytes = data
        } catch { failed = true }
    }
}
