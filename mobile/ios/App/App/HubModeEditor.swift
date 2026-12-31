import SwiftUI
import HubNative

/// One mode: its name and symbol, the model that answers, how hard it thinks
/// and the instructions it gets on top of the assistant's own.
@MainActor
struct HubModeEditor: View {
    let api: HubConversationAPI
    let settings: HubCharacterSettings
    /// Nil while a new one is made.
    let mode: HubMode?
    let didChange: (HubCharacterSettings) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var icon: String
    @State private var unrestricted: Bool
    @State private var instructions: String
    @State private var models: HubModelCatalog?
    @State private var selectedModel: String
    @State private var effort: String
    @State private var longest: String
    @State private var temperature: String
    @State private var second: String
    @State private var busy = false
    @State private var deleting = false
    @State private var notice: String?
    private let saved: HubCharacterSettings.Character.Route?

    init(api: HubConversationAPI, settings: HubCharacterSettings, mode: HubMode?, didChange: @escaping (HubCharacterSettings) -> Void) {
        self.api = api
        self.settings = settings
        self.mode = mode
        self.didChange = didChange
        // A new mode starts with the model of the first one.
        let character = settings.characters.first { $0.id == (mode?.id ?? settings.mainId) }
        let route = character?.route
        saved = route
        _title = State(initialValue: mode?.title ?? "")
        _icon = State(initialValue: mode?.icon ?? "lightbulb")
        _unrestricted = State(initialValue: mode?.unrestricted ?? false)
        _instructions = State(initialValue: mode == nil ? "" : character?.instructions ?? "")
        _selectedModel = State(initialValue: route.map { $0.provider + "/" + $0.model } ?? "")
        _effort = State(initialValue: route?.reasoningEffort ?? "")
        _longest = State(initialValue: route?.maxTokens.map { String($0) } ?? "")
        _temperature = State(initialValue: route?.temperature.map { String($0) } ?? "")
        _second = State(initialValue: mode?.fallback.map { $0.provider + "/" + $0.model } ?? "")
    }

    private var isMain: Bool { mode?.id == settings.mainId }

    var body: some View {
        HubForm {
            if let notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
            Section {
                TextField("Name, for example Study", text: $title, prompt: Text.hint("Name, for example Study"))
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("hub.mode.name")
                symbols
            } footer: {
                if isMain { Text("This mode also runs reminders, scheduled tasks and check-ins, so it can't be deleted.").foregroundStyle(.secondary) }
            }
            Section { modelRows }
            if settings.fallbacks == true, let models { HubModeFallbackSection(catalog: models, first: selectedModel, second: $second) }
            if let selected = models?.models.first(where: { $0.id == selectedModel }) { reply(selected) }
            Section {
                TextEditor(text: $instructions).frame(minHeight: 140)
                    .hubWritingArea("How should it answer in this mode?", empty: instructions.isEmpty)
                    .accessibilityLabel("Instructions")
                    .accessibilityIdentifier("hub.mode.instructions")
            } header: { Text("Instructions") } footer: { Text(hint).foregroundStyle(.secondary) }
            if !isMain {
                Section {
                    Toggle("Unrestricted model", isOn: $unrestricted).accessibilityIdentifier("hub.mode.unrestricted")
                } footer: {
                    Text("For a model without the usual refusals. When another mode refuses, you can ask again in this one. It can't read your mail.")
                        .foregroundStyle(.secondary)
                }
            }
            if let mode {
                Section {
                    NavigationLink("What the model is told", destination: HubCharacterRequestView(api: api, characterID: mode.id))
                        .accessibilityIdentifier("hub.mode.told")
                    if !isMain {
                        Button("Delete mode", role: .destructive) { deleting = true }.foregroundColor(.red).accessibilityIdentifier("hub.mode.delete")
                    }
                }
            }
        }
        .disabled(busy)
        .navigationTitle(mode?.title ?? String(localized: "New mode"))
        .onChange(of: title) { _ in notice = nil }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(busy || selectedModel.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Delete this mode?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete mode", role: .destructive) { Task { await delete() } }
        } message: {
            Text("Its chats stay and go on in the mode for new chats. Its instructions are deleted.")
        }
        .task {
            if models == nil { models = await api.savedInBackground(.models) }
            if let value = try? await api.modelCatalog() { models = value }
            else if models == nil { notice = String(localized: "The models could not load. Check that HUB is online and open this page again.") }
        }
    }

