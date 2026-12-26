import SwiftUI
import HubNative

/// The user's modes: make them, name them, put them in order, and choose which
/// one new chats and calls use. Every chat picks from this list.
@MainActor
struct HubModesView: View {
    let api: HubConversationAPI
    @State private var settings: HubCharacterSettings?
    @State private var modes: [HubMode] = []
    @State private var names: [String: String] = [:]
    @State private var failed = false
    @State private var busy = false
    @State private var notice: String?
    @State private var attempt = 0

    var body: some View {
        HubList {
            if let settings {
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                if settings.modes == nil {
                    Text("To change modes, HUB on your PC needs 1.10.62 or newer.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(modes) { row($0, in: settings) }
                        .onMove { from, to in
                            modes.move(fromOffsets: from, toOffset: to)
                            change(.order(modes.map(\.id)))
                        }
                    if settings.modes != nil {
                        NavigationLink { editor(nil, in: settings) } label: {
                            Label("New mode", systemImage: "plus").foregroundStyle(HubWorkspacePalette.accent)
                        }
                        .accessibilityIdentifier("hub.modes.new")
                    }
                } footer: {
                    Text("A mode is a model with its own instructions. Choose one at the top of any chat. The assistant, its name and its memory stay the same.")
                        .foregroundStyle(.secondary)
                }
                if settings.modes != nil, modes.count > 1 { used(in: settings) }
            } else if failed {
                HubActionButton("Retry loading modes") { failed = false; attempt += 1 }
            } else {
                ProgressView().accessibilityLabel("Loading modes")
            }
        }
        .disabled(busy)
        .navigationTitle("Modes")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if settings?.modes != nil, modes.count > 1 { EditButton() }
            }
        }
        .task(id: attempt) { await load() }
        .refreshable { await load() }
    }

    private func row(_ mode: HubMode, in settings: HubCharacterSettings) -> some View {
        NavigationLink { editor(mode, in: settings) } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title).lineLimit(1)
                    Text(model(of: mode, in: settings)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            } icon: {
                Image(systemName: mode.icon).foregroundStyle(mode.unrestricted ? HubTint.warm : HubWorkspacePalette.icon)
            }
        }
        .disabled(settings.modes == nil)
        .accessibilityIdentifier("hub.modes.row.\(mode.title)")
    }

    private func used(in settings: HubCharacterSettings) -> some View {
        Section {
            Picker("New chats", selection: Binding(get: { settings.defaultId ?? settings.mainId }, set: { change(.newChats($0)) })) {
                ForEach(modes) { Text($0.title).tag($0.id) }
            }
            .accessibilityIdentifier("hub.modes.newChats")
            Picker("Calls", selection: Binding(get: { settings.voiceId }, set: { change(.calls($0)) })) {
                ForEach(modes) { Text($0.title).tag($0.id) }
            }
            .accessibilityIdentifier("hub.modes.calls")
        } header: { Text("Used for") } footer: {
            Text("New chats also means every chat where you never picked a mode. For calls, choose a mode with a quick model.")
                .foregroundStyle(.secondary)
        }
    }

    private func editor(_ mode: HubMode?, in settings: HubCharacterSettings) -> some View {
        HubModeEditor(api: api, settings: settings, mode: mode) { show($0) }
    }

    private func model(of mode: HubMode, in settings: HubCharacterSettings) -> String {
        guard let route = settings.characters.first(where: { $0.id == mode.id })?.route else { return String(localized: "No model chosen") }
        return names[route.provider + "/" + route.model] ?? route.model
    }

    private func show(_ value: HubCharacterSettings) {
        settings = value
        modes = value.shownModes
        notice = nil
    }

    private func change(_ change: HubModeChange) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { show(try await api.changeModes(change)) } catch {
                if let settings { show(settings) }
                notice = String(localized: "That was not saved. Check that HUB is online and try again.")
            }
        }
    }

    private func load() async {
        if settings == nil, let kept: HubCharacterSettings = api.saved(.assistant) { show(kept) }
        if names.isEmpty, let catalog: HubModelCatalog = await api.savedInBackground(.models) { remember(catalog) }
        do {
            let value = try await api.characterSettings()
            if !Task.isCancelled { show(value); failed = false }
        } catch {
            if !Task.isCancelled { failed = settings == nil }
        }
        if names.isEmpty, let catalog = try? await api.modelCatalog() { remember(catalog) }
    }

    private func remember(_ catalog: HubModelCatalog) {
        names = Dictionary(catalog.models.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}
