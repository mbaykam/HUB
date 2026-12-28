import SwiftUI
import HubNative

/// One file in the list: what it looks like, its name, and where it is from.
struct HubFileRow: View {
    let file: HubSavedFile
    let api: HubConversationAPI
    /// How much of it is here while it comes over.
    let share: Double?
    /// Nil unless files are being chosen.
    let chosen: Bool?
    /// The words of a search, where the file has them.
    var words: String?

    var body: some View {
        HStack(spacing: 12) {
            if let chosen { HubFileMark(chosen: chosen) }
            HubFileFace(file, size: 44, api: api)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Text(words.map { $0.isEmpty ? note : $0 } ?? note).font(.footnote).foregroundStyle(.secondary).lineLimit(words == nil ? 1 : 2)
            }
            Spacer(minLength: 0)
            if let share { HubFileProgress(share: share) }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var note: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)
        guard let title = file.chat?.title, !title.isEmpty else { return size }
        return String(localized: "\(size), from \(title)")
    }
}

/// One file among pictures.
struct HubFileTile: View {
    let file: HubSavedFile
    let api: HubConversationAPI
    let share: Double?
    let chosen: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HubFileFace(file, api: api)
                .overlay { if let share { ZStack { Color.black.opacity(0.4); HubFileProgress(share: share) }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) } }
                .overlay(alignment: .bottomTrailing) { if let chosen { HubFileMark(chosen: chosen).padding(6) } }
            Text(file.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(file.name)
    }
}

struct HubFileMark: View {
    let chosen: Bool
    var body: some View {
        Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.title3)
            .symbolRenderingMode(.palette)
            .foregroundStyle(chosen ? HubWorkspacePalette.onAccent : Color.white, chosen ? HubWorkspacePalette.accent : Color.white)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .accessibilityHidden(true)
    }
}

/// A ring that fills while the file comes over.
struct HubFileProgress: View {
    let share: Double
    var body: some View {
        Circle().trim(from: 0, to: max(0.04, share)).stroke(HubWorkspacePalette.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .rotationEffect(.degrees(-90)).frame(width: 22, height: 22)
            .animation(.easeOut(duration: 0.2), value: share)
            .accessibilityLabel("Opening")
    }
}

/// A file on the whole page, with what can be done with it.
@MainActor
struct HubSavedFilePage: View {
    let file: HubSavedFile
    let url: URL
    let pushed: Bool
    let openChat: (String) -> Void
    let ask: (URL) -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubFileContent(url: url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share or save")
                        Menu {
                            Button { leave { ask(url) } } label: { Label("Ask about it", systemImage: "bubble.left") }
                            if let chat = file.chat { Button { leave { openChat(chat.id) } } label: { Label("Show in its chat", systemImage: "text.bubble") } }
                            HubDeleteAction(title: "Delete") { remove() }
                        } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("More")
                            .accessibilityIdentifier("hub.files.more")
                    }
                }
        }
        .sheet(isPresented: $sharing) { HubShareSheet(file: url) }
    }

    /// This page goes first, so the chat does not open under it.
    private func leave(_ then: @escaping () -> Void) {
        dismiss()
        Task { try? await Task.sleep(nanoseconds: 350_000_000); then() }
    }
}

/// Deleted files, until they are gone for good.
@MainActor
struct HubRemovedFilesView: View {
    let api: HubConversationAPI
    let pushed: Bool
    @ObservedObject private var model = HubFilesModel.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation(pushed: pushed) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let kept = model.list?.keptDays ?? 30
                    Text("Deleted files stay here for \(kept) days. One that a note shows stays longer.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 8)
                    if model.removed.isEmpty { Text("There is nothing here.").foregroundStyle(.secondary).padding(.vertical, 24) }
                    ForEach(model.removed) { file in
                        HStack(spacing: 12) {
                            HubFileFace(file, size: 44, api: api)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).lineLimit(1).truncationMode(.middle)
                                let left = file.daysLeft(of: kept)
                                Text(left == 1 ? "1 day left" : "\(left) days left").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Button { Task { await model.restore([file.id], api: api) } } label: {
                                Text("Recover").font(.subheadline.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent).frame(minHeight: 44)
                            }
                            .buttonStyle(.hub)
                            .accessibilityLabel("Recover \(file.name)")
                        }
                        .frame(minHeight: 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .hubBackdrop()
            .navigationTitle("Recently deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } } }
        }
        .task { await model.load(api) }
    }
}
