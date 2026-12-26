import SwiftUI
import HubNative

/// What the Data tab holds, each in its own part.
enum HubDataSection: String, CaseIterable {
    case notes, apps, models, files

    static let key = "hub.data.section"
    var title: LocalizedStringKey {
        switch self {
        case .notes: return "Notes"
        case .apps: return "Apps"
        case .models: return "3D"
        case .files: return "Files"
        }
    }
}

extension HubHomeView {
    /// Opens the Data tab on its notes.
    func openNotes() {
        UserDefaults.standard.set(HubDataSection.notes.rawValue, forKey: HubDataSection.key)
        tab = .data
    }

    var dataTab: some View {
        HubDataView { section, current in
            let visible = tab == .data && uncovered && current, api = connectedAPI == nil ? nil : chatAPI()
            switch section {
            case .notes: HubNotesView(model: notesModel, visible: visible, searching: $todoFocused) { noteOpen = $0 }
            case .apps: appsPage(visible: visible)
            case .models:
                if let api { HubBuildsView(api: api, embedded: true, visible: visible) } else { waiting("3D models") }
            case .files:
                if let api { HubSavedFilesView(api: api, visible: visible) } else { waiting("Files") }
            }
        }
    }

    private func waiting(_ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HubTabTitle(title: Text(title)) { EmptyView() }
            connectionRow
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }
}

/// The parts of Data on top, the chosen one below: tap a name or swipe
/// sideways. It remembers the last one.
struct HubDataView<Content: View>: View {
    /// The second value is true for the part that is open; its neighbours wait beside it.
    @ViewBuilder let content: (HubDataSection, Bool) -> Content
    @AppStorage(HubDataSection.key) private var section = HubDataSection.notes
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(HubDataSection.allCases, id: \.self) { value in item(value) }
            }
            .padding(4)
            .background(HubWorkspacePalette.border.opacity(0.07), in: Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 8)
            TabView(selection: $section) {
                ForEach(HubDataSection.allCases, id: \.self) { value in
                    content(value, value == section).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityHidden(value != section)
                        .tag(value)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: section)
    }

    private func item(_ value: HubDataSection) -> some View {
        let selected = section == value
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { section = value }
        } label: {
            Text(value.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    if selected { Capsule().fill(HubWorkspacePalette.border.opacity(0.15)).matchedGeometryEffect(id: "section", in: selection) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.data.\(value.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Every file HUB keeps: sent in a chat, made by the assistant or added to
/// Knowledge. Web files run under Apps instead.
@MainActor
struct HubSavedFilesView: View {
    let api: HubConversationAPI
    let visible: Bool
    @State private var files: [HubKnowledgeAsset]?
    @State private var failed = false
    @State private var query = ""
    @State private var opening: String?
    @State private var opened: Opened?
    @State private var notice: String?

    private struct Opened: Identifiable { let file: HubKnowledgeAsset; let data: Data; var id: String { file.id } }

    private var shown: [HubKnowledgeAsset] {
        let words = query.trimmingCharacters(in: .whitespaces), all = files ?? []
        return words.isEmpty ? all : all.filter { $0.name.localizedStandardContains(words) }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HubTabTitle(title: Text("Files")) { EmptyView() }.padding(.bottom, 12)
                if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 8) }
                if let files {
                    if files.count > 8 {
                        TextField("Search files", text: $query).disableAutocorrection(true).hubSearchField(clearing: $query).padding(.bottom, 8)
                    }
                    if files.isEmpty { Text("Files you send in a chat, and files your assistant makes, are kept here.").foregroundStyle(.secondary) }
                    else if shown.isEmpty { Text("No files found").foregroundStyle(.secondary).padding(.vertical, 16) }
                    ForEach(shown) { file in row(file) }
                } else if failed {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Your files could not be loaded. Check the connection and try again.").foregroundStyle(.secondary)
                        Button("Retry loading files") { Task { await load() } }.hubGlassButton()
                    }
                } else {
                    ProgressView().accessibilityLabel("Loading files").frame(maxWidth: .infinity).padding(.vertical, 48)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .refreshable { await load() }
        .task(id: visible) { if visible { await load() } }
        .hubPage(item: $opened) { value, pushed in
            HubNavigation(pushed: pushed) {
                HubKnowledgeFilePreview(name: value.file.name, mediaType: value.file.mediaType, data: value.data)
                    .navigationTitle(value.file.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { opened = nil } } }
                        ToolbarItem(placement: .primaryAction) { HubShareFileButton(bytes: value.data, name: value.file.name, label: "Share or save file") }
                    }
            }
        }
    }

    private func row(_ file: HubKnowledgeAsset) -> some View {
        Button { Task { await open(file) } } label: {
            HStack(spacing: 12) {
                Image(systemName: file.mediaType.hasPrefix("image/") ? "photo" : file.mediaType.hasPrefix("audio/") ? "waveform"
                      : file.mediaType.hasPrefix("video/") ? "film" : "doc.text")
                    .foregroundStyle(HubWorkspacePalette.icon).frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if opening == file.id { ProgressView() }
            }
            .frame(minHeight: 54)
        }
        .buttonStyle(.hub)
        .disabled(opening != nil)
    }

    private func load() async {
        do {
            let all = try await api.knowledgeAssets()
            files = all.filter { !HubKnowledgeFilePreview.isHTML(name: $0.name, mediaType: $0.mediaType) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            failed = false
        } catch { if !Task.isCancelled, files == nil { failed = true } }
    }

    private func open(_ file: HubKnowledgeAsset) async {
        opening = file.id
        defer { opening = nil }
        do { opened = Opened(file: file, data: try await api.knowledgeAssetBytes(file)); notice = nil }
        catch { notice = String(localized: "Could not open \(file.name). Try again.") }
    }
}
