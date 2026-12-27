import SwiftUI
import UniformTypeIdentifiers
import HubNative

/// Every file HUB keeps: sent in a chat, made by the assistant or added here.
/// The search also looks inside files and in the folders of the PC.
@MainActor
struct HubSavedFilesView: View {
    let api: HubConversationAPI
    let visible: Bool
    let typing: FocusState<Bool>.Binding
    let openChat: (String) -> Void
    /// Starts a chat with this file in its message.
    let ask: (URL) -> Void
    @ObservedObject private var model = HubFilesModel.shared
    @ObservedObject private var transfers = HubPCTransfers.shared
    @AppStorage("hub.files.grid") private var grid = false
    @AppStorage("hub.files.order") private var order = HubSavedFiles.Order.newest
    @State private var kind: HubSavedFile.Kind?
    @State private var query = ""
    @State private var page: Page?
    @State private var chosen: Set<String>?
    @State private var renaming: HubSavedFile?
    @State private var name = ""
    @State private var photos = false
    @State private var picking = false

    enum Page: Identifiable {
        case file(HubSavedFile, URL), folders, folder(HubPCEntry), removed
        var id: String {
            switch self {
            case .file(let file, _): return file.id
            case .folders: return "folders"
            case .folder(let entry): return entry.path
            case .removed: return "removed"
            }
        }
    }
    private struct Load: Equatable { let visible: Bool; let landed: Int }

    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var kinds: [HubSavedFile.Kind] {
        let here = Set(model.files.map(\.kind))
        return [.picture, .document, .sound, .video, .code, .other].filter { here.contains($0) }
    }
    /// Programs the assistant wrote for its work have a part of their own.
    private var shown: [HubSavedFile] {
        let mine = model.files.contains { $0.kind != .code }
        return HubSavedFiles.sorted(model.files.filter { kind == nil ? $0.kind != .code || !mine : $0.kind == kind }, by: order)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HubTabTitle(title: chosen.map { $0.isEmpty ? Text("Select files") : Text("\($0.count) selected") } ?? Text("Files")) { actions }.padding(.bottom, 12)
                TextField("Search files", text: $query, prompt: Text.hint("Search files")).disableAutocorrection(true).submitLabel(.search).focused(typing).hubSearchField(clearing: $query)
                    .accessibilityIdentifier("hub.files.search")
                HubPCTransferList().padding(.top, 12)
                if let list = model.list {
                    if !words.isEmpty { results } else { browse(list) }
                } else if let problem = model.problem {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(problem).foregroundStyle(.secondary)
                        Button("Try again") { Task { await model.load(api) } }.hubGlassButton()
                    }
                    .padding(.vertical, 24)
                } else {
                    ProgressView().accessibilityLabel("Loading files").frame(maxWidth: .infinity).padding(.vertical, 48)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .erased()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .hubDismissesKeyboardOnScroll { typing.wrappedValue = false }
        .refreshable { await model.load(api) }
        .task(id: Load(visible: visible, landed: transfers.landed)) { if visible { await model.load(api) } }
        .task(id: words) { await model.search(words, api: api) }
        .task(id: model.notice) {
            guard model.notice != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { model.notice = nil } }
        }
        .onChange(of: visible) { if !$0 { chosen = nil; model.notice = nil } }
        .onChange(of: page?.id) { if $0 != nil { typing.wrappedValue = false } }
        .onChange(of: renaming?.id) { if $0 != nil { typing.wrappedValue = false } }
        .modifier(HubFilesDialogs(renaming: $renaming, name: $name, photos: $photos, picking: $picking,
                                  rename: { file, name in Task { await model.rename(file, to: name, api: api) } },
                                  add: { HubPCTransfers.shared.keep($0, api: api, temporary: $1) }))
        .hubPage(item: $page) { page, pushed in AnyView(opened(page, pushed: pushed)) }
        .sheet(item: Binding(get: { visible && page == nil ? transfers.arrived : nil }, set: { transfers.arrived = $0 })) { HubPCFileViewer(url: $0.url) }
    }

    @ViewBuilder private func opened(_ page: Page, pushed: Bool) -> some View {
        switch page {
        case .file(let file, let url):
            HubSavedFilePage(file: file, url: url, pushed: pushed, openChat: openChat, ask: ask, remove: { self.page = nil; remove([file.id]) })
        case .folders: HubPCPlacesView(api: api, pushed: pushed)
        case .folder(let entry): HubPCFolderView(api: api, path: entry.path, title: entry.name, pushed: pushed)
        case .removed: HubRemovedFilesView(api: api, pushed: pushed)
        }
    }

    // MARK: The top

    @ViewBuilder private var actions: some View {
        if chosen != nil {
            Button("Done") { withAnimation(.easeOut(duration: 0.2)) { chosen = nil } }.font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.hub).accessibilityIdentifier("hub.files.select.done")
        } else {
            HStack(spacing: 0) {
                Menu {
                    Picker("View", selection: $grid) {
                        Label("List", systemImage: "list.bullet").tag(false)
                        Label("Pictures", systemImage: "square.grid.3x3").tag(true)
                    }
                    Picker("Sort", selection: $order) {
                        Text("Newest first").tag(HubSavedFiles.Order.newest)
                        Text("Name").tag(HubSavedFiles.Order.name)
                        Text("Largest first").tag(HubSavedFiles.Order.size)
                    }
                    Section {
                        Button { query = ""; withAnimation(.easeOut(duration: 0.2)) { chosen = [] } } label: { Label("Select", systemImage: "checkmark.circle") }.disabled(shown.isEmpty)
                        Button { page = .removed } label: { Label("Recently deleted", systemImage: "trash") }
                    }
                } label: { HubRoundIcon(systemName: "ellipsis") }
                    .accessibilityLabel("View and sort")
                    .accessibilityIdentifier("hub.files.view")
                Menu {
                    Button { photos = true } label: { Label("Add photos and videos", systemImage: "photo.on.rectangle") }
                    Button { picking = true } label: { Label("Add files", systemImage: "doc") }
                } label: { HubRoundIcon(systemName: "plus") }
                    .accessibilityLabel("Add files")
                    .accessibilityIdentifier("hub.files.add")
            }
            .foregroundStyle(.white)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                chip("All", nil)
                ForEach(kinds, id: \.self) { chip(Self.title($0), $0) }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func chip(_ title: LocalizedStringKey, _ value: HubSavedFile.Kind?) -> some View {
        let selected = kind == value
        return Button { withAnimation(.easeOut(duration: 0.2)) { kind = value } } label: {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 14).frame(minHeight: 34)
                .background { if selected { Capsule().fill(HubWorkspacePalette.border.opacity(0.15)) } }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.files.kind.\(value?.rawValue ?? "all")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func title(_ kind: HubSavedFile.Kind) -> LocalizedStringKey {
        switch kind {
        case .picture: return "Pictures"
        case .document: return "Documents"
        case .sound: return "Recordings"
        case .video: return "Videos"
        case .code: return "Code"
        case .app, .other: return "Other"
        }
    }

    // MARK: Looking through

    @ViewBuilder private func browse(_ list: HubSavedFiles) -> some View {
        if kinds.count > 1 { chips.padding(.top, 8) }
        if kind == nil && chosen == nil {
            Button { page = .folders } label: {
                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer").foregroundStyle(HubWorkspacePalette.icon).frame(width: 44)
                    Text("Folders on your PC")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hub)
            .accessibilityIdentifier("hub.files.pc")
            .padding(.top, 4)
        }
        if model.files.isEmpty {
            Text("Files you send in a chat, and files your assistant makes, are kept here.").foregroundStyle(.secondary).padding(.vertical, 16)
        }
        if order == .newest {
            ForEach(HubSavedFiles.stretches(shown)) { stretch in
                heading(Self.title(stretch.time))
                files(stretch.files)
            }
        } else { files(shown).padding(.top, 8) }
        let code = model.files.filter { $0.kind == .code }.count
        if kind == nil && chosen == nil && code > 0 && code < model.files.count {
            Button { withAnimation(.easeOut(duration: 0.2)) { kind = .code } } label: {
                Text(code == 1 ? "1 program file is under Code" : "\(code) program files are under Code").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            .buttonStyle(.hub)
            .padding(.top, 8)
        }
    }

    static func title(_ time: HubSavedFiles.Stretch.Time) -> Text {
        switch time {
        case .today: return Text("Today")
        case .yesterday: return Text("Yesterday")
        case .week: return Text("Last 7 days")
        case .month(let date):
            let thisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            return Text(thisYear ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month(.wide).year()))
        }
    }

    private func heading(_ title: Text) -> some View {
        title.font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 20).padding(.bottom, 6)
    }

    @ViewBuilder private func files(_ files: [HubSavedFile]) -> some View {
        if grid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 14) {
                ForEach(files) { file in entry(file) { HubFileTile(file: file, api: api, share: share(file), chosen: chosen?.contains(file.id)) } }
            }
        } else {
            ForEach(files) { file in entry(file) { HubFileRow(file: file, api: api, share: share(file), chosen: chosen?.contains(file.id)) } }
        }
    }

    private func share(_ file: HubSavedFile) -> Double? { model.opening?.id == file.id ? model.opening?.share : nil }

    private func entry<Label: View>(_ file: HubSavedFile, @ViewBuilder label: () -> Label) -> some View {
        Button { tap(file) } label: { label() }
            .buttonStyle(.hub)
            .contextMenu { if chosen == nil { options(file) } }
            .accessibilityIdentifier("hub.files.file.\(file.name)")
            .accessibilityAddTraits(chosen?.contains(file.id) == true ? .isSelected : [])
    }

    @ViewBuilder private func options(_ file: HubSavedFile) -> some View {
        Button { name = (file.name as NSString).deletingPathExtension; renaming = file } label: { Label("Rename", systemImage: "pencil") }
        Button { Task { if let url = await model.bring(file, api: api) { ask(url) } } } label: { Label("Ask about it", systemImage: "bubble.left") }
        if let chat = file.chat { Button { openChat(chat.id) } label: { Label("Show in its chat", systemImage: "text.bubble") } }
        Button { withAnimation(.easeOut(duration: 0.2)) { chosen = [file.id] } } label: { Label("Select", systemImage: "checkmark.circle") }
        HubDeleteAction(title: "Delete") { remove([file.id]) }
    }

    private func tap(_ file: HubSavedFile) {
        typing.wrappedValue = false
        if let now = chosen { chosen = now.symmetricDifference([file.id]); return }
        Task { if let url = await model.bring(file, api: api) { page = .file(file, url) } }
    }

    private func remove(_ ids: [String]) {
        withAnimation(.easeOut(duration: 0.2)) { chosen = nil }
        Task { await model.remove(ids, api: api) }
    }

    // MARK: Searching

    @ViewBuilder private var results: some View {
        let hits = model.hits, found = model.found, onPC = found?.onPC ?? []
        ForEach(hits) { file in
            entry(file) { HubFileRow(file: file, api: api, share: share(file), chosen: nil, words: found?.text[file.id]) }
        }
        .padding(.top, 8)
        if !onPC.isEmpty {
            heading(Text("On your PC"))
            ForEach(onPC) { entry in
                Button { if entry.folder { page = .folder(entry) } else { transfers.fetch(entry, api: api) } } label: { HubPCRow(entry: entry, api: api) }.buttonStyle(.hub)
            }
            if found?.everywhere == false {
                Text("Your PC has many folders, so not all of them were searched. More words help.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        if found?.onPC == nil { ProgressView().accessibilityLabel("Searching").frame(maxWidth: .infinity).padding(.vertical, 24) }
        else if found?.failed == true { Text("Not everything could be searched. Check the connection to your PC.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 12) }
        else if hits.isEmpty && onPC.isEmpty { Text("Nothing found for “\(words)”").foregroundStyle(.secondary).padding(.vertical, 24) }
    }

    // MARK: The bottom

    @ViewBuilder private var bottom: some View {
        if let chosen {
            HStack {
                Button { self.chosen = Set(shown.map(\.id)) } label: { Text("Select all").frame(minHeight: 44) }.buttonStyle(.hub)
                Spacer()
                Button { remove(Array(chosen)) } label: { Text("Delete").font(.body.weight(.semibold)).foregroundStyle(chosen.isEmpty ? Color.secondary : HubTint.down).frame(minHeight: 44) }
                    .buttonStyle(.hub).disabled(chosen.isEmpty).accessibilityIdentifier("hub.files.select.delete")
            }
            .modifier(HubFilesBar())
        } else if let notice = model.notice, visible {
            HStack(spacing: 12) {
                Text(notice.text).font(.subheadline).lineLimit(2).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                if !notice.undo.isEmpty {
                    Button { Task { await model.restore(notice.undo, api: api) } } label: { Text("Undo").font(.subheadline.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent).frame(minWidth: 44, minHeight: 44) }
                        .buttonStyle(.hub).accessibilityIdentifier("hub.files.undo")
                }
            }
            .modifier(HubFilesBar())
        }
    }
}

/// A line of its own at the bottom, over the list.
struct HubFilesBar: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).padding(.vertical, 4)
            .background(Color(uiColor: HubWorkspacePalette.background))
            .overlay(alignment: .top) { HubHairline() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// The name field and the pickers of the Files page.
private struct HubFilesDialogs: ViewModifier {
    @Binding var renaming: HubSavedFile?
    @Binding var name: String
    @Binding var photos: Bool
    @Binding var picking: Bool
    let rename: (HubSavedFile, String) -> Void
    /// The second value: the copies are ours and go away afterwards.
    let add: ([URL], Bool) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Rename file", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { file in
                TextField("Name", text: $name)
                Button("Rename") { rename(file, name) }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $photos) { HubPCPhotoPicker { add($0, true) } }
            .background {
                Color.clear.fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                    if case .success(let urls) = result { add(urls, false) }
                }
            }
    }
}
