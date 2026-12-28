import SwiftUI
import UIKit
import HubNative

/// What each project's files page showed last, so opening it again shows it at once.
@MainActor
enum HubChannelPages {
    static var files: [String: [HubChannelFile]] = [:]
    static func key(_ api: HubConversationAPI, _ id: String) -> String { "\(ObjectIdentifier(api).hashValue)/\(id)" }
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
                    HubActionButton("Try again") { Task { await load() } }.frame(minHeight: 44)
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
                    HubActionButton("Try again") { Task { await load() } }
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
