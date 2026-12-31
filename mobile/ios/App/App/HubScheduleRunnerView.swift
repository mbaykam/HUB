import SwiftUI
import HubNative

/// What a task runs on: the quick model HUB picks, one of the user's modes
/// with everything that belongs to it, or one model.
@MainActor
struct HubScheduleRunnerView: View {
    let id: String
    @ObservedObject private var model = HubScheduleModel.shared
    @State private var settings: HubCharacterSettings?
    @State private var catalog: HubModelCatalog?

    private var job: HubSchedule.Job? { model.value?.jobs.first { $0.id == id } }

    var body: some View {
        HubList {
            if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
            Section {
                choice(String(localized: "Automatic"), detail: String(localized: "A quick model your plans already cover. Best for watches and simple checks"), icon: "sparkles",
                       chosen: job?.runner?.kind == "automatic") { ["kind": "automatic"] }
                    .accessibilityIdentifier("hub.schedule.runner.automatic")
            }
            Section {
                if let settings {
                    ForEach(settings.shownModes) { mode in
                        choice(mode.title, detail: detail(mode, in: settings), icon: mode.icon,
                               chosen: job?.runner?.kind == "mode" && job?.runner?.modeId == mode.id) { ["kind": "mode", "modeId": mode.id] }
                            .accessibilityIdentifier("hub.schedule.runner.\(mode.title)")
                    }
                } else { ProgressView().accessibilityLabel("Loading modes") }
            } header: { Text("Your modes") } footer: {
                Text("Its model, its instructions and its fallback model count here too.").foregroundStyle(.secondary)
            }
            Section {
                if let catalog {
                    NavigationLink {
                        HubCatalogModelPicker(catalog: catalog, selection: Binding(get: { single ?? "" }, set: { pick($0, in: catalog) }), emptyLabel: "Automatic")
                    } label: {
                        row(String(localized: "One model"), detail: single.map { id in catalog.models.first { $0.id == id }?.name ?? id } ?? String(localized: "Always the same one"),
                            icon: "cpu", chosen: single != nil)
                    }
                    .accessibilityIdentifier("hub.schedule.runner.model")
                }
            }
        }
        .disabled(model.busy)
        .navigationTitle("Runs on")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// The model it always runs on, as in the catalogue.
    private var single: String? {
        guard job?.runner?.kind == "model", let route = job?.runner?.route else { return nil }
        return route.provider + "/" + route.model
    }

    private func detail(_ mode: HubMode, in settings: HubCharacterSettings) -> String {
        guard let route = settings.characters.first(where: { $0.id == mode.id })?.route else { return String(localized: "No model chosen") }
        func name(_ route: HubCharacterSettings.Character.Route) -> String {
            catalog?.models.first { $0.id == route.provider + "/" + route.model }?.name ?? route.model
        }
        return mode.fallback.map { String(localized: "\(name(route)), then \(name($0))") } ?? name(route)
    }

    private func choice(_ title: String, detail: String, icon: String, chosen: Bool, runner: @escaping () -> [String: Any]) -> some View {
        Button { if !chosen { Task { await model.set(id, ["runner": runner()]) } } } label: { row(title, detail: detail, icon: icon, chosen: chosen) }
            .buttonStyle(.hub)
    }

    private func row(_ title: String, detail: String, icon: String, chosen: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(HubWorkspacePalette.icon).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary).lineLimit(1)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if chosen { Image(systemName: "checkmark").foregroundStyle(HubWorkspacePalette.accent).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func pick(_ choice: String, in catalog: HubModelCatalog) {
        guard choice != single ?? "" else { return }
        guard let picked = catalog.models.first(where: { $0.id == choice }) else {
            Task { await model.set(id, ["runner": ["kind": "automatic"]]) }
            return
        }
        Task { await model.set(id, ["runner": ["kind": "model", "route": ["provider": picked.provider, "model": picked.modelID]]]) }
    }

    private func load() async {
        guard let api = model.api else { return }
        if settings == nil { settings = api.saved(.assistant) }
        if catalog == nil { catalog = await api.savedInBackground(.models) }
        if let value = try? await api.characterSettings() { settings = value }
        if let value = try? await api.modelCatalog() { catalog = value }
    }
}
