import SwiftUI
import HubNative

@MainActor
struct HubWorkspaceSettingsView: View {
    let api: HubConversationAPI?
    var pushed = false
    let preferencesChanged: (HubChatPreferences) -> Void
    let iPhoneSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HubAssistantName.key) private var assistantName = "HUB"

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                Section("App") {
                    NavigationLink(destination: HubThemeSettingsView(api: api, changed: preferencesChanged)) {
                        Label("Theme", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("hub.settings.theme")
                    if let api {
                        NavigationLink(destination: HubGeneralSettingsView(api: api, changed: preferencesChanged)) {
                            Label("General", systemImage: "slider.horizontal.3")
                        }
                        .accessibilityIdentifier("hub.settings.general")
                        NavigationLink(destination: HubNotificationPreferencesView()) {
                            Label("Notifications", systemImage: "bell.badge")
                        }
                        .accessibilityIdentifier("hub.settings.notifications")
                        NavigationLink(destination: HubArchivedChatsView(api: api)) {
                            Label("Archived chats", systemImage: "archivebox")
                        }
                        .accessibilityIdentifier("hub.settings.archived")
                    }
                    Button {
                        iPhoneSettings()
                    } label: { Label("iPhone settings", systemImage: "iphone") }
                }
                if let api {
                    Section("Assistant") {
                        NavigationLink(destination: HubAssistantNameView(api: api)) {
                            HStack {
                                Label("Name", systemImage: "person.crop.circle")
                                Spacer()
                                Text(assistantName).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("hub.settings.assistant")
                        NavigationLink(destination: HubModelSlotsView(api: api)) {
                            Label("Models", systemImage: "square.stack.3d.up")
                        }
                        .accessibilityIdentifier("hub.settings.models")
                        NavigationLink(destination: HubInstructionsView(api: api)) {
                            Label("Instructions", systemImage: "doc.text")
                        }
                        NavigationLink(destination: HubSpeechSettingsView(api: api)) {
                            Label("Speech", systemImage: "waveform")
                        }
                        NavigationLink(destination: HubToolCatalogView(api: api)) {
                            Label("Tools", systemImage: "wrench.and.screwdriver")
                        }
                        NavigationLink(destination: HubUsageView(api: api, embedded: true)) {
                            Label("Usage limits", systemImage: "chart.bar.xaxis")
                        }
                        .accessibilityIdentifier("hub.settings.usage")
                    }
                    Section("Connected") {
                        NavigationLink(destination: HubKnowledgeSettingsView(api: api)) {
                            Label("Knowledge AI", systemImage: "circle.hexagongrid")
                        }
                        NavigationLink(destination: HubMailSettingsView(api: api)) {
                            Label("Email", systemImage: "envelope")
                        }
                        .accessibilityIdentifier("hub.settings.email")
                        NavigationLink(destination: HubModelsView(api: api)) {
                            Label("All models", systemImage: "cpu")
                        }
                        NavigationLink(destination: HubThreeDSettingsView(api: api)) {
                            Label("3D models", systemImage: "cube")
                        }
                        .accessibilityIdentifier("hub.settings.threeD")
                        NavigationLink(destination: HubTelegramSettingsView(api: api)) {
                            Label("Telegram", systemImage: "paperplane")
                        }
                    }
                } else {
                    Text("Connect to HUB to view its settings.").foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
            }
        }
    }
}

@MainActor
struct HubVoiceProfilesView: View {
    struct Editor: Identifiable {
        let id = UUID()
        let profileID: UUID?
        let revision: Int
        var settings: HubVoiceProfiles.Profile.Settings
    }

    let api: HubConversationAPI
    @State private var state: HubVoiceProfiles?
    @State private var editor: Editor?
    @State private var busy = true
    @State private var notice: String?
    @State private var deleting: HubVoiceProfiles.Profile?
    @State private var showingDelete = false

    var body: some View {
        HubList {
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if let state {
                Section {
                    if let active = state.active { Text("Current call · \(active.name)") }
                    Text("Your selection applies to the next voice call.").foregroundStyle(.secondary)
                }
                Section("Personalities") {
                    ForEach(state.profiles) { profile in profileRow(profile, state: state) }
                }
                if state.profiles.count < 50,
                   let seed = state.profiles.first(where: { $0.id == state.selectedId }) {
                    Button("New personality") {
                        var settings = seed.settings
                        settings.name = ""
                        settings.instructions = ""
                        editor = Editor(profileID: nil, revision: state.revision, settings: settings)
                    }
                }
            }
            if busy { ProgressView() }
            Button("Reload") { Task { await reload() } }.disabled(busy)
        }
        .navigationTitle("Voice personalities")
        .disabled(busy)
        .task { await reload() }
        .sheet(item: $editor) { draft in
            HubVoiceProfileEditor(api: api, original: draft) { command, revision in
                await change(command, revision: revision, closeEditor: true)
            }
        }
        .alert("Delete personality?", isPresented: $showingDelete, presenting: deleting) { profile in
            Button("Delete", role: .destructive) {
                if let revision = state?.revision { Task { await change(.delete(profile.id), revision: revision) } }
            }
        } message: { profile in
            Text(profile.settings.name)
        }
    }

    private func profileRow(_ profile: HubVoiceProfiles.Profile, state: HubVoiceProfiles) -> some View {
        HStack {
            Button {
                Task { await change(.select(profile.id), revision: state.revision) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(profile.settings.name, systemImage: profile.id == state.selectedId ? "checkmark.circle.fill" : "circle")
                    Text(profile.settings.route.model).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .disabled(profile.id == state.selectedId)
            Menu {
                Button("Edit") { editor = Editor(profileID: profile.id, revision: state.revision, settings: profile.settings) }
                if state.profiles.count < 50 {
                    Button("Duplicate") {
                        let name = profile.settings.name.utf16.count <= 53 ? profile.settings.name + " (copy)" : "Voice personality copy"
                        Task { await change(.duplicate(profile.id, name: name), revision: state.revision) }
                    }
                }
                if state.profiles.count > 1 {
                    Button("Delete", role: .destructive) { deleting = profile; showingDelete = true }
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Options for \(profile.settings.name)")
        }
    }

    @discardableResult
    private func change(_ command: HubConversationAPI.VoiceProfileChange, revision: Int, closeEditor: Bool = false) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            state = try await api.changeVoiceProfile(command, revision: revision)
            if closeEditor { editor = nil }
            notice = "Saved for your next voice call."
            return true
        } catch {
            notice = "HUB could not confirm the change. Check your connection and reload the list before trying again."
            return false
        }
    }

    private func reload() async {
        busy = true
        defer { busy = false }
        do { state = try await api.voiceProfiles(); notice = nil }
        catch { if !Task.isCancelled { notice = "Voice personalities could not load." } }
    }
}

/// The editor owns its draft so the sheet never depends on the list's state
/// being readable while it is presented.
@MainActor
private struct HubVoiceProfileEditor: View {
    typealias Editor = HubVoiceProfilesView.Editor
    let api: HubConversationAPI
    let original: Editor
    let save: (HubConversationAPI.VoiceProfileChange, Int) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var busy = false
    @State private var notice: String?
    @State private var catalog: HubVoiceProfileCatalog?
    @State private var models: [String: [HubVoiceProfileCatalog.Model]] = [:]
    @State private var catalogAttempt = 0
    @State private var modelAttempt = 0
    @State private var catalogError = false
    @State private var failedModelProvider: String?

    init(api: HubConversationAPI, original: Editor,
         save: @escaping (HubConversationAPI.VoiceProfileChange, Int) async -> Bool) {
        self.api = api
        self.original = original
        self.save = save
        _editor = State(initialValue: original)
    }

    var body: some View { editForm(original) }

    private func editForm(_ draft: Editor) -> some View {
        NavigationView {
            HubForm {
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                Section("Personality") {
                    TextField("Name", text: Binding(get: { editor?.settings.name ?? "" }, set: { editor?.settings.name = $0 }))
                    TextEditor(text: Binding(get: { editor?.settings.instructions ?? "" }, set: { editor?.settings.instructions = $0 }))
                        .frame(minHeight: 120).accessibilityLabel("Personality instructions")
                }
                if let settings = editor?.settings {
                    modelSection(settings.route)
                    speechSection(settings.speech)
                    toolSection(settings.tools)
                }
            }
            .disabled(busy)
            .navigationTitle(draft.profileID == nil ? "New personality" : "Edit personality")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { saveEditor() }.disabled(busy || !validEditor) }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(busy)
        .task(id: catalogAttempt) { await loadCatalog() }
        .task(id: ModelRequest(provider: editor?.settings.route.provider, attempt: modelAttempt)) {
            guard let provider = editor?.settings.route.provider else { return }
            await loadModels(provider)
        }
    }

    private func modelSection(_ route: HubCharacterSettings.Character.Route) -> some View {
        let options = models[route.provider]
        let current = options?.first { $0.id == route.model }
        return Section("Conversation model") {
            if let catalog {
                Picker("Connection", selection: Binding(get: { route.provider }, set: { provider in
                    if provider != route.provider { editor?.settings.route = .init(provider: provider, model: "") }
                })) {
                    if !catalog.providers.contains(where: { $0.id == route.provider }) { Text(route.provider).tag(route.provider) }
                    ForEach(catalog.providers) { Text($0.name).tag($0.id) }
                }
                if let options {
                    Picker("Model", selection: Binding(get: { route.model }, set: { model in
                        if model != route.model { editor?.settings.route = .init(provider: route.provider, model: model) }
                    })) {
                        if current == nil { Text(route.model.isEmpty ? "Choose a model" : route.model).tag(route.model) }
                        ForEach(options) { Text($0.name).tag($0.id) }
                    }
                    if let efforts = current?.efforts, !efforts.isEmpty {
                        Picker("Reasoning effort", selection: Binding(get: { route.reasoningEffort ?? "" }, set: {
                            editor?.settings.route.reasoningEffort = $0.isEmpty ? nil : $0
                        })) {
                            Text("Provider default").tag("")
                            if let saved = route.reasoningEffort, !efforts.contains(where: { $0.id == saved }) { Text(saved).tag(saved) }
                            ForEach(efforts) { Text($0.name).tag($0.id) }
                        }
                    }
                } else if failedModelProvider == route.provider {
                    Button("Retry loading models") { modelAttempt += 1 }
                } else {
                    ProgressView("Loading models…")
                }
            } else if catalogError {
                Text(route.model)
                Button("Retry loading voice options") { catalogAttempt += 1; modelAttempt += 1 }
            } else {
                ProgressView("Loading voice options…")
            }
        }
    }

    private func speechSection(_ value: HubCharacterSettings.Character.Speech) -> some View {
        Section("Local speech") {
            if let speech = catalog?.speech {
                Picker("Recognition model", selection: Binding(get: { value.stt.id }, set: { id in
                    if let option = speech.stt.first(where: { $0.id == id && $0.available }) {
                        editor?.settings.speech.stt = .init(engine: option.engine, model: option.model,
                                                           language: option.model.hasSuffix(".en") ? "en" : "auto")
                    }
                })) {
                    if !speech.stt.contains(where: { $0.id == value.stt.id && $0.available }) { Text(value.stt.id).tag(value.stt.id) }
                    ForEach(speech.stt.filter(\.available)) { Text($0.id).tag($0.id) }
                }
                Picker("Recognition language", selection: Binding(get: { value.stt.language ?? "auto" }, set: {
                    editor?.settings.speech.stt.language = $0
                })) {
                    Text("Automatic").tag("auto"); Text("English + Türkçe").tag("en-tr")
                    Text("English").tag("en"); Text("Türkçe").tag("tr")
                }.disabled(value.stt.model.hasSuffix(".en"))
                Picker("Voice engine", selection: Binding(get: { value.tts.id }, set: { id in
                    if let option = speech.tts.first(where: { $0.id == id && $0.available }),
                       let voice = option.voices?.first {
                        let multilingual = option.engine == "supertonic" || option.engine == "bilingual"
                        editor?.settings.speech.tts = .init(engine: option.engine, model: option.model, voice: voice,
                            language: multilingual ? "auto" : nil, steps: option.engine == "supertonic" ? 6 : nil,
                            turkishVoice: option.engine == "bilingual" ? "tr_TR-dfki-medium" : nil)
                    }
                })) {
                    if !speech.tts.contains(where: { $0.id == value.tts.id && $0.available }) { Text(value.tts.id).tag(value.tts.id) }
                    ForEach(speech.tts.filter(\.available)) { Text($0.id).tag($0.id) }
                }
                if let voices = speech.tts.first(where: { $0.id == value.tts.id })?.voices, !voices.isEmpty {
                    Picker("Spoken voice", selection: Binding(get: { value.tts.voice ?? "" }, set: { editor?.settings.speech.tts.voice = $0 })) {
                        if !voices.contains(value.tts.voice ?? "") { Text(value.tts.voice ?? "Default").tag(value.tts.voice ?? "") }
                        ForEach(voices, id: \.self) { Text($0).tag($0) }
                    }
                }
                if ["supertonic", "bilingual"].contains(value.tts.engine) {
                    Picker("Spoken language", selection: Binding(get: { value.tts.language ?? "auto" }, set: { editor?.settings.speech.tts.language = $0 })) {
                        Text("Automatic").tag("auto"); Text("English").tag("en"); Text("Türkçe").tag("tr")
                    }
                }
                NavigationLink {
                    HubSpeechSettingsView(api: api, downloadsOnly: true)
                        .onDisappear { catalogAttempt += 1 }
                } label: {
                    Text("Manage speech downloads")
                }
            } else {
                Text("Recognition · \(value.stt.model)")
                Text("Spoken voice · \(value.tts.voice ?? value.tts.model)")
            }
        }
    }

    private func toolSection(_ policy: HubCharacterSettings.Character.ToolPolicy) -> some View {
        Section("Tools & permissions") {
            if let catalog {
                Toggle("Inherit tools", isOn: Binding(get: { policy.mode == "inherit" }, set: { inherit in
                    editor?.settings.tools = .init(mode: inherit ? "inherit" : "allow", names: inherit ? nil : [])
                }))
                if policy.mode == "allow" {
                    let registered = catalog.tools.map(\.name)
                    let names = Set(registered + (policy.names ?? [])).sorted()
                    ForEach(names, id: \.self) { name in profileTool(name, policy: policy, catalog: catalog) }
                }
            }
        }
    }

    private func profileTool(_ name: String, policy: HubCharacterSettings.Character.ToolPolicy,
                             catalog: HubVoiceProfileCatalog) -> some View {
        Toggle(isOn: Binding(get: { policy.names?.contains(name) == true }, set: { allowed in
            var selected = Set(editor?.settings.tools.names ?? [])
            if allowed, selected.count < 512 { selected.insert(name) }
            if !allowed { selected.remove(name) }
            editor?.settings.tools.names = selected.sorted()
        })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                Text(catalog.tools.first { $0.id == name }?.description ?? "Unavailable on this host")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private struct ModelRequest: Equatable {
        let provider: String?
        let attempt: Int
    }

    private func loadCatalog() async {
        catalogError = false
        do {
            let value = try await api.voiceProfileCatalog()
            if !Task.isCancelled { catalog = value }
        } catch {
            if !Task.isCancelled { catalogError = true }
        }
    }

    private func loadModels(_ provider: String) async {
        guard models[provider] == nil else { return }
        failedModelProvider = nil
        do {
            let options = try await api.voiceProfileModels(provider: provider)
            if !Task.isCancelled { models[provider] = options }
        } catch {
            if !Task.isCancelled { failedModelProvider = provider }
        }
    }

    private var validEditor: Bool {
        guard let settings = editor?.settings else { return false }
        return (1...60).contains(settings.name.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count)
            && settings.instructions.utf16.count <= 12_000 && !settings.route.model.isEmpty
    }

    private func saveEditor() {
        guard var editor, validEditor, !busy else { return }
        editor.settings.name = editor.settings.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let command: HubConversationAPI.VoiceProfileChange
        if let id = editor.profileID { command = .edit(id, editor.settings) }
        else { command = .create(editor.settings) }
        let revision = editor.revision
        Task {
            busy = true
            let saved = await save(command, revision)
            busy = false
            if !saved { notice = "HUB could not confirm the change. Check your connection and reload the list before trying again." }
        }
    }
}

@MainActor
private struct HubGeneralSettingsView: View {
    let api: HubConversationAPI
    let changed: (HubChatPreferences) -> Void
    @State private var settings: HubChatPreferences?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        HubForm {
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            if let settings {
                Section("Appearance") {
                    Picker("Theme", selection: Binding(get: { settings.appearance }, set: { update(.appearance($0)) })) {
                        Text("System").tag(HubChatPreferences.Appearance.system)
                        Text("Light").tag(HubChatPreferences.Appearance.light)
                        Text("Dark").tag(HubChatPreferences.Appearance.dark)
                    }
                }
                .disabled(busy || !settings.writable)
                if settings.canSetLanguage {
                    Section("Language") {
                        Picker("App language", selection: Binding(get: { settings.interfaceLanguage ?? "" }, set: { id in
                            if let language = HubChatPreferences.Language(rawValue: id) { update(.language(language)) }
                        })) {
                            if settings.interfaceLanguage == nil { Text("Device language").tag("") }
                            if let selected = settings.interfaceLanguage, HubChatPreferences.Language(rawValue: selected) == nil {
                                Text(Locale.current.localizedString(forIdentifier: selected) ?? selected).tag(selected)
                            }
                            Text(verbatim: "English").tag("en")
                            Text(verbatim: "中文").tag("zh")
                        }
                    }
                    .disabled(busy)
                }
                Section("Chat") {
                    Stepper("Conversation text size · \(settings.fontSize)", value: Binding(
                        get: { settings.fontSize }, set: { update(.fontSize($0)) }), in: 12...17)
                    Picker("Messages while it works", selection: Binding(
                        get: { settings.busyEnter }, set: { update(.busyEnter($0)) })) {
                        Text("Wait their turn").tag(HubChatPreferences.Delivery.queue)
                        Text("Go in right away").tag(HubChatPreferences.Delivery.steer)
                    }
                    Picker("Steps in chat", selection: Binding(
                        get: { settings.transcript }, set: { update(.transcript($0)) })) {
                        Text("Shown").tag(HubChatPreferences.Transcript.normal)
                        Text("Short").tag(HubChatPreferences.Transcript.compact)
                    }
                }
                .disabled(busy || !settings.writable)
                if !settings.writable { Text("These preferences are read-only on this HUB.").font(.footnote) }
            }
            if busy { ProgressView() }
            if error != nil && !busy { Button("Refresh settings") { Task { await load() } } }
        }
        .navigationTitle("General")
        .task { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await api.chatPreferences()
            guard !Task.isCancelled else { return }
            settings = value
            changed(value)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = "Could not load chat preferences." }
        }
    }

    private func update(_ change: HubChatPreferences.Change) {
        guard !busy, let settings, settings.writable else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await api.updateChatPreferences(change, from: settings)
                self.settings = value
                changed(value)
                error = nil
            } catch {
                self.error = "Could not confirm the change. Refresh to read the current value."
            }
        }
    }
}

@MainActor
private struct HubToolCatalogView: View {
    let api: HubConversationAPI
    @State private var catalog: HubToolCatalog?
    @State private var characterID = ""
    @State private var filter = Filter.current
    @State private var search = ""
    @State private var failed = false
    @State private var loading = true
    @State private var attempt = 0

    private enum Filter: String, CaseIterable {
        case current = "Current tools"
        case allowed = "Allowed by character"
        case denied = "Disabled for character"
        case unregistered = "Not registered"
        case retired = "Retired tools"
    }

    var body: some View {
        HubList {
            if loading { ProgressView("Loading tools…") }
            if failed {
                Text("Could not load tools.").foregroundStyle(.secondary)
                Button("Retry") { attempt += 1 }
            }
            if let catalog {
                let character = catalog.characters.first { $0.id == characterID }
                Section {
                    Picker("Used by", selection: $characterID) {
                        ForEach(catalog.characters) { Text($0.name).tag($0.id) }
                    }
                    Picker("Tool access", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if character?.configured == false {
                        Text("This one needs a model before it can run.").foregroundStyle(.secondary)
                    }
                    if let browser = catalog.services?.browser {
                        Text(browser.ready ? "Browser ready" : (browser.installed ? "Browser starts when needed" : "Browser setup needed on HUB"))
                    }
                    Button("Refresh") { attempt += 1 }.disabled(loading)
                }
                let tools = matchingTools(catalog.tools, character: character)
                Section {
                    if tools.isEmpty { Text("No matching tools").foregroundStyle(.secondary) }
                    ForEach(tools) { tool in toolRow(tool, character: character) }
                } header: { Text("\(tools.count) tools") }
                Section { Text(catalog.meaning).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Tools")
        .searchable(text: $search, prompt: "Find a tool…")
        .task(id: attempt) { await load() }
        .refreshable { await load() }
    }

    private func matchingTools(_ tools: [HubToolCatalog.Tool], character: HubToolCatalog.Character?) -> [HubToolCatalog.Tool] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return tools.filter { tool in
            guard tool.isRetired == (filter == .retired),
                  query.isEmpty || "\(tool.name) \(tool.description)".localizedCaseInsensitiveContains(query) else { return false }
            let allowed = character?.allows(tool) ?? !tool.isRetired
            switch filter {
            case .current, .retired: return true
            case .allowed: return allowed
            case .denied: return !allowed
            case .unregistered: return !tool.isRegistered
            }
        }
    }

    private func toolRow(_ tool: HubToolCatalog.Tool, character: HubToolCatalog.Character?) -> some View {
        DisclosureGroup {
            Text(tool.isRetired ? "Use the current Knowledge and Skills tools." : tool.description)
                .textSelection(.enabled)
            if let parameters = tool.parameters {
                DisclosureGroup("Tool inputs") {
                    Text(parameters.displayText).font(.footnote.monospaced()).textSelection(.enabled)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name)
                Text(accessLabel(tool, character: character)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func accessLabel(_ tool: HubToolCatalog.Tool, character: HubToolCatalog.Character?) -> String {
        if tool.isRetired { return "Retired" }
        if character?.allows(tool) == false { return "Disabled" }
        if !tool.isRegistered { return "Not registered" }
        if tool.hostRegistered { return "Allowed · host tool" }
        if let character, tool.characterContexts.contains(character.id) { return "Allowed · active context" }
        return "Allowed · context dependent"
    }

    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            let value = try await api.toolCatalog()
            guard !Task.isCancelled else { return }
            catalog = value
            if !value.characters.contains(where: { $0.id == characterID }) {
                characterID = value.characters.first?.id ?? ""
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

@MainActor
private struct HubTelegramSettingsView: View {
    let api: HubConversationAPI
    @State private var status: HubTelegramStatus?
    @State private var token = ""
    @State private var busy = false
    @State private var failed = false
    @State private var confirmApproval = false

    var body: some View {
        HubForm {
            if busy { ProgressView("Checking Telegram…") }
            if failed { Text("Could not confirm the operation. Refresh Telegram status to check.").foregroundStyle(.secondary) }
            if let status {
                Section("Connection") {
                    Text(status.state.replacingOccurrences(of: "-", with: " ").capitalized)
                    if let label = status.accountLabel { Text(label) }
                    if let issue = status.issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    Button("Reconnect") { Task { await update { try await api.reconnectTelegram() } } }
                }
                if let pairing = status.request {
                    Section("Pairing request") {
                        Text(pairing.senderLabel)
                        Text(pairing.code).font(.body.monospaced()).textSelection(.enabled)
                        if let expires = pairing.expiresAt {
                            Text(Date(timeIntervalSince1970: expires / 1000).formatted()).font(.caption)
                        }
                        Button("Approve pairing") { confirmApproval = true }
                    }
                }
            }
            Section("Bot setup") {
                SecureField("Bot token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Connect bot") {
                    let submitted = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    token = ""
                    Task { await update { try await api.connectTelegram(token: submitted) } }
                }
                .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button("Refresh") { Task { await update { try await api.telegramStatus() } } }
        }
        .disabled(busy)
        .navigationTitle("Telegram")
        .task { await update { try await api.telegramStatus() } }
        .confirmationDialog("Approve this Telegram account?", isPresented: $confirmApproval,
                            titleVisibility: .visible, presenting: status?.request) { pairing in
            Button("Approve pairing") { Task { await update { try await api.approveTelegram(requestID: pairing.requestId) } } }
        } message: { pairing in
            Text(pairing.senderLabel)
        }
    }

    private func update(_ operation: () async throws -> HubTelegramStatus) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { status = try await operation(); failed = false }
        catch { if !Task.isCancelled { failed = true } }
    }
}

/// Photo to 3D with TRELLIS.2 on Hugging Face's free GPUs. A free read
/// token gives this account its own daily quota; it is kept on HUB only.
@MainActor
private struct HubThreeDSettingsView: View {
    let api: HubConversationAPI
    @State private var settings: HubThreeDSettings?
    @State private var token = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        HubForm {
            Section {
                Text("HUB turns a photo into a 3D model with Microsoft TRELLIS.2 on Hugging Face's free GPUs. The assistant asks before each photo leaves your PC.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                if let settings {
                    Label(settings.huggingFace.configured ? "Token saved" : "No token yet",
                          systemImage: settings.huggingFace.configured ? "checkmark.circle.fill" : "exclamationmark.circle")
                } else if busy {
                    ProgressView()
                }
                SecureField("Read token (hf_…)", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(settings?.huggingFace.configured == true ? "Replace token" : "Save token") { save(token) }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                if settings?.huggingFace.configured == true {
                    Button("Remove token", role: .destructive) { save("") }.disabled(busy)
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
                Link("Create a free token on huggingface.co", destination: URL(string: "https://huggingface.co/settings/tokens")!)
                    .font(.footnote)
            } header: {
                Text("Hugging Face")
            } footer: {
                Text("Choose the Read type. Without a token Hugging Face rarely has a free GPU for HUB.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("3D models")
        .task { await load { try await api.threeDSettings() } }
    }

    private func save(_ value: String) {
        token = ""
        Task { await load { try await api.saveHuggingFaceToken(value) } }
    }

    private func load(_ operation: () async throws -> HubThreeDSettings) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { settings = try await operation(); problem = nil }
        catch { if !Task.isCancelled { problem = "HUB did not accept that. Check the token starts with hf_ and try again." } }
    }
}

@MainActor
private struct HubKnowledgeSettingsView: View {
    let api: HubConversationAPI
    @State private var status: HubKnowledgeStatus?
    @State private var draft: HubKnowledgeSettings?
    @State private var models: HubModelCatalog?
    @State private var error: String?
    @State private var busy = false
    @State private var showModels = false
    @State private var confirmModelCheck = false
    @State private var modelCheckPassed = false

    var body: some View {
        HubForm {
            if let error { Text(error).foregroundStyle(.secondary) }
            if busy { ProgressView("Updating Knowledge AI…") }
            if modelCheckPassed { Label("Model connection verified", systemImage: "checkmark.circle") }
            if let status, let draft {
                form(status, draft: draft)
            } else if !busy {
                Button("Retry") { Task { await load() } }
            }
        }
        .disabled(busy)
        .navigationTitle("Knowledge AI")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if let draft, let status {
                    Button("Save") { Task { await save(draft) } }.disabled(busy || draft == status.settings)
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $showModels) { modelPicker }
        .alert("Test Knowledge AI model?", isPresented: $confirmModelCheck) {
            Button("Test model") { Task { await checkModel() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HUB may send a short request to your saved model using the Knowledge AI budget.")
        }
    }

    private func form(_ status: HubKnowledgeStatus, draft: HubKnowledgeSettings) -> some View {
        Group {
            Section("General") {
                Toggle("Process knowledge", isOn: setting(\.enabled, fallback: draft.enabled))
                Button {
                    showModels = true
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Choose model")
                        Text("\(draft.provider) · \(draft.model)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let model = models?.models.first(where: { $0.provider == draft.provider && $0.modelID == draft.model }),
                   let efforts = model.efforts, !efforts.isEmpty {
                    Picker("Reasoning effort", selection: setting(\.reasoningEffort, fallback: draft.reasoningEffort)) {
                        Text("Provider default").tag("")
                        if !draft.reasoningEffort.isEmpty, !efforts.contains(where: { $0.id == draft.reasoningEffort }) {
                            Text(draft.reasoningEffort).tag(draft.reasoningEffort)
                        }
                        ForEach(efforts) { Text($0.name).tag($0.id) }
                    }
                }
                Button("Test model connection") { confirmModelCheck = true }
                    .disabled(draft.provider != status.settings.provider || draft.model != status.settings.model ||
                              draft.reasoningEffort != status.settings.reasoningEffort)
                Picker("When to run", selection: setting(\.mode, fallback: draft.mode)) {
                    Text("Automatically").tag("automatic")
                    Text("Review proposals first").tag("review")
                    Text("Only when started manually").tag("manual")
                }
                Picker("Wait after a chat", selection: setting(\.idleSeconds, fallback: draft.idleSeconds)) {
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                    if ![60, 300, 900, 3600].contains(draft.idleSeconds) {
                        Text("\(draft.idleSeconds) seconds").tag(draft.idleSeconds)
                    }
                }
                Toggle("Extract lasting notes", isOn: flag(\.extractMemories))
            }
            Section("Sources") {
                choices([("pwa", "HUB chats"), ("telegram", "Telegram"), ("voice", "Voice"),
                         ("workers", "Delegated work"), ("imports", "Imports")], key: \.channels)
                DisclosureGroup("What to remember") {
                    choices([("preferences", "Personal preferences"), ("decisions", "Decisions"),
                             ("projects", "Projects"), ("learning", "Learning"), ("people", "People in your life"),
                             ("life", "Routines and life events"), ("summaries", "Summaries")], key: \.categories)
                }
                Picker("Assistant explanations", selection: setting(\.assistantEvidence, fallback: draft.assistantEvidence)) {
                    Text("Confirmed information").tag("confirmed-only")
                    Text("Include useful explanations").tag("useful-explanations")
                }
            }
            Section("Links and reflections") {
                Picker("Detail", selection: setting(\.detail, fallback: draft.detail)) {
                    Text("Concise").tag("concise")
                    Text("Balanced").tag("balanced")
                    Text("Detailed").tag("detailed")
                }
                Picker("Language", selection: setting(\.language, fallback: draft.language)) {
                    Text("Conversation language").tag("auto")
                    Text("Türkçe").tag("tr")
                    Text("English").tag("en")
                }
                Picker("New links", selection: setting(\.linking, fallback: draft.linking)) {
                    Text("Link related records").tag("inline")
                    Text("Off").tag("off")
                }
                Stepper("Maximum links · \(draft.maxLinks)", value: setting(\.maxLinks, fallback: draft.maxLinks), in: 1...12)
                Toggle("Save sourced reflections", isOn: flag(\.reflections))
                Toggle("Suggest profile edits", isOn: flag(\.profileSuggestions))
                NavigationLink("Reflections and profile suggestions", destination: HubKnowledgeProfileReviewView(api: api))
                TextEditor(text: setting(\.instructions, fallback: draft.instructions))
                    .frame(minHeight: 86).accessibilityLabel("Knowledge instructions")
            }
            Section("Usage and limits") {
                Text(status.status.replacingOccurrences(of: "-", with: " ").capitalized)
                Text("\(status.counts["queued"] ?? 0) queued · \(status.counts["working"] ?? 0) working · \(status.counts["failed"] ?? 0) failed")
                Text("Today $\(status.todayEstimatedCost, specifier: "%.4f") · Month $\(status.monthEstimatedCost ?? 0, specifier: "%.4f")")
                number("Daily budget (USD)", key: \.dailyBudget, fallback: draft.dailyBudget)
                number("Monthly budget (USD)", key: \.monthlyBudget, fallback: draft.monthlyBudget)
                number("Input price per 1M tokens", key: \.inputPrice, fallback: draft.inputPrice)
                number("Output price per 1M tokens", key: \.outputPrice, fallback: draft.outputPrice)
                NavigationLink("Knowledge AI Activity", destination: HubKnowledgeActivityView(api: api, pushed: true))
                if let recalls = status.recalls {
                    NavigationLink("Notes recalled in chats", destination: HubKnowledgeRecallsView(api: api, records: recalls))
                }
                DisclosureGroup("Storage and search") {
                    Text("\(status.notes) saved notes")
                    Text("Search index: \(status.embedding)")
                    if let ready = status.historyArchivesReady { Text(ready ? "Conversation archive ready" : "Conversation archive is preparing") }
                    if let outcomes = status.outcomes {
                        Text("\(outcomes["organized"] ?? 0) organized · \(outcomes["written"] ?? 0) updated · \(outcomes["skipped"] ?? 0) skipped · \(outcomes["archive-only"] ?? 0) archived")
                    }
                }
            }
        }
    }

    private var modelPicker: some View {
        NavigationView {
            HubList {
                if let models {
                    ForEach(models.models.filter { $0.available != false }) { model in
                        Button {
                            draft?.provider = model.provider
                            draft?.model = model.modelID
                            draft?.reasoningEffort = model.defaultEffort ?? ""
                            if let pricing = model.pricing {
                                draft?.inputPrice = max(0.001, pricing.input)
                                draft?.outputPrice = max(0.001, pricing.output)
                            }
                            showModels = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(model.name).font(.headline)
                                Text(model.provider).font(.caption)
                            }
                        }
                    }
                } else {
                    ProgressView("Loading models…")
                    Button("Retry") { Task { models = try? await api.modelCatalog() } }
                }
            }
            .navigationTitle("Knowledge AI model")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showModels = false } } }
            .task { if models == nil { models = try? await api.modelCatalog() } }
        }
        .navigationViewStyle(.stack)
    }

    private func setting<Value>(_ key: WritableKeyPath<HubKnowledgeSettings, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft?[keyPath: key] ?? fallback }, set: { draft?[keyPath: key] = $0 })
    }

    private func flag(_ key: WritableKeyPath<HubKnowledgeSettings, Bool?>) -> Binding<Bool> {
        Binding(get: { draft?[keyPath: key] ?? false }, set: { draft?[keyPath: key] = $0 })
    }

    private func choices(_ options: [(String, String)], key: WritableKeyPath<HubKnowledgeSettings, [String]>) -> some View {
        ForEach(options.indices, id: \.self) { index in
            let option = options[index]
            Toggle(option.1, isOn: Binding(get: { draft?[keyPath: key].contains(option.0) ?? false }, set: { enabled in
                guard var value = draft?[keyPath: key] else { return }
                value.removeAll { $0 == option.0 }
                if enabled { value.append(option.0) }
                draft?[keyPath: key] = value
            }))
        }
    }

    private func number(_ label: String, key: WritableKeyPath<HubKnowledgeSettings, Double>, fallback: Double) -> some View {
        TextField(label, value: setting(key, fallback: fallback), format: .number).keyboardType(.decimalPad)
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await api.knowledgeStatus()
            if !Task.isCancelled { status = value; draft = value.settings; error = nil }
        } catch {
            if !Task.isCancelled { self.error = "Could not load Knowledge AI settings." }
        }
    }

    private func save(_ value: HubKnowledgeSettings) async {
        guard !busy else { return }
        guard value.instructions.utf16.count <= 4_000,
              !value.channels.isEmpty, !value.categories.isEmpty,
              [value.dailyBudget, value.monthlyBudget, value.inputPrice, value.outputPrice].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 100 }) else {
            error = "Check the instruction length, sources, categories and budget values."
            return
        }
        busy = true
        modelCheckPassed = false
        defer { busy = false }
        do {
            let saved = try await api.saveKnowledgeSettings(value)
            status = saved
            draft = saved.settings
            error = nil
        } catch {
            self.error = "Could not confirm the save. Your settings draft is retained."
        }
    }

    private func checkModel() async {
        guard !busy, let saved = status?.settings else { return }
        busy = true
        modelCheckPassed = false
        defer { busy = false }
        do {
            try await api.checkKnowledgeModel(provider: saved.provider, model: saved.model, effort: saved.reasoningEffort)
            status = (try? await api.knowledgeStatus()) ?? status
            error = nil
            modelCheckPassed = true
        } catch {
            self.error = "Could not verify the saved model connection. Check Knowledge AI activity and budget."
        }
    }
}

@MainActor
private struct HubKnowledgeRecallsView: View {
    let api: HubConversationAPI
    let records: [HubKnowledgeStatus.Recall]

    var body: some View {
        HubList {
            if records.isEmpty { Text("No recall activity has been recorded.").foregroundStyle(.secondary) }
            ForEach(records.indices, id: \.self) { index in
                let record = records[index]
                Section {
                    if record.status == "used" { Text("\(record.notes.count) notes recalled") }
                    else if record.status == "empty" { Text("No related records found") }
                    else { Text("Recall was unavailable for this reply") }
                    if let context = record.context {
                        Text("Estimated context · \(context.estimatedTokens) tokens · \(context.bytes) bytes").font(.footnote)
                    }
                    if let coverage = record.coverage, !coverage.complete {
                        Text("\(coverage.omitted) sources were omitted from the search index.").font(.footnote)
                    }
                    ForEach(record.notes.indices, id: \.self) { noteIndex in
                        let note = record.notes[noteIndex]
                        NavigationLink(destination: HubKnowledgeProfileSourceView(api: api, id: note.id)) {
                            VStack(alignment: .leading) {
                                Text(note.title)
                                Text(note.reason.replacingOccurrences(of: "-", with: " ").capitalized)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(record.query).textCase(nil)
                }
            }
        }
        .navigationTitle("Recalled notes")
    }
}

@MainActor
private struct HubKnowledgeProfileReviewView: View {
    let api: HubConversationAPI
    @State private var review: HubKnowledgeProfileReview?
    @State private var request: Pending?
    @State private var busy = false
    @State private var error: String?
    @State private var needsRefresh = false

    private struct Pending: Identifiable {
        let suggestion: HubKnowledgeProfileReview.Suggestion
        let decision: HubKnowledgeProfileReview.Decision
        var id: String { suggestion.id }
        var title: String {
            switch decision {
            case .approve: "Apply this profile suggestion?"
            case .reject: "Reject this profile suggestion?"
            case .undo: "Undo this profile change?"
            }
        }
    }

    var body: some View {
        HubList {
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            if busy { ProgressView() }
            if let review {
                Section {
                    if review.suggestions.isEmpty { Text("No profile changes yet.").foregroundStyle(.secondary) }
                    ForEach(review.suggestions.reversed()) { suggestion in
                        DisclosureGroup {
                            Text(suggestion.text).textSelection(.enabled)
                            Text(suggestion.evidence).italic().textSelection(.enabled)
                            Text(suggestion.status.capitalized).font(.footnote).foregroundStyle(.secondary)
                            if let id = suggestion.conversationId { sourceLink(id) }
                            if suggestion.status == "pending" {
                                Button("Apply to profile") { request = Pending(suggestion: suggestion, decision: .approve) }
                                    .disabled(needsRefresh)
                                Button("Reject", role: .destructive) { request = Pending(suggestion: suggestion, decision: .reject) }
                                    .disabled(needsRefresh)
                            } else if suggestion.status == "applied" {
                                Button("Undo profile change") { request = Pending(suggestion: suggestion, decision: .undo) }
                                    .disabled(needsRefresh)
                            }
                        } label: {
                            // Each change is named by the fact itself, not "profile".
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.text).lineLimit(2)
                                Text(suggestion.target == "USER.md" ? "Your profile · \(suggestion.status)" : "Instructions · \(suggestion.status)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Profile changes")
                } footer: {
                    Text("HUB adds what you tell it about yourself to your profile by itself, dated and with its source. Undo any change here.").foregroundStyle(.secondary)
                }
                Section("Sourced reflections") {
                    if review.reflections.isEmpty { Text("No reflections yet.").foregroundStyle(.secondary) }
                    ForEach(review.reflections.reversed()) { reflection in
                        DisclosureGroup(reflection.scope == "character" ? "Character reflection" : "User reflection") {
                            Text(reflection.observation).textSelection(.enabled)
                            Text(reflection.evidence).italic().textSelection(.enabled)
                            if let id = reflection.conversationId { sourceLink(id) }
                        }
                    }
                }
            }
            Button("Refresh") { Task { await refresh() } }
        }
        .disabled(busy)
        .navigationTitle("Profile review")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .alert(item: $request) { pending in
            Alert(title: Text(pending.title), message: Text(pending.suggestion.text),
                  primaryButton: .default(Text("Confirm")) { Task { await apply(pending) } }, secondaryButton: .cancel())
        }
    }

    private func sourceLink(_ id: String) -> some View {
        NavigationLink("View original source", destination: HubKnowledgeProfileSourceView(api: api, id: id))
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            review = try await api.knowledgeProfileReview()
            error = nil
            needsRefresh = false
        } catch {
            self.error = "Could not load reflections and profile suggestions."
            needsRefresh = true
        }
    }

    private func apply(_ pending: Pending) async {
        guard !busy, !needsRefresh else { return }
        busy = true
        do {
            try await api.decideKnowledgeProfile(pending.suggestion, decision: pending.decision)
        } catch {
            busy = false
            needsRefresh = true
            self.error = "Could not confirm the profile change. Refresh to check what HUB saved."
            return
        }
        busy = false
        needsRefresh = true
        await refresh()
    }
}

@MainActor
private struct HubKnowledgeProfileSourceView: View {
    let api: HubConversationAPI
    let id: String
    @State private var note: HubKnowledgeNote?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            if let note { Text(note.content).textSelection(.enabled).padding() }
            else if failed { Button("Retry loading source") { attempt += 1 }.padding() }
            else { ProgressView("Loading source…").padding() }
        }
        .navigationTitle(note?.title ?? "Original source")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            failed = false
            do { note = try await api.knowledgeNote(id: id) }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

@MainActor
private struct HubModelsView: View {
    let api: HubConversationAPI
    @State private var catalog: HubModelCatalog?
    @State private var query = ""
    @State private var provider = ""
    @State private var favorites = false
    @State private var busy = false
    @State private var error: String?
    @State private var enabledModels: Set<String> = []
    @State private var sort = Sort.name

    private enum Sort: String, CaseIterable { case name = "Name", recent = "Newest", price = "Lowest price" }

    var body: some View {
        HubList {
            if let error { Text(error).foregroundStyle(.secondary) }
            if busy { ProgressView("Updating models…") }
            if let catalog {
                Section {
                    Picker("Provider", selection: $provider) {
                        Text("All providers").tag("")
                        ForEach(catalog.providers) { Text($0.name).tag($0.id) }
                    }
                    Picker("Sort", selection: $sort) {
                        ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Favorites", isOn: $favorites)
                    Button("Refresh catalogue") { Task { await load(refresh: true) } }
                }
                .disabled(busy)
                if let warning = catalog.warning { Text(warning).foregroundStyle(.secondary) }
                if catalog.stale { Text("Showing the saved catalogue while HUB refreshes.").font(.footnote) }
                let filtered = models(catalog)
                if filtered.isEmpty { Text("No matching models").foregroundStyle(.secondary) }
                Section {
                    ForEach(filtered.prefix(100)) { model in
                        modelRow(model)
                    }
                    if filtered.count > 100 { Text("Refine search to see more models.").foregroundStyle(.secondary) }
                } header: { Text("\(filtered.count) models") }
                Section("Providers") {
                    ForEach(catalog.providers) { Text($0.name) }
                }
            } else if !busy {
                Button("Retry") { Task { await load() } }
            }
        }
        .navigationTitle("All models")
        .searchable(text: $query, prompt: "Search models")
        .task { await load() }
        .refreshable { await load() }
    }

    private func models(_ catalog: HubModelCatalog) -> [HubModelCatalog.Model] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.models.filter {
            (!favorites || $0.favorite == true) && (provider.isEmpty || $0.provider == provider) &&
                (text.isEmpty || "\($0.name) \($0.modelID)".localizedCaseInsensitiveContains(text))
        }.sorted {
            switch sort {
            case .name: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .recent: return ($0.created ?? 0) > ($1.created ?? 0)
            case .price: return ($0.pricing?.input ?? .infinity) < ($1.pricing?.input ?? .infinity)
            }
        }
    }

    private func modelRow(_ model: HubModelCatalog.Model) -> some View {
        DisclosureGroup {
            if let description = model.description { Text(description).font(.footnote) }
            Text("Input · \(model.input.joined(separator: ", "))").font(.footnote)
            if let maxTokens = model.maxTokens { Text("Output limit · \(maxTokens)").font(.footnote) }
            if let efforts = model.efforts, !efforts.isEmpty {
                Text("Reasoning · \(efforts.map(\.name).joined(separator: ", "))").font(.footnote)
            }
            if let supported = model.supportedParameters, !supported.isEmpty {
                Text("Parameters · \(supported.joined(separator: ", "))").font(.footnote)
            }
            if !model.enabled && !enabledModels.contains(model.id) {
                Button("Enable model") { Task { await enable(model) } }
                    .buttonStyle(.borderless).disabled(busy || model.available == false)
            } else {
                Text("Ready to use").font(.footnote).foregroundStyle(.secondary)
            }
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name).font(.headline)
                    Text("\(model.provider) · \(model.modelID)").font(.caption).foregroundStyle(.secondary)
                    Text(capabilities(model)).font(.caption).foregroundStyle(.secondary)
                    if let price = model.pricing {
                        Text("$\(price.input, specifier: "%.3f") input / $\(price.output, specifier: "%.3f") output per 1M tokens")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { Task { await favorite(model) } } label: {
                    Image(systemName: model.favorite == true ? "star.fill" : "star")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(model.favorite == true ? "Remove favorite" : "Favorite")
                .disabled(busy)
            }
        }
    }

    private func capabilities(_ model: HubModelCatalog.Model) -> String {
        var facts: [String] = []
        if let context = model.contextWindow { facts.append("\(context / 1000)k context") }
        facts.append(model.tools ? "Tools" : "Chat only")
        if model.input.contains("image") { facts.append("Images") }
        if model.reasoning { facts.append("Reasoning") }
        if model.available == false { facts.append("Temporarily paused") }
        return facts.joined(separator: " · ")
    }

    private func load(refresh: Bool = false) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { catalog = try await api.modelCatalog(refresh: refresh) }
        catch { if !Task.isCancelled { self.error = "Could not load the model catalogue." } }
    }

    private func favorite(_ model: HubModelCatalog.Model) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { catalog = try await api.setModelFavorite(model, selected: model.favorite != true) }
        catch { self.error = "Could not confirm the favorite. Refresh the catalogue to check." }
    }

    private func enable(_ model: HubModelCatalog.Model) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await api.enableCatalogModel(model)
            enabledModels.insert(model.id)
        } catch {
            self.error = "Could not confirm model availability. Refresh the catalogue to check."
        }
    }
}

@MainActor
struct HubInstructionsView: View {
    let api: HubConversationAPI
    var sessionID: String? = nil
    @State private var catalog: HubInstructionCatalog?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        HubList {
            if let catalog {
                Section("Shared files") {
                    ForEach(catalog.shared) { row($0) }
                }
                Section("Assistant instructions") {
                    ForEach(catalog.characters) { row($0.instructions) }
                }
                if let request = catalog.lastRequest {
                    Section("Last request") {
                        DisclosureGroup("System prompt") { Text(request.system).textSelection(.enabled) }
                        ForEach(request.workspace.indices, id: \.self) { index in
                            DisclosureGroup("Workspace instructions \(index + 1)") {
                                Text(request.workspace[index]).textSelection(.enabled)
                            }
                        }
                    }
                }
            } else if let error {
                Text(error)
                Button("Retry") { attempt += 1 }
            } else {
                ProgressView("Loading instructions…")
            }
        }
        .navigationTitle("Instructions")
        .task(id: attempt) {
            error = nil
            do { catalog = try await api.instructions(sessionID: sessionID) }
            catch { if !Task.isCancelled { self.error = "Could not load instructions." } }
        }
    }

    private func row(_ file: HubInstructionCatalog.File) -> some View {
        NavigationLink(destination: HubInstructionEditor(file: file, api: api, didSave: { catalog = $0 })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(file.name)
                Text(file.scope).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

@MainActor
private struct HubInstructionEditor: View {
    let api: HubConversationAPI
    let didSave: (HubInstructionCatalog) -> Void
    @State private var file: HubInstructionCatalog.File
    @State private var draft: String
    @State private var busy = false
    @State private var notice: String?

    init(file: HubInstructionCatalog.File, api: HubConversationAPI, didSave: @escaping (HubInstructionCatalog) -> Void) {
        self.api = api
        self.didSave = didSave
        _file = State(initialValue: file)
        _draft = State(initialValue: file.content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if file.editable {
                TextEditor(text: $draft).font(.body.monospaced()).disabled(busy)
            } else {
                ScrollView { Text(file.content).font(.body.monospaced()).textSelection(.enabled) }
            }
        }
        .padding(12)
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if file.editable {
                    Button("Save") { Task { await save() } }.disabled(busy || draft == file.content)
                }
            }
        }
    }

    private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await api.saveInstruction(file, content: draft)
            if let replacement = (updated.shared + updated.characters.map(\.instructions)).first(where: { $0.id == file.id }) {
                file = replacement
                draft = replacement.content
            }
            didSave(updated)
            notice = "Saved"
        } catch {
            self.notice = "Could not confirm the save. The draft is retained. Check the saved instructions before trying again."
        }
    }
}

/// Connects Gmail for reading. HUB reads with an app password and never
/// sends: drafts open in the user's own mail app.
@MainActor
struct HubMailSettingsView: View {
    let api: HubConversationAPI
    @State private var state: HubMailState?
    @State private var address = ""
    @State private var password = ""
    @State private var busy = false
    @State private var notice: String?
    @State private var confirmRemove: String?

    var body: some View {
        HubList {
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(.secondary)
                if state == nil { Button("Try again") { self.notice = nil; Task { await load() } } }
            }
            if let state {
                if !state.connected.isEmpty {
                    Section {
                        ForEach(state.connected, id: \.self) { account in
                            HStack {
                                Label(account, systemImage: "checkmark.circle.fill")
                                Spacer()
                                Button(role: .destructive) { confirmRemove = account } label: {
                                    Image(systemName: "minus.circle").frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                                .accessibilityLabel("Disconnect \(account)")
                            }
                        }
                    } header: {
                        Text("Connected")
                    } footer: {
                        Text("HUB can search and read these mailboxes. It never marks mail as read, moves or deletes it, and it cannot send: when it writes an email, you send it yourself from your mail app. Only the Smart model can read mail; helpers, Fast and Unrestricted cannot.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Gmail address", text: $address)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("App password (16 letters)", text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("hub.mail.password")
                    Button(busy ? "Checking…" : state.connected.isEmpty ? "Connect" : "Add account") { Task { await connect() } }
                        .disabled(busy || address.isEmpty || password.filter { !$0.isWhitespace }.count != 16)
                } header: {
                    Text(state.connected.isEmpty ? "Connect Gmail" : "Add another Gmail account")
                } footer: {
                    Text("Create an app password at myaccount.google.com/apppasswords (it needs 2-Step Verification). HUB stores it only on your PC and uses it to read mail.").foregroundStyle(.secondary)
                }
                Section {
                    Link("Open Google app passwords", destination: URL(string: "https://myaccount.google.com/apppasswords")!)
                }
            } else if notice == nil {
                ProgressView()
            }
        }
        .navigationTitle("Email")
        .task { await load() }
        .alert("Disconnect \(confirmRemove ?? "Gmail")?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Disconnect", role: .destructive) { if let account = confirmRemove { Task { await remove(account) } } }
        } message: {
            Text("HUB forgets this app password. You can also revoke it in your Google account.")
        }
    }

    private func load() async {
        do { state = try await api.mail(); notice = nil }
        catch { notice = "Could not reach HUB. Check that it is online." }
    }

    private func connect() async {
        busy = true
        defer { busy = false }
        do {
            state = try await api.changeMail(["action": "save", "address": address.trimmingCharacters(in: .whitespaces), "password": password])
            password = ""
            address = ""
            notice = nil
        } catch {
            notice = "Gmail did not accept that. Check the address and the 16-letter app password, and that HUB is online."
        }
    }

    private func remove(_ account: String) async {
        do { state = try await api.changeMail(["action": "remove", "address": account]); notice = nil }
        catch { notice = "Could not disconnect. Try again." }
    }
}

/// Theme: everything about how HUB looks, changed in one place and shown live.
@MainActor
struct HubThemeSettingsView: View {
    let api: HubConversationAPI?
    let changed: (HubChatPreferences) -> Void
    @ObservedObject private var store = HubThemeStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var preferences: HubChatPreferences?
    @State private var busy = false
    @State private var error: String?

    private var choice: HubThemeChoice { store.choice }

    var body: some View {
        Form {
            Section { preview.listRowInsets(EdgeInsets()) } footer: { Text("Changes apply at once and are saved on this iPhone.").foregroundStyle(.secondary) }
            if let preferences {
                Section("Mode") {
                    Picker("Mode", selection: Binding(get: { preferences.appearance }, set: { update(.appearance($0)) })) {
                        Text("System").tag(HubChatPreferences.Appearance.system)
                        Text("Light").tag(HubChatPreferences.Appearance.light)
                        Text("Dark").tag(HubChatPreferences.Appearance.dark)
                    }
                    .pickerStyle(.segmented)
                    .disabled(busy || !preferences.writable)
                }
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                    ForEach(HubThemeChoice.Accent.allCases.filter { $0 != .custom }, id: \.self) { accent in
                        swatch(accent)
                    }
                }
                .padding(.vertical, 6)
                ColorPicker("Custom color", selection: Binding(get: {
                    Color(uiColor: HubThemeSettings.rgb(choice.customAccent))
                }, set: { color in
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
                    let hex = (UInt32(max(0, min(1, r)) * 255) << 16) | (UInt32(max(0, min(1, g)) * 255) << 8) | UInt32(max(0, min(1, b)) * 255)
                    store.update { $0.accent = .custom; $0.customAccent = hex }
                }), supportsOpacity: false)
            } header: { Text("Accent color") } footer: { Text("Buttons, links, your messages and highlights use this color.").foregroundStyle(.secondary) }
            Section {
                Picker("Background", selection: Binding(get: { choice.background }, set: { value in store.update { $0.background = value } })) {
                    Text("Plain").tag(HubThemeChoice.Background.plain)
                    Text("Tinted").tag(HubThemeChoice.Background.tinted)
                    Text("Glow").tag(HubThemeChoice.Background.glow)
                }
                .pickerStyle(.segmented)
                if choice.background != .plain {
                    HStack {
                        Text("Subtle").font(.caption).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { choice.strength }, set: { value in store.update { $0.strength = value } }), in: 0...1)
                        Text("Strong").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Background") }
            Section {
                Picker("Chat background", selection: Binding(get: { choice.chatTone }, set: { value in store.update { $0.chatTone = value } })) {
                    Text("Soft").tag(HubThemeChoice.ChatTone.soft)
                    Text("Same as app").tag(HubThemeChoice.ChatTone.app)
                    Text("Paper").tag(HubThemeChoice.ChatTone.paper)
                }
                Picker("Your messages", selection: Binding(get: { choice.bubble }, set: { value in store.update { $0.bubble = value } })) {
                    Text("Accent").tag(HubThemeChoice.Bubble.accent)
                    Text("Neutral").tag(HubThemeChoice.Bubble.neutral)
                }
                if let preferences {
                    Stepper("Text size · \(preferences.fontSize)", value: Binding(get: { preferences.fontSize }, set: { update(.fontSize($0)) }), in: 12...17)
                        .disabled(busy || !preferences.writable)
                }
            } header: { Text("Chats") }
            Section("Font") {
                Picker("Font", selection: Binding(get: { choice.font }, set: { value in store.update { $0.font = value } })) {
                    Text("Default").tag(HubThemeChoice.FontStyle.standard)
                    Text("Rounded").tag(HubThemeChoice.FontStyle.rounded)
                    Text("Serif").tag(HubThemeChoice.FontStyle.serif)
                }
                .pickerStyle(.segmented)
            }
            if let error { Section { Text(error).font(.footnote).foregroundStyle(.secondary) } }
            Section {
                Button("Reset to Default", role: .destructive) { store.reset() }
                    .disabled(choice == HubThemeChoice())
            }
        }
        .navigationTitle("Theme")
        .task { await load() }
    }

    /// A small Home and chat drawn with the current choices.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(HubWorkspacePalette.accent).frame(width: 30, height: 30)
                    .overlay(Image(systemName: "sparkles").font(.caption.weight(.bold)).foregroundStyle(HubWorkspacePalette.onAccent))
                VStack(alignment: .leading, spacing: 1) {
                    Text("HUB").font(.headline)
                    Text("Good evening").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("New Note").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(HubWorkspacePalette.accent.opacity(0.14), in: Capsule()).foregroundStyle(HubWorkspacePalette.accent)
            }
            VStack(spacing: 8) {
                HStack {
                    Spacer(minLength: 40)
                    Text("Can you plan my week?").font(.subheadline).padding(10)
                        .background(HubChatPalette.userBubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack {
                    Text("Sure. Monday is free in the morning, so the noodle stand visit fits there.").font(.subheadline)
                        .foregroundStyle(HubChatPalette.text)
                    Spacer(minLength: 30)
                }
            }
            .padding(12)
            .background(HubChatPalette.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(14)
        .background(HubBackdrop())
        .clipShape(RoundedRectangle(cornerRadius: 0))
        .hubThemeFont(choice.font)
        .id(choice)
    }

    private func swatch(_ accent: HubThemeChoice.Accent) -> some View {
        let shades = HubThemeChoice.shades(accent, custom: choice.customAccent)
        let color = Color(uiColor: HubThemeSettings.rgb(colorScheme == .dark ? shades.dark : shades.light))
        return Button { store.update { $0.accent = accent } } label: {
            Circle().fill(color).frame(width: 36, height: 36)
                .overlay { if choice.accent == accent { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) } }
                .overlay(Circle().strokeBorder(Color.primary.opacity(choice.accent == accent ? 0.5 : 0.1), lineWidth: 2).padding(-4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accent.rawValue.capitalized)
    }

    private func load() async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do { let value = try await api.chatPreferences(); preferences = value; changed(value); error = nil }
        catch { if !Task.isCancelled { self.error = "Mode and text size need HUB to be connected." } }
    }

    private func update(_ change: HubChatPreferences.Change) {
        guard let api, !busy, let preferences, preferences.writable else { return }
        busy = true
        Task {
            defer { busy = false }
            do { let value = try await api.updateChatPreferences(change, from: preferences); self.preferences = value; changed(value); error = nil }
            catch { self.error = "Could not save this on HUB. Try again." }
        }
    }
}


/// Settings → Assistant: the assistant's own name. HUB stays the name of the
/// app and the PC system; the assistant answers to this name everywhere.
struct HubAssistantNameView: View {
    let api: HubConversationAPI
    @AppStorage(HubAssistantName.key) private var storedName = "HUB"
    @State private var settings: HubCharacterSettings?
    @State private var draft = ""
    @State private var saving = false
    @State private var message: String?
    @State private var failed = false

    private var currentName: String? {
        guard let settings else { return nil }
        return settings.characters.first { $0.id == settings.mainId }?.name
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HubForm {
            Section {
                TextField("Name", text: $draft)
                    .textInputAutocapitalization(.words)
                    .disableAutocorrection(true)
                    .submitLabel(.done)
                    .onSubmit { Task { await save() } }
                    .accessibilityIdentifier("hub.settings.assistant.name")
            } header: { Text("Name") } footer: {
                Text("Your assistant introduces itself with this name in chats, voice and Telegram. HUB remains the name of the app and the PC system.").foregroundStyle(.secondary)
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView() } else { Text("Save name") }
                }
                .disabled(saving || settings == nil || trimmed.isEmpty || trimmed.count > 60 || trimmed == currentName)
            }
            if let message { Section { Text(message).font(.footnote).foregroundStyle(failed ? .red : .secondary) } }
        }
        .navigationTitle("Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            let value = try await api.characterSettings()
            settings = value
            if let name = value.characters.first(where: { $0.id == value.mainId })?.name {
                if draft.isEmpty { draft = name }
                storedName = name
            }
            failed = false
        } catch {
            failed = true
            message = "Could not load the assistant's name. Check that HUB is online."
        }
    }

    private func save() async {
        guard let settings, !saving, !trimmed.isEmpty, trimmed != currentName else { return }
        saving = true
        defer { saving = false }
        do {
            let value = try await api.renameAssistant(trimmed, revision: settings.revision)
            self.settings = value
            storedName = trimmed
            failed = false
            message = "Saved. New chats and replies use \(trimmed)."
        } catch {
            failed = true
            message = "Could not save the name. Another screen may have changed the settings; go back and open this page again."
        }
    }
}