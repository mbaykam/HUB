import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

@MainActor
struct HubChatCommandsView: View {
    let api: HubConversationAPI
    let sessionID: String
    let useSkill: (String) -> Void
    let select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var commands: [HubChatCommand]?
    @State private var skills: [HubChatSkill]?
    @State private var hubSkills: [HubKnowledgeSkillCatalog.Skill]?
    @State private var tools: [HubCharacterSettings.Tool]?
    @State private var query = ""
    @State private var loading = true
    @State private var attempt = 0

    var body: some View {
        NavigationView {
            HubList {
                if loading { ProgressView().accessibilityLabel("Loading commands and skills") }
                if let commands {
                    Section("Commands") {
                        let matching = commands.filter { matches($0.name, description: $0.description) }
                        if matching.isEmpty { Text("No matching commands").foregroundStyle(.secondary) }
                        ForEach(matching) { command in
                            option(command.name, description: command.description, hint: command.input?.hint)
                        }
                    }
                } else if !loading {
                    Text("Commands could not be loaded.").foregroundStyle(.secondary)
                }
                if let skills {
                    let names = Set(commands?.map(\.name) ?? [])
                    Section("Skills") {
                        let matching = skills.filter { !names.contains($0.name) && matches($0.name, description: $0.description) }
                        if matching.isEmpty { Text(skills.isEmpty ? "No slash skills" : "No matching skills").foregroundStyle(.secondary) }
                        ForEach(matching) { skill in option(skill.name, description: skill.description, hint: nil) }
                    }
                } else if !loading {
                    Text("Skills could not be loaded.").foregroundStyle(.secondary)
                }
                if let hubSkills {
                    Section {
                        let matching = hubSkills.filter { matches($0.name + " " + $0.title, description: $0.description) }
                        if matching.isEmpty { Text(hubSkills.isEmpty ? "No saved skills yet" : "No matching skills").foregroundStyle(.secondary) }
                        ForEach(matching) { skill in
                            Button {
                                useSkill(skill.title.isEmpty ? skill.name : skill.title)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(skill.title.isEmpty ? skill.name : skill.title).font(.body)
                                    Text(skill.description).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("hub.chat.commands.hubSkill")
                        }
                    } header: {
                        Text("HUB skills")
                    } footer: {
                        Text("Skills HUB saved or learned. Tap one to ask \(HubAssistantName.current) to use it.").foregroundStyle(.secondary)
                    }
                } else if !loading {
                    Text("HUB skills could not be loaded.").foregroundStyle(.secondary)
                }
                if let tools, !tools.isEmpty {
                    Section {
                        let matching = tools.filter { matches($0.name, description: $0.description) }
                        if matching.isEmpty { Text("No matching abilities").foregroundStyle(.secondary) }
                        ForEach(matching) { tool in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(HubLiveSteps.describe(tool: tool.name)).font(.body)
                                Text(tool.description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            .accessibilityIdentifier("hub.chat.commands.ability")
                        }
                    } header: {
                        Text("What HUB can do")
                    } footer: {
                        Text("\(HubAssistantName.current) uses these by itself when a task needs them.").foregroundStyle(.secondary)
                    }
                }
                if !loading && (commands == nil || skills == nil || hubSkills == nil) {
                    Button("Retry") { attempt += 1 }
                }
            }
            .hubSearchBar("Find a command or skill", text: $query)
            .navigationTitle("Commands & skills")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
        .task(id: attempt) {
            loading = true
            async let commandCatalog = try? api.chatCommands(sessionID: sessionID)
            async let skillCatalog = try? api.chatSkills(sessionID: sessionID)
            async let hubCatalog = try? api.knowledgeSkills()
            async let settingsCatalog = try? api.characterSettings()
            let (commands, skills, hubSkills, settings) = await (commandCatalog, skillCatalog, hubCatalog, settingsCatalog)
            guard !Task.isCancelled else { return }
            self.commands = commands
            self.skills = skills
            self.hubSkills = hubSkills?.skills.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            self.tools = settings?.tools?.sorted {
                HubLiveSteps.describe(tool: $0.name).localizedCaseInsensitiveCompare(HubLiveSteps.describe(tool: $1.name)) == .orderedAscending
            }
            loading = false
        }
    }

    private func matches(_ name: String, description: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || ("/" + name).localizedCaseInsensitiveContains(term) ||
            description.localizedCaseInsensitiveContains(term)
    }

    private func option(_ name: String, description: String, hint: String?) -> some View {
        Button {
            select(name)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("/" + name).font(.body.monospaced())
                Text(description).font(.caption).foregroundStyle(.secondary)
                if let hint, !hint.isEmpty { Text(hint).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

@MainActor
struct HubChatModelPicker: View {
    let api: HubConversationAPI
    let sessionID: String
    let current: HubChatModelSelection?
    let onSelect: (HubChatModelSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: HubChatModels?
    @State private var query = ""
    @State private var model: HubChatModels.Provider.Model?
    @State private var provider: String?
    @State private var effort = ""
    @State private var attempt = 0
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationView {
            Group {
                if let model, let provider { options(model, provider: provider) }
                else { catalogue }
            }
            .navigationTitle(model == nil ? "Model & reasoning" : "Model options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model == nil ? "Close" : "Models") {
                        if model == nil { dismiss() }
                        else { model = nil; provider = nil; error = nil }
                    }
                    .disabled(saving)
                }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(saving)
        .task(id: attempt) {
            loading = true
            error = nil
            defer { loading = false }
            do {
                let value = try await api.chatModels()
                if !Task.isCancelled { catalog = value }
            } catch {
                if !Task.isCancelled { self.error = "Could not load the available models." }
            }
            // HUB's own catalogue adds context size, prices and inputs; the
            // picker still works without it.
            if let extra = try? await api.modelCatalog(), !Task.isCancelled {
                details = Dictionary(extra.models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
        }
    }

    @State private var details: [String: HubModelCatalog.Model] = [:]

    /// What the picker knows about one model, from both catalogues.
    private struct Spec {
        var contextWindow: Int?
        var maxTokens: Int?
        var images: Bool?
        var reasoning: Bool
        var pricing: HubModelCatalog.Model.Pricing?
        var favorite: Bool
    }

    private func spec(_ choice: HubChatModels.Provider.Model, provider: String) -> Spec {
        let extra = details[provider + "/" + choice.id]
        return Spec(contextWindow: extra?.contextWindow ?? choice.contextWindow,
                    maxTokens: choice.defaultMaxTokens ?? extra?.maxTokens,
                    images: extra.map { $0.input.contains("image") } ?? choice.inputModalities.map { $0.contains("image") },
                    reasoning: choice.canReason || extra?.reasoning == true,
                    pricing: extra?.pricing,
                    favorite: extra?.favorite == true)
    }

    private static func price(_ value: Double) -> String {
        value == 0 ? "free" : value < 0.1 ? String(format: "$%.3f", value) : String(format: "$%.2f", value)
    }

    private enum ModelFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case reasoning = "Reasoning"
        case images = "Sees images"
        case longContext = "Long context"
        var id: Self { self }

        func includes(_ spec: Spec) -> Bool {
            switch self {
            case .all: return true
            case .reasoning: return spec.reasoning
            case .images: return spec.images == true
            case .longContext: return (spec.contextWindow ?? 0) >= 200_000
            }
        }
    }

    @State private var filter = ModelFilter.all

    private var catalogue: some View {
        HubList {
            if loading { ProgressView().accessibilityLabel("Loading models") }
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { attempt += 1 }
            }
            if let catalog {
                let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if let current, let now = lookup(current, in: catalog) {
                    Section("In this chat") {
                        modelRow(now.model, provider: now.provider, catalog: catalog, showProvider: true)
                    }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ModelFilter.allCases) { option in
                                Button { filter = option } label: {
                                    Text(option.rawValue)
                                        .font(.caption.weight(filter == option ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 32)
                                        .background(filter == option ? HubWorkspacePalette.accent.opacity(0.2) : HubWorkspacePalette.border.opacity(0.06),
                                                    in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(filter == option ? .isSelected : [])
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
                let groups = catalog.groups.compactMap { group -> FilteredGroup? in
                    let models = group.models.filter { filter.includes(spec($0, provider: group.id)) && (search.isEmpty ||
                        "\($0.name) \($0.id) \(group.name) \($0.description ?? "")".localizedCaseInsensitiveContains(search)) }
                    return models.isEmpty ? nil : FilteredGroup(id: group.id, name: group.name, models: models)
                }
                if groups.isEmpty {
                    Text(search.isEmpty && filter == .all ? "No configured models" : "No matching models").foregroundStyle(.secondary)
                }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.models) { choice in
                            modelRow(choice, provider: group.id, catalog: catalog, showProvider: false)
                        }
                    } header: {
                        Text("\(group.name) · \(group.models.count)")
                    }
                }
                if !catalog.failures.isEmpty {
                    Text("Unavailable providers · \(catalog.failures.map(\.name).joined(separator: ", "))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .hubSearchBar("Find a model", text: $query)
    }

    private func lookup(_ selection: HubChatModelSelection, in catalog: HubChatModels) -> (model: HubChatModels.Provider.Model, provider: String)? {
        guard let group = catalog.groups.first(where: { $0.id == selection.provider }),
              let model = group.models.first(where: { $0.id == selection.model }) else { return nil }
        return (model, group.id)
    }

    private func modelRow(_ choice: HubChatModels.Provider.Model, provider: String, catalog: HubChatModels, showProvider: Bool) -> some View {
        let isCurrent = current?.provider == provider && current?.model == choice.id
        let isDefault = catalog.defaultSelection?.provider == provider && catalog.defaultSelection?.model == choice.id
        let info = spec(choice, provider: provider)
        return Button {
            model = choice
            self.provider = provider
            effort = isCurrent ? (current?.reasoningEffort ?? "") : ""
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(choice.name).font(.body.weight(isCurrent ? .semibold : .regular)).lineLimit(1)
                        if isDefault { badge("Default", tint: .green) }
                        if info.favorite { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink).accessibilityLabel("Favorite") }
                    }
                    if let description = choice.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 5) {
                        if let window = info.contextWindow { badge(HubChatModels.tokens(window) + " context") }
                        if info.reasoning { badge("Reasoning") }
                        if info.images == true { badge("Images") }
                        if let price = info.pricing { badge(Self.price(price.input) + " in", tint: .secondary) }
                        if showProvider { badge(catalog.groups.first(where: { $0.id == provider })?.name ?? provider) }
                    }
                }
                Spacer(minLength: 4)
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(HubWorkspacePalette.accent)
                        .accessibilityLabel("Current model")
                } else {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.model.\(provider).\(choice.id)")
    }

    private func badge(_ text: String, tint: Color = HubWorkspacePalette.accent) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
            .lineLimit(1)
    }

    private struct FilteredGroup: Identifiable {
        let id: String
        let name: String
        let models: [HubChatModels.Provider.Model]
    }

    private func options(_ choice: HubChatModels.Provider.Model, provider: String) -> some View {
        let providerName = catalog?.groups.first(where: { $0.id == provider })?.name ?? provider
        let info = spec(choice, provider: provider)
        return HubForm {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(choice.name).font(.title3.bold())
                    Text(providerName).font(.subheadline).foregroundStyle(.secondary)
                    if let description = choice.description { Text(description).font(.footnote).padding(.top, 2) }
                }
                .padding(.vertical, 4)
            }
            Section("Details") {
                detail("Model ID", choice.id, monospaced: true)
                detail("Context window", info.contextWindow.map { HubChatModels.tokens($0) + " tokens" } ?? "Not reported")
                if let output = info.maxTokens { detail("Longest reply", HubChatModels.tokens(output) + " tokens") }
                detail("Reads images", info.images.map { $0 ? "Yes" : "No" } ?? "Not reported")
                detail("Reasoning", choice.canReason ? "\(choice.reasoning?.efforts.count ?? 0) levels" : (info.reasoning ? "Yes" : "No"))
                if let price = info.pricing {
                    detail("Price per 1M tokens", Self.price(price.input) + " in · " + Self.price(price.output) + " out")
                }
            }
            if let efforts = choice.reasoning?.efforts, !efforts.isEmpty {
                Section {
                    effortRow(id: "", name: "Provider default",
                              description: choice.reasoning?.defaultEffort.map { "Uses \($0)" } ?? "Let the provider decide")
                    if !effort.isEmpty && !efforts.contains(where: { $0.id == effort }) {
                        effortRow(id: effort, name: effort, description: nil)
                    }
                    ForEach(efforts) { level in effortRow(id: level.id, name: level.name, description: level.description) }
                } header: {
                    Text("Reasoning effort")
                } footer: {
                    Text("More effort thinks longer and costs more tokens; lower effort answers faster.").foregroundStyle(.secondary)
                }
            }
            Section {
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                Button {
                    Task { await select(choice, provider: provider) }
                } label: {
                    HStack {
                        Spacer()
                        if saving { ProgressView() } else { Text("Use in this chat").fontWeight(.semibold) }
                        Spacer()
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("hub.model.use")
            }
        }
        .disabled(saving)
    }

    private func detail(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .footnote.monospaced() : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func effortRow(id: String, name: String, description: String?) -> some View {
        Button { effort = id } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if effort == id { Image(systemName: "checkmark").foregroundStyle(HubWorkspacePalette.accent) }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(effort == id ? .isSelected : [])
    }

    private func select(_ choice: HubChatModels.Provider.Model, provider: String) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let selected = try await api.selectChatModel(sessionID: sessionID, provider: provider, model: choice.id,
                effort: choice.reasoning?.efforts.isEmpty == false ? effort : nil)
            onSelect(selected)
            dismiss()
        } catch {
            self.error = "Could not confirm the selection. Reopen the chat to check its model."
        }
    }
}

@MainActor
struct HubChatCharacterView: View {
    let sessionID: String
    let api: HubConversationAPI
    var stillAvailable: () -> Bool = { true }
    let selected: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picker: HubChatCharacterPicker?
    @State private var attempt = 0
    @State private var changing = false
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose who answers").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.disabled(changing)
            }
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { attempt += 1 }
            }
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if let picker {
                if !picker.canSelect {
                    Text("This chat already has one.").font(.footnote).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(picker.characters) { option in
                            Button { Task { await select(option, revision: picker.revision) } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(option.name).font(.headline)
                                        Text(option.model.map { "\(option.role) · \($0)" } ?? "Model not configured")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if option.id == picker.selectedId { Image(systemName: "checkmark") }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(changing || error != nil || !picker.canSelect || option.model == nil || option.id == picker.selectedId)
                        }
                    }
                }
            } else if error == nil {
                ProgressView().accessibilityLabel("Loading characters")
            }
        }
        .task(id: attempt) { await load() }
        .interactiveDismissDisabled(changing)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .hubBackdrop()
    }

    private func load() async {
        error = nil
        guard stillAvailable() else { error = "The voice conversation has ended."; return }
        do {
            let value = try await api.chatCharacters(sessionID: sessionID)
            guard !Task.isCancelled else { return }
            picker = value
            if value.pending, notice == nil { notice = "Selection applies to the next reply." }
        } catch {
            if !Task.isCancelled { self.error = "Could not load characters." }
        }
    }

    private func select(_ option: HubChatCharacterPicker.Character, revision: Int) async {
        guard !changing else { return }
        guard stillAvailable() else { error = "The voice conversation has ended."; return }
        changing = true
        defer { changing = false }
        do {
            let pending = try await api.selectChatCharacter(sessionID: sessionID, id: option.id, revision: revision)
            notice = pending ? "\(option.name) will reply next." : "Now speaking with \(option.name)."
            selected(option.name)
            await load()
        } catch {
            self.error = "Could not confirm the switch. Reload to check the selected character."
        }
    }
}