    private var hint: String {
        if isMain { return String(localized: "These count in every mode. HUB adds its own identity, tone and your profile by itself.") }
        if unrestricted { return String(localized: "What this model needs, such as an uncensored model's own prompt. The assistant keeps its name and memory.") }
        return String(localized: "Only for this mode, for example: explain things step by step and quiz me at the end.")
    }

    private var symbols: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
            ForEach(HubMode.icons, id: \.self) { name in
                Button { icon = name } label: {
                    Image(systemName: name).font(.body)
                        .foregroundStyle(name == icon ? HubWorkspacePalette.accent : HubWorkspacePalette.muted)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(HubWorkspacePalette.accent.opacity(name == icon ? 0.16 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Symbol \(name)")
                .accessibilityAddTraits(name == icon ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var modelRows: some View {
        if let models {
            NavigationLink { HubCatalogModelPicker(catalog: models, selection: $selectedModel) } label: {
                let current = models.models.first { $0.id == selectedModel }
                HStack {
                    Text("Model")
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(current?.name ?? (selectedModel.isEmpty ? "Choose" : selectedModel)).lineLimit(1)
                        if let current {
                            Text(models.providers.first { $0.id == current.provider }?.name ?? current.provider)
                                .font(.caption).lineLimit(1)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("hub.slot.model")
            .onChange(of: selectedModel) { value in
                // Going back to the saved model brings its own choices back.
                let route = saved.flatMap { $0.provider + "/" + $0.model == value ? $0 : nil }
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
                Text(saved?.model ?? String(localized: "Loading…")).foregroundStyle(.secondary)
            }
        }
    }

    private func reply(_ model: HubModelCatalog.Model) -> some View {
        let creative = model.editableParameters?.contains("temperature") == true || !temperature.isEmpty
        return Section {
            HStack {
                Text("Longest reply")
                Spacer(minLength: 12)
                TextField("No limit", text: $longest, prompt: Text.hint("No limit"))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Longest reply")
                    .accessibilityIdentifier("hub.slot.longestReply")
            }
            if creative {
                HStack {
                    Text("Creativity")
                    Spacer(minLength: 12)
                    TextField("Model default", text: $temperature, prompt: Text.hint("Model default"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Creativity")
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("The longest reply is counted in tokens; 1000 is about 750 words.")
                if creative { Text("Creativity goes from 0, exact, to 2, free.") }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func save() async {
        guard !busy else { return }
        guard HubMode.canName(title, id: mode?.id, in: settings.shownModes) else {
            notice = String(localized: "Choose another name: up to 40 letters, and not one of your other modes.")
            return
        }
        guard let model = models?.models.first(where: { $0.id == selectedModel }) else {
            notice = String(localized: "Choose a model first.")
            return
        }
        guard instructions.utf16.count <= 12_000 else {
            notice = String(localized: "The instructions are too long.")
            return
        }
        guard let route = model.route(effort: effort, longestReply: longest, temperature: temperature) else {
            notice = String(localized: "The longest reply goes from 1 to \(model.outputLimit) tokens, creativity from 0 to 2.")
            return
        }
        await send {
            try await api.saveMode(id: mode?.id, title: title, icon: icon, unrestricted: unrestricted, route: route,
                                   fallback: fallback(in: models), instructions: instructions)
        }
    }

    /// The saved one keeps its own settings; a model that is gone from the list too.
    private func fallback(in catalog: HubModelCatalog?) -> HubModeFallback {
        guard settings.fallbacks == true else { return .unsaid }
        guard !second.isEmpty, second != selectedModel else { return .none }
        if let old = mode?.fallback, old.provider + "/" + old.model == second { return .model(old) }
        guard let model = catalog?.models.first(where: { $0.id == second }) else { return .unsaid }
        return .model(.init(provider: model.provider, model: model.modelID))
    }

    private func delete() async {
        guard let mode else { return }
        await send { try await api.changeModes(.delete(mode.id)) }
    }

    private func send(_ change: () async throws -> HubCharacterSettings) async {
        busy = true
        defer { busy = false }
        do {
            didChange(try await change())
            dismiss()
        } catch let failure as HubModeFailure {
            notice = failure.message
        } catch {
            notice = String(localized: "The PC did not answer, so this may not be saved. Check the connection and try again.")
        }
    }
}
