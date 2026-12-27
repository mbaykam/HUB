import SwiftUI
import UniformTypeIdentifiers
import HubNative

/// The main folders of the PC, one under the other.
struct HubPCPlaceRow: View {
    let place: HubPCOverview.Place

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(HubWorkspacePalette.icon).frame(width: 28)
            Text(place.name)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch place.name {
        case "Desktop": return "menubar.dock.rectangle"
        case "Downloads": return "arrow.down.circle"
        case "Pictures": return "photo"
        case "Videos": return "film"
        case "Music": return "music.note"
        default: return "folder"
        }
    }
}

/// The folders of the PC as a page of their own, opened from Files.
@MainActor
struct HubPCPlacesView: View {
    let api: HubConversationAPI
    let pushed: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var overview: HubPCOverview?
    @State private var problem: String?
    @State private var folder: HubPCOverview.Place?

    var body: some View {
        HubNavigation(pushed: pushed) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let overview {
                        ForEach(overview.places) { place in
                            Button { folder = place } label: { HubPCPlaceRow(place: place) }.buttonStyle(.hub)
                                .accessibilityIdentifier("hub.pc.place.\(place.name)")
                        }
                    } else if let problem {
                        Text(problem).foregroundStyle(.secondary).padding(.vertical, 24)
                        Button("Try again") { Task { await load() } }.hubGlassButton()
                    } else { ProgressView().accessibilityLabel("Loading folders").frame(maxWidth: .infinity).padding(.vertical, 48) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .hubBackdrop()
            .navigationTitle("On your PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } } }
            .hubPage(item: $folder) { place, pushed in HubPCFolderView(api: api, path: place.path, title: place.name, pushed: pushed) }
        }
        .task { await load() }
    }

    private func load() async {
        do { overview = try await api.pcOverview(); problem = nil }
        catch { if !Task.isCancelled, overview == nil { problem = HubPCTransfers.words(error) } }
    }
}

struct HubPCRow: View {
    let entry: HubPCEntry
    /// With it, photos and films show what is in them.
    var api: HubConversationAPI?

    var body: some View {
        HStack(spacing: 12) {
            if entry.folder { Image(systemName: "folder.fill").font(.title3).foregroundStyle(HubWorkspacePalette.icon).frame(width: 44).accessibilityHidden(true) }
            else { HubFileFace(entry, symbol: icon, size: 44, api: api) }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                if !entry.folder {
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file)), \(entry.date.formatted(.dateTime.day().month().hour().minute()))")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if entry.folder { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }

    private var icon: String {
        guard let type = UTType(filenameExtension: (entry.name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        return type.conforms(to: .text) || type.conforms(to: .pdf) ? "doc.text" : "doc"
    }
}

/// One folder of the PC. A file opens on the phone; the plus puts files here;
/// a hold renames or deletes.
@MainActor
struct HubPCFolderView: View {
    let api: HubConversationAPI
    let path: String
    let title: String
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var transfers = HubPCTransfers.shared
    @State private var folder: HubPCFolder?
    @State private var problem: String?
    @State private var notice: String?
    @State private var next: HubPCEntry?
    @State private var search = ""
    @State private var photos = false
    @State private var files = false
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: HubPCEntry?

    private enum Naming: Equatable { case new, old(HubPCEntry) }

    private var shown: [HubPCEntry] {
        let words = search.trimmingCharacters(in: .whitespaces), all = folder?.entries ?? []
        return words.isEmpty ? all : all.filter { HubSearchMatch.finds(words, in: $0.name) }
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            ScrollView { list }
                .hubBackdrop()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
                    ToolbarItem(placement: .primaryAction) { add }
                }
                .hubPage(item: $next) { entry, pushed in
                    // A folder in a folder is the same page again, so its type ends here.
                    AnyView(HubPCFolderView(api: api, path: entry.path, title: entry.name, pushed: pushed))
                }
                .alert(naming == .new ? "New folder" : "Rename", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { what in
                    TextField("Name", text: $name)
                    Button(what == .new ? "Create" : "Rename") { write(what) }
                    Button("Cancel", role: .cancel) {}
                }
                .confirmationDialog(deleting.map { "Delete \($0.name)?" } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                    titleVisibility: .visible, presenting: deleting) { entry in
                    Button("Move to the Recycle Bin", role: .destructive) { change { try await api.recyclePCFiles([entry.path]) } }
                } message: { _ in Text("You can bring it back from the Recycle Bin of your PC.") }
                .erased()
        }
        .refreshable { await load() }
        .task(id: transfers.landed) { await load() }
        .sheet(isPresented: $photos) { HubPCPhotoPicker { transfers.send($0, to: path, place: title, api: api, temporary: true) } }
        .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { transfers.send(urls, to: path, place: title, api: api, temporary: false) }
        }
        .sheet(item: Binding(get: { next == nil ? transfers.arrived : nil }, set: { transfers.arrived = $0 })) { HubPCFileViewer(url: $0.url) }
    }

    private var add: some View {
        Menu {
            Button { photos = true } label: { Label("Send photos here", systemImage: "photo.on.rectangle") }
            Button { files = true } label: { Label("Send files here", systemImage: "doc") }
            Button { name = ""; naming = .new } label: { Label("New folder", systemImage: "folder.badge.plus") }
        } label: { Image(systemName: "plus") }
            .accessibilityLabel("Add to this folder")
            .accessibilityIdentifier("hub.pc.folder.add")
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            HubPCTransferList().padding(.bottom, 12)
            if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 12) }
            if let folder {
                if folder.entries.count > 12 {
                    TextField("Search in \(title)", text: $search, prompt: Text.hint("Search in \(title)")).disableAutocorrection(true).hubSearchField(clearing: $search).padding(.bottom, 8)
                }
                if folder.entries.isEmpty { Text("This folder is empty.").foregroundStyle(.secondary).padding(.vertical, 24) }
                ForEach(shown) { entry in
                    Button { open(entry) } label: { HubPCRow(entry: entry, api: api) }.buttonStyle(.hub)
                        .contextMenu {
                            Button { name = entry.folder ? entry.name : (entry.name as NSString).deletingPathExtension; naming = .old(entry) } label: { Label("Rename", systemImage: "pencil") }
                            HubDeleteAction(title: "Delete") { deleting = entry }
                        }
                }
                if folder.total > folder.entries.count {
                    Text("The first \(folder.entries.count) of \(folder.total) are shown.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 12)
                }
            } else if let problem {
                Text(problem).foregroundStyle(.secondary).padding(.vertical, 24)
                Button("Try again") { Task { await load() } }.hubGlassButton()
            } else { ProgressView().accessibilityLabel("Loading \(title)").frame(maxWidth: .infinity).padding(.vertical, 48) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func open(_ entry: HubPCEntry) {
        if entry.folder { next = entry } else { transfers.fetch(entry, api: api) }
    }

    private func write(_ what: Naming) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change {
            switch what {
            case .new: try await api.makePCFolder(name, in: path)
            case .old(let entry): _ = try await api.renamePCFile(entry.path, to: name)
            }
        }
    }

    private func change(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); notice = nil } catch { notice = HubPCTransfers.words(error) }
            await load()
        }
    }

    private func load() async {
        do { folder = try await api.pcFolder(path); problem = nil }
        catch { if !Task.isCancelled, folder == nil { problem = HubPCTransfers.words(error) } }
    }
}
