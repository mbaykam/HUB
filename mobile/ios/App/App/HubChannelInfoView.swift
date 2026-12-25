import SwiftUI
import UIKit
import HubNative

/// What each project's files page showed last, so opening it again shows it at once.
@MainActor
enum HubChannelPages {
    static var files: [String: [HubChannelFile]] = [:]
    static func key(_ api: HubConversationAPI, _ id: String) -> String { "\(ObjectIdentifier(api).hashValue)/\(id)" }
}

/// A project's page: all its threads, newest first, and a + for a new one. Its
/// files, instructions and the projects inside it are one tap away.
@MainActor
struct HubProjectPage: View {
    let channel: HubChannelRef
    let api: HubConversationAPI
    @ObservedObject var channels: HubChannelsModel
    @ObservedObject var model = HubThreadsModel.shared
    let actions: HubProjectActions
    let pushed: Bool
    let connected: Bool
    @State private var naming: HubChannelNaming?
    @State private var visible = false

    private var project: HubProject? { channels.snapshot?.projects.first { $0.id == channel.id } }
    private var shelf: HubThreadShelf {
        HubThreadShelf(threads: model.threads ?? [], projects: channels.snapshot?.projects ?? [], mainID: channels.mainID)
    }
    private var depth: Int { channels.snapshot?.channelTree.first { $0.channel.id == channel.id }?.depth ?? 0 }

    var body: some View {
        let shelf = self.shelf
        HubNavigation(pushed: pushed) {
            HubList {
                about(shelf)
                Section {
                    let threads = shelf.threads(in: channel.id)
                    if model.threads == nil {
                        if model.failed || !connected {
                            Text("Could not load the threads. They show up when your PC is reachable.").font(.body).foregroundStyle(.secondary)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Loading threads")
                        }
                    } else if threads.isEmpty {
                        Button { actions.newThread(channel.id) } label: {
                            Label("Start the first thread", systemImage: "square.and.pencil").frame(minHeight: 44)
                        }
                    }
                    ForEach(threads) { row($0, shelf) }
                } header: { Text("Threads") }
                let away = shelf.threads(in: channel.id, archived: true)
                if !away.isEmpty {
                    Section {
                        NavigationLink {
                            HubList { ForEach(self.shelf.threads(in: channel.id, archived: true)) { row($0, self.shelf) } }
                                .navigationTitle("Archived")
                                .navigationBarTitleDisplayMode(.inline)
                        } label: { Label("Archived", systemImage: "archivebox").frame(minHeight: 44) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { HubThreadNotices(model: model) }
            .navigationTitle(project?.name ?? channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed { Button("Done") { channels.info = nil } }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { actions.newThread(channel.id) } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New thread")
                        .accessibilityIdentifier("hub.project.newThread")
                }
            }
        }
        .hubChannelNaming($naming, create: actions.create)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: visible && connected) {
            guard visible, connected else { return }
            await model.follow(api) { channels.snapshot }
        }
    }

    @ViewBuilder private func about(_ shelf: HubThreadShelf) -> some View {
        Section {
            NavigationLink { HubProjectFilesPage(channel: channel, api: api, channels: channels) } label: {
                Label("Files", systemImage: "folder").frame(minHeight: 44)
            }
            if let project {
                NavigationLink {
                    HubProjectSettingsView(project: project, pushed: true, save: actions.change)
                } label: {
                    Label("Instructions and note", systemImage: "text.alignleft").frame(minHeight: 44)
                }
            }
        }
        let inner = shelf.inner(of: channel.id)
        // The first one is made from the project's menu; here only what exists shows.
        if !inner.isEmpty {
            Section("Projects inside") {
                ForEach(inner) { sub in
                    NavigationLink {
                        HubProjectPage(channel: HubChannelRef(sub), api: api, channels: channels, actions: actions, pushed: true, connected: connected)
                    } label: { HubProjectRow(project: sub, shelf: shelf) }
                    .modifier(HubProjectOptions(project: sub, actions: actions, full: false))
                }
                if depth < 2 {
                    Button { naming = HubChannelNaming(parent: channel) } label: {
                        Label("New project inside", systemImage: "plus").frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }

    private func row(_ thread: HubThread, _ shelf: HubThreadShelf) -> some View {
        HubThreadRow(thread: thread, shelf: shelf, model: model, snapshot: channels.snapshot, open: actions.openThread)
    }
}

/// The files kept in a project, those of the projects inside it too.
@MainActor
struct HubProjectFilesPage: View {
    let channel: HubChannelRef
    let api: HubConversationAPI
    @ObservedObject var channels: HubChannelsModel
    @State private var files: [HubChannelFile]?
    @State private var failed = false

    var body: some View {
        HubList {
            if let files {
                if files.isEmpty {
                    Text("Files you send or HUB makes here are kept in this place.").font(.body).foregroundStyle(.secondary)
                }
                ForEach(files.prefix(100)) { file in
                    NavigationLink { HubChannelFilePage(api: api, channelID: channel.id, file: file) } label: { row(file) }
                        .contextMenu {
                            Button { UIPasteboard.general.string = file.name } label: { Label("Copy name", systemImage: "doc.on.doc") }
                        }
                }
            } else if failed {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Could not load the files.").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }.frame(minHeight: 44)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Loading files")
            }
        }
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: channel.id) {
            if files == nil { files = HubChannelPages.files[HubChannelPages.key(api, channel.id)] }
            await load()
        }
    }

    private func row(_ file: HubChannelFile) -> some View {
        let owner = file.channelId == channel.id ? nil : channels.snapshot?.projects.first { $0.id == file.channelId }?.name
        return VStack(alignment: .leading, spacing: 2) {
            Text(file.name).lineLimit(1).truncationMode(.middle)
            Text([HubThreadWords.time(file.modifiedAt), ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file), owner]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minHeight: 44, alignment: .leading)
    }

    private func load() async {
        failed = false
        do {
            let value = try await api.channelFiles(channel.id)
            files = value
            HubChannelPages.files[HubChannelPages.key(api, channel.id)] = value
        } catch { if files == nil, !Task.isCancelled { failed = true } }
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
