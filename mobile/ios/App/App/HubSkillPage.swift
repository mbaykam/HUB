import SwiftUI
import HubNative

/// One skill: what it gives, when it is used, something to try, and its switch.
@MainActor
struct HubSkillPage: View {
    @ObservedObject var model: HubSkillsModel
    let skill: HubUsedSkill
    /// Puts words in the message box of the chat this was opened from.
    var write: ((String) -> Void)?
    var changed: () async -> Void = {}
    @State private var full: HubKnowledgeSkillCatalog.Skill?
    @State private var failed = false
    @State private var editing = false
    @State private var asksReset = false
    @State private var attempt = 0

    private var shown: HubKnowledgeSkillCatalog.Skill? { model.skill(skill.name) ?? full }

    var body: some View {
        HubList {
            if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
            if let shown { content(shown) }
            else if failed {
                Text("This skill could not be opened. It may be gone, or HUB is offline.").foregroundStyle(.secondary)
                HubActionButton("Try again") { failed = false; attempt += 1 }
            } else { ProgressView().accessibilityLabel("Loading skill") }
        }
        .navigationTitle(shown?.shownTitle ?? skill.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { editing = true }.disabled(full == nil).accessibilityIdentifier("hub.skill.edit")
            }
        }
        .hubPage(isPresented: $editing) { _ in
            if let full { HubSkillEditor(model: model, skill: full, write: nil, changed: changed) }
        }
        .confirmationDialog("Bring back the skill as it came with HUB?", isPresented: $asksReset, titleVisibility: .visible) {
            Button("Bring it back") { Task { await reset() } }
        } message: { Text("Your version is no longer used. A copy of it stays on your PC.") }
        .task(id: "\(attempt) \(model.skill(skill.name)?.hash ?? "")") { await load() }
    }

    @ViewBuilder private func content(_ skill: HubKnowledgeSkillCatalog.Skill) -> some View {
        let on = model.isOn(skill)
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text(skill.line).fixedSize(horizontal: false, vertical: true)
                if let write {
                    Button {
                        if !on { model.set(skill, on: true) }
                        write("Use the \"\(skill.shownTitle)\" skill:")
                    } label: {
                        Text(on ? "Use in this chat" : "Switch on and use").frame(maxWidth: .infinity)
                    }
                    .hubGlassButton(prominent: true)
                    .accessibilityIdentifier("hub.skill.use")
                }
            }
            .padding(.vertical, 6)
        }
        if skill.enabled != nil {
            Section {
                Toggle("On", isOn: Binding(get: { model.isOn(skill) }, set: { model.set(skill, on: $0) }))
                    .accessibilityIdentifier("hub.skill.switch")
            } footer: {
                Text("While it is off, \(HubAssistantName.current) does not use it. Nothing is deleted.").foregroundStyle(.secondary)
            }
        }
        if let example = skill.example, !example.isEmpty {
            Section("Try it") {
                if let write {
                    Button {
                        if !on { model.set(skill, on: true) }
                        write(example)
                    } label: { quoted(example) }
                        .buttonStyle(.hub)
                        .accessibilityHint("Puts this in the message box")
                        .accessibilityIdentifier("hub.skill.example")
                } else { quoted(example) }
            }
        }
        if skill.whenUsed != skill.line {
            Section("When it is used") {
                Text(skill.whenUsed).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        Section {
            if let content = full?.content {
                NavigationLink("Instructions") { HubSkillInstructions(text: content) }
                    .accessibilityIdentifier("hub.skill.instructions")
            }
            if skill.original == false { HubActionButton("Bring back HUB's version") { asksReset = true } }
        } footer: {
            if skill.original == false { Text("You changed this skill.").foregroundStyle(.secondary) }
        }
    }

    private func quoted(_ example: String) -> some View {
        Text("\u{201C}\(example)\u{201D}").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }

    private func load() async {
        if model.catalog == nil { await model.load() }
        do {
            let value = try await model.api.knowledgeSkill(name: skill.name)
            if !Task.isCancelled { full = value; failed = false }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func reset() async {
        do {
            try await model.reset(skill.name)
            await changed()
        } catch { model.notice = String(localized: "HUB's version could not be brought back. Check that HUB is online and try again.") }
    }
}

/// The page the assistant reads before it works.
private struct HubSkillInstructions: View {
    let text: String

    var body: some View {
        ScrollView {
            HubMarkdownText(source: text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(16)
        }
        .hubBackdrop()
        .navigationTitle("Instructions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A skill opened from the mark in a chat, without the list around it.
@MainActor
struct HubSkillFromChat: View {
    let skill: HubUsedSkill
    let write: (String) -> Void
    var pushed = false
    @StateObject private var model: HubSkillsModel
    @Environment(\.dismiss) private var dismiss

    init(api: HubConversationAPI, skill: HubUsedSkill, pushed: Bool, write: @escaping (String) -> Void) {
        self.skill = skill
        self.write = write
        self.pushed = pushed
        _model = StateObject(wrappedValue: HubSkillsModel(api: api))
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubSkillPage(model: model, skill: skill, write: { words in
                write(words)
                dismiss()
            })
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } } }
        }
        .task { await model.load() }
    }
}
