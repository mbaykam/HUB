import SwiftUI
import HubNative

/// Shows the complete request HUB last sent to a model.
/// Reading it makes no model call.
@MainActor
struct HubCharacterRequestView: View {
    let api: HubConversationAPI
    let characterID: String
    @State private var request: HubCharacterRequest?
    @State private var preview = ""
    @State private var told: HubModelTold?
    @State private var truncated = false
    @State private var file: Data?
    @State private var loading = false
    @State private var failed = false
    @State private var attempt = 0

    private static let previewLimit = 20_000

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if failed {
                    Text("Couldn’t load the request. Refresh to retry.").foregroundStyle(.secondary)
                } else if let request {
                    if let record = request.record, record.json != nil {
                        Text("Sent \(Date(timeIntervalSince1970: record.at / 1000).formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline.weight(.semibold))
                        if let told { HubModelToldView(told: told) }
                        DisclosureGroup("Show the raw text") {
                            VStack(alignment: .leading, spacing: 8) {
                                if truncated {
                                    Text("Showing the beginning. Share the file to read the complete request.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Text(preview)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.top, 8)
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        Text(request.record?.unavailable ?? "Nothing was sent to this model yet. Send a message, then refresh.")
                            .foregroundStyle(.secondary)
                    }
                    Text("This is exactly what HUB sent last. It is kept only until HUB on your PC restarts.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView().accessibilityLabel("Loading the last model request")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .hubBackdrop()
        .navigationTitle("What the model is told")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let file {
                    HubShareFileButton(bytes: file, name: "hub-model-request.json", label: "Share full request")
                }
                Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh")
                    .disabled(loading)
            }
        }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let value = try await api.characterRequest(id: characterID)
            guard !Task.isCancelled else { return }
            let json = value.record?.json ?? ""
            let beginning = String(json.prefix(Self.previewLimit))
            preview = beginning
            truncated = beginning.utf8.count < json.utf8.count
            file = json.isEmpty ? nil : Data(json.utf8)
            told = await Task.detached(priority: .userInitiated) { HubModelTold(json: json) }.value
            request = value
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// Choosing one model out of hundreds: grouped by provider, folded until
/// needed, searchable, with filters and the facts that decide a choice.
@MainActor
struct HubCatalogModelPicker: View {
    let catalog: HubModelCatalog
    @Binding var selection: String
    var title: LocalizedStringKey = "Model"
    var emptyLabel: LocalizedStringKey = "No model"
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var open: Set<String> = []

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", favorites = "Favorites", reasoning = "Reasoning", images = "Sees images", longContext = "Long context"
        var id: Self { self }
        func includes(_ model: HubModelCatalog.Model) -> Bool {
            switch self {
            case .all: return true
            case .favorites: return model.favorite == true
            case .reasoning: return model.reasoning
            case .images: return model.input.contains("image")
            case .longContext: return (model.contextWindow ?? 0) >= 200_000
            }
        }
    }

    private struct Group: Identifiable { let id: String; let name: String; let models: [HubModelCatalog.Model] }

    private var groups: [Group] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let usable = catalog.models.filter { ($0.available != false || $0.id == selection) && filter.includes($0) &&
            (search.isEmpty || "\($0.name) \($0.modelID) \($0.provider) \($0.description ?? "")".localizedCaseInsensitiveContains(search)) }
        let names = Dictionary(catalog.providers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let order = catalog.providers.map(\.id)
        return Dictionary(grouping: usable, by: \.provider)
            .map { Group(id: $0.key, name: names[$0.key] ?? $0.key,
                         models: $0.value.sorted { ($0.favorite == true ? 0 : 1, $0.name) < ($1.favorite == true ? 0 : 1, $1.name) }) }
            .sorted { (order.firstIndex(of: $0.id) ?? .max, $0.name) < (order.firstIndex(of: $1.id) ?? .max, $1.name) }
    }

    var body: some View {
        let groups = groups
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || filter != .all
        List {
            if let current = catalog.models.first(where: { $0.id == selection }) {
                Section("Selected") { row(current, showProvider: true) }
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Filter.allCases) { option in
                            Button { filter = option } label: {
                                Text(option.rawValue)
                                    .font(.caption.weight(filter == option ? .semibold : .regular))
                                    .padding(.horizontal, 12).frame(minHeight: 32)
                                    .background(filter == option ? HubWorkspacePalette.accent.opacity(0.2) : HubWorkspacePalette.border.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.hub)
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            if groups.isEmpty { Text("No matching models").foregroundStyle(.secondary) }
            ForEach(groups) { group in
                let expanded = searching || groups.count == 1 || open.contains(group.id)
                Section {
                    if expanded { ForEach(group.models) { row($0, showProvider: false) } }
                } header: {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if open.contains(group.id) { open.remove(group.id) } else { open.insert(group.id) }
                        }
                    } label: {
                        HStack {
                            Text(group.name)
                            Text("\(group.models.count)").foregroundStyle(.secondary)
                            Spacer()
                            if !searching && groups.count > 1 {
                                Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 0 : -90))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.hub)
                    .disabled(searching || groups.count == 1)
                    .accessibilityLabel("\(group.name), \(group.models.count) models")
                    .accessibilityHint(expanded ? "Hides these models" : "Shows these models")
                }
            }
            Section {
                Button(emptyLabel) { selection = ""; dismiss() }.foregroundStyle(.secondary)
            }
        }
        .hubSearchBar("Find a model", text: $query)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let current = catalog.models.first(where: { $0.id == selection }) { open.insert(current.provider) }
        }
    }

    private func row(_ model: HubModelCatalog.Model, showProvider: Bool) -> some View {
        let chosen = model.id == selection
        return Button { selection = model.id; dismiss() } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(model.name).font(.body.weight(chosen ? .semibold : .regular)).lineLimit(1)
                        if model.favorite == true { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink).accessibilityLabel("Favorite") }
                    }
                    if let description = model.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 5) {
                        if showProvider { badge(catalog.providers.first { $0.id == model.provider }?.name ?? model.provider) }
                        if let window = model.contextWindow { badge(HubChatModels.tokens(window) + " context") }
                        if model.reasoning { badge("Reasoning") }
                        if model.input.contains("image") { badge("Images") }
                        if let price = model.pricing { badge(price.input == 0 ? "free" : String(format: "$%.2f in", price.input), tint: .secondary) }
                    }
                }
                Spacer(minLength: 4)
                if chosen {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(HubWorkspacePalette.accent).accessibilityLabel("Selected")
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.model.\(model.id)")
    }

    private func badge(_ text: String, tint: Color = HubWorkspacePalette.accent) -> some View {
        Text(text).font(.caption2.weight(.medium)).foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule()).lineLimit(1)
    }
}
