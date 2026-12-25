import SwiftUI
import HubNative

/// One assistant, three models: the normal chat model, a fast one for voice
/// and an unrestricted one a chat switches to when unlocked. Each opens the
/// model settings behind it; the personality is the Chat model's.
@MainActor
struct HubModelSlotsView: View {
    let api: HubConversationAPI
    @State private var settings: HubCharacterSettings?
    @State private var failed = false
    @State private var attempt = 0
    @State private var names: [String: String] = [:]

    var body: some View {
        HubList {
            if let settings {
                if let warning = settings.warning { Text(warning).font(.footnote).foregroundStyle(.secondary) }
                Section {
                    slot(.chat, id: settings.mainId, in: settings)
                    slot(.voice, id: settings.voiceId, in: settings)
                    slot(.unrestricted, id: settings.unrestrictedId, in: settings)
                } footer: {
                    Text("The same assistant with one memory; only the model that answers changes. Switch in any chat from the model button at the top.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if failed {
                Button("Retry loading models") { failed = false; attempt += 1 }
            } else {
                ProgressView().accessibilityLabel("Loading models")
            }
        }
        .navigationTitle("Models")
        .task(id: attempt) { await load() }
        .refreshable { await load() }
    }

    private func slot(_ kind: HubModelSlotEditor.Slot, id: String?, in settings: HubCharacterSettings) -> some View {
        let character = id.flatMap { id in settings.characters.first { $0.id == id } }
        return NavigationLink(destination: HubModelSlotEditor(api: api, settings: settings, slot: kind, existing: character) {
            self.settings = $0
        }) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title)
                    Text(kind.use + (character.map(model) ?? String(localized: "Not set up"))).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            } icon: { Image(systemName: kind.icon) }
        }
        .accessibilityIdentifier("hub.settings.models.\(kind.id)")
    }

    private func model(_ character: HubCharacterSettings.Character) -> String {
        guard let route = character.route else { return "No model chosen" }
        return names[route.provider + "/" + route.model] ?? route.model
    }

    private func load() async {
        if settings == nil { settings = api.saved(.assistant) }
        if names.isEmpty, let catalog: HubModelCatalog = await api.savedInBackground(.models) { remember(catalog) }
        do {
            let value = try await api.characterSettings()
            if !Task.isCancelled { settings = value; failed = false }
        } catch {
            if !Task.isCancelled { failed = settings == nil }
        }
        if names.isEmpty, let catalog = try? await api.modelCatalog() { remember(catalog) }
    }

    private func remember(_ catalog: HubModelCatalog) {
        names = Dictionary(catalog.models.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}

/// One model slot: which model answers, how hard it thinks, and the extra
/// instructions that model gets. No names, portraits or tool lists: HUB is
/// one assistant whatever model is answering.
@MainActor
struct HubModelSlotEditor: View {
    enum Slot {
        case chat, voice, unrestricted
        var id: String {
            switch self {
            case .chat: return "chat"
            case .voice: return "voice"
            case .unrestricted: return "unrestricted"
            }
        }
        /// The same names as in the chat's model button.
        var title: String {
            switch self {
            case .chat: return "Smart"
            case .voice: return "Fast"
            case .unrestricted: return "Unrestricted"
            }
        }
        /// What it answers, before the model's own name.
        var use: String {
            switch self {
            case .chat: return String(localized: "Chats: ")
            case .voice: return String(localized: "Calls: ")
            case .unrestricted: return ""
            }
        }
        var icon: String {
            switch self {
            case .chat: return "text.bubble"
            case .voice: return "waveform"
            case .unrestricted: return "lock.open"
            }
        }
        var note: String {
            switch self {
            case .chat: return "Text chats and helpers. Pick the smartest model you can afford."
            case .voice: return "Voice calls. Pick a fast model."
            case .unrestricted: return "Only in a chat you switch to Unrestricted, or when you tap Retry unrestricted."
            }
        }
        var instructionsHint: String {
            switch self {
            case .chat: return "Extra rules for every chat. HUB's identity, tone and your profile are added by HUB itself."
            case .voice: return "How to speak on calls, for example: short sentences, no lists."
            case .unrestricted: return "Setup this model needs, such as an uncensored model's system prompt. HUB keeps its own name and memory."
            }
        }
    }

    let api: HubConversationAPI
    let slot: Slot
    let didChange: (HubCharacterSettings) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var settings: HubCharacterSettings
    @State private var character: HubCharacterSettings.Character
    @State private var creating: Bool
    @State private var models: HubModelCatalog?
    @State private var selectedModel: String
    @State private var effort: String
    @State private var longest: String
    @State private var temperature: String
    @State private var busy = false
    @State private var notice: String?

    init(api: HubConversationAPI, settings: HubCharacterSettings, slot: Slot, existing: HubCharacterSettings.Character?,
         didChange: @escaping (HubCharacterSettings) -> Void) {
        self.api = api
        self.slot = slot
        self.didChange = didChange
        var value = existing ?? HubCharacterSettings.Character(delegateTo: settings.mainId)
        if existing == nil { value.name = slot.id.capitalized }
        _settings = State(initialValue: settings)
        _character = State(initialValue: value)
        _creating = State(initialValue: existing == nil)
        _selectedModel = State(initialValue: value.route.map { $0.provider + "/" + $0.model } ?? "")
        _effort = State(initialValue: value.route?.reasoningEffort ?? "")
        _longest = State(initialValue: value.route?.maxTokens.map { String($0) } ?? "")
        _temperature = State(initialValue: value.route?.temperature.map { String($0) } ?? "")
    }

    var body: some View {
        HubForm {
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            Section {
                if let models {
                    NavigationLink {
                        HubCatalogModelPicker(catalog: models, selection: $selectedModel)
                    } label: {
                        let current = models.models.first { $0.id == selectedModel }
                        HStack {
                            Text("Model")
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(current?.name ?? (selectedModel.isEmpty ? "Choose" : selectedModel)).lineLimit(1)
                                if let current {
                                    Text(models.providers.first { $0.id == current.provider }?.name ?? current.provider)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("hub.slot.model")
                    .onChange(of: selectedModel) { value in
                        // Going back to the saved model brings its own choices back.
                        let route = character.route.flatMap { $0.provider + "/" + $0.model == value ? $0 : nil }
                        effort = route?.reasoningEffort ?? ""
                        longest = route?.maxTokens.map { String($0) } ?? ""
                        temperature = route?.temperature.map { String($0) } ?? ""
                    }
                    if let selected = models.models.first(where: { $0.id == selectedModel }), !(selected.efforts ?? []).isEmpty || !effort.isEmpty {
                        Picker("Thinking", selection: $effort) {
                            Text("Model default").tag("")
                            if !effort.isEmpty, !(selected.efforts ?? []).contains(where: { $0.id == effort }) { Text(effort).tag(effort) }
                            ForEach(selected.efforts ?? []) { Text($0.name).tag($0.id) }
                        }
                    }
                } else {
                    HStack {
                        Text("Model")
                        Spacer()
                        Text(character.route?.model ?? "Loading…").foregroundStyle(.secondary)
                    }
                }
            } footer: { Text(slot.note).foregroundStyle(.secondary) }
            if let selected = models?.models.first(where: { $0.id == selectedModel }) { replySection(selected) }
            if slot == .voice {
                Section {
                    NavigationLink("Speaking voice", destination: HubSpeechSettingsView(api: api))
                } footer: { Text("One voice for every call, chosen in Speech.").foregroundStyle(.secondary) }
            }
            Section {
                TextEditor(text: $character.instructions).frame(minHeight: 140).accessibilityLabel("Instructions")
            } header: { Text("Instructions") } footer: { Text(slot.instructionsHint).foregroundStyle(.secondary) }
            if !creating {
                Section {
                    NavigationLink("Last model request",
                                   destination: HubCharacterRequestView(api: api, characterID: character.id))
                } footer: {
                    Text("Exactly what HUB last sent to this model.").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(busy)
        .navigationTitle(slot.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }.disabled(busy || selectedModel.isEmpty)
            }
        }
        .task {
            if models == nil { models = await api.savedInBackground(.models) }
            if let value = try? await api.modelCatalog() { models = value }
            else if models == nil { notice = "The models could not load. Check that HUB is online and open this page again." }
        }
    }

    private func replySection(_ model: HubModelCatalog.Model) -> some View {
        Section {
            HStack {
                Text("Longest reply")
                Spacer(minLength: 12)
                TextField("No limit", text: $longest)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Longest reply")
                    .accessibilityIdentifier("hub.slot.longestReply")
            }
            if model.editableParameters?.contains("temperature") == true || !temperature.isEmpty {
                HStack {
                    Text("Creativity")
                    Spacer(minLength: 12)
                    TextField("Model default", text: $temperature)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Creativity")
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("The longest reply is counted in tokens; 1000 is about 750 words.")
                if model.editableParameters?.contains("temperature") == true || !temperature.isEmpty {
                    Text("Creativity goes from 0, exact, to 2, free.")
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func save() async {
        guard !busy, let model = models?.models.first(where: { $0.id == selectedModel }) else {
            notice = "Choose a model first."
            return
        }
        guard character.instructions.utf16.count <= 12_000 else {
            notice = "The instructions are too long."
            return
        }
        guard let route = model.route(effort: effort, longestReply: longest, temperature: temperature) else {
            notice = "The longest reply goes from 1 to \(model.outputLimit) tokens, creativity from 0 to 2."
            return
        }
        var candidate = character
        candidate.route = route
        busy = true
        defer { busy = false }
        do {
            let known = Set(settings.characters.map(\.id))
            var updated = try await api.saveCharacter(candidate, revision: settings.revision, creating: creating)
            if creating, slot == .unrestricted,
               let made = updated.characters.first(where: { !known.contains($0.id) }) {
                updated = try await api.changeCharacterRole(.unrestricted, id: made.id, revision: updated.revision)
            }
            didChange(updated)
            dismiss()
        } catch {
            notice = "Could not confirm the save. Go back and open it again to check."
        }
    }
}

/// Shows the complete request HUB last sent to a model.
/// Reading it makes no model call.
@MainActor
private struct HubCharacterRequestView: View {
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
        .navigationTitle("Last model request")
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
                Button("No model") { selection = ""; dismiss() }.foregroundStyle(.secondary)
            }
        }
        .hubSearchBar("Find a model", text: $query)
        .navigationTitle("Model")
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
