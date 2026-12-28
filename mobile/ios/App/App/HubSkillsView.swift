import SwiftUI
import HubNative

/// What a chat lends to the Skills page: its message box and its commands.
struct HubSkillsChat {
    let sessionID: String
    /// Puts words in front of what is in the message box and goes back to the chat.
    let write: (String) -> Void
    let command: (String) -> Void
}

/// Every skill, by where it comes from, each with its switch. A tap opens it.
@MainActor
struct HubSkillsView: View {
    let api: HubConversationAPI
    var pushed = false
    var chat: HubSkillsChat?
    var changed: () async -> Void = {}
    @StateObject private var model: HubSkillsModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var opened: HubUsedSkill?
    @State private var adding = false

    init(api: HubConversationAPI, pushed: Bool = false, chat: HubSkillsChat? = nil, changed: @escaping () async -> Void = {}) {
        self.api = api
        self.pushed = pushed
        self.chat = chat
        self.changed = changed
        _model = StateObject(wrappedValue: HubSkillsModel(api: api))
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
                if let catalog = model.catalog { library(catalog) }
                else if model.failed {
                    Text("The skills could not load. Check that HUB is online.").foregroundStyle(.secondary)
                    HubActionButton("Try again") { Task { await model.load() } }
                } else { ProgressView().accessibilityLabel("Loading skills") }
            }
            .hubSearchBar("Find a skill", text: $query)
            .navigationTitle("Skills")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
            }
            .hubPage(item: $opened) { skill, _ in HubSkillPage(model: model, skill: skill, write: writer, changed: changed) }
            .hubPage(isPresented: $adding) { _ in HubSkillEditor(model: model, skill: nil, write: writer, changed: changed) }
            .refreshable { await model.load() }
        }
        .task { await model.load() }
    }

    private var writer: ((String) -> Void)? {
        guard let chat else { return nil }
        return { words in
            chat.write(words)
            dismiss()
        }
    }

    @ViewBuilder private func library(_ catalog: HubKnowledgeSkillCatalog) -> some View {
        let library = HubSkillLibrary(catalog, search: query)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        // A place for the user's own is always there, also before the first one.
        let own: HubSkillLibrary.Group = library.hasSwitches ? .yours : .saved
        ForEach(HubSkillLibrary.Group.allCases, id: \.self) { group in
            let skills = library.sections.first { $0.group == group }?.skills ?? []
            if !skills.isEmpty || group == own && !searching {
                Section {
                    ForEach(skills) { row($0, switches: library.hasSwitches) }
                    if group == own && !searching {
                        Button { adding = true } label: {
                            HubSkillLabel(icon: "plus", title: String(localized: "New skill"), line: nil)
                                .foregroundStyle(HubWorkspacePalette.accent)
                        }
                        .buttonStyle(.hub)
                        .accessibilityIdentifier("hub.skills.new")
                    }
                } header: { Text(Self.heading(group)) }
            }
        }
        if library.isEmpty && searching { Text("No skill with these words.").foregroundStyle(.secondary) }
        if let issues = catalog.issues, !issues.isEmpty, !searching {
            Section {
                ForEach(issues.indices, id: \.self) { Text(issues[$0].name) }
            } header: { Text("Cannot be read") } footer: {
                Text("Something in these files on your PC is damaged. They were left as they are.").foregroundStyle(.secondary)
            }
        }
        if !searching {
            Section {
                if let chat {
                    NavigationLink("Commands and abilities") {
                        HubChatCommandsView(api: api, sessionID: chat.sessionID) { name in
                            chat.command(name)
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("hub.skills.commands")
                }
            } footer: {
                if library.hasSwitches { Text("A skill that is off is not used and not deleted.").foregroundStyle(.secondary) }
                else { Text("To switch skills on and off, HUB on your PC needs its newest version.").foregroundStyle(.secondary) }
            }
        }
    }

    private func row(_ skill: HubKnowledgeSkillCatalog.Skill, switches: Bool) -> some View {
        let on = model.isOn(skill)
        return HStack(spacing: 12) {
            Button { opened = HubUsedSkill(name: skill.name, title: skill.shownTitle) } label: {
                HubSkillLabel(icon: Self.icon(skill), title: skill.shownTitle, line: skill.line)
                    .opacity(on ? 1 : 0.45)
            }
            .buttonStyle(.hub)
            .accessibilityHint("Opens this skill")
            .accessibilityIdentifier("hub.skills.open.\(skill.name)")
            if switches {
                Toggle(skill.shownTitle, isOn: Binding(get: { model.isOn(skill) }, set: { model.set(skill, on: $0) }))
                    .labelsHidden()
                    .accessibilityIdentifier("hub.skills.switch.\(skill.name)")
            }
        }
    }

    static func icon(_ skill: HubKnowledgeSkillCatalog.Skill) -> String {
        skill.icon ?? (skill.group == "learned" ? "lightbulb" : "doc.text")
    }

    private static func heading(_ group: HubSkillLibrary.Group) -> LocalizedStringKey {
        switch group {
        case .builtin: return "Comes with HUB"
        case .yours: return "Yours"
        case .learned: return "Learned by HUB"
        case .saved: return "Saved skills"
        }
    }
}

/// A symbol, the name and one line under it.
struct HubSkillLabel: View {
    let icon: String
    let title: String
    let line: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(line == nil ? HubWorkspacePalette.accent : HubWorkspacePalette.icon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).lineLimit(2)
                if let line { Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .hubLineStartsHere()
    }
}
