import SwiftUI
import HubNative

/// Makes a skill by hand or changes one. Where there is a chat, HUB can also
/// write it from a description, which is the first thing offered.
@MainActor
struct HubSkillEditor: View {
    @ObservedObject var model: HubSkillsModel
    let skill: HubKnowledgeSkillCatalog.Skill?
    let write: ((String) -> Void)?
    let changed: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HubKnowledgeSkillDraft
    @State private var baseline: HubKnowledgeSkillDraft
    @State private var tools: String
    @State private var customName = false
    @State private var busy = false
    /// Why the skill was not saved.
    @State private var refusal: String?
    @State private var discards = false

    init(model: HubSkillsModel, skill: HubKnowledgeSkillCatalog.Skill?, write: ((String) -> Void)?, changed: @escaping () async -> Void) {
        self.model = model
        self.skill = skill
        self.write = write
        self.changed = changed
        let value = HubKnowledgeSkillDraft(skill: skill)
        _draft = State(initialValue: value)
        _baseline = State(initialValue: value)
        _tools = State(initialValue: value.requiredTools.joined(separator: ", "))
    }

    private var edited: Bool { draft != baseline }

    var body: some View {
        HubForm {
            if skill == nil, let write {
                Section {
                    Button { write("Make a new skill:") } label: {
                        HubSkillLabel(icon: "wand.and.stars", title: String(localized: "Describe it in the chat"),
                                      line: String(localized: "\(HubAssistantName.current) writes the whole skill for you."))
                    }
                    .buttonStyle(.hub)
                    .accessibilityIdentifier("hub.skill.describe")
                } footer: { Text("Or write it yourself:").foregroundStyle(.secondary) }
            }
            Section {
                HubLabeledField(title: "Name") {
                    TextField("Name", text: Binding(get: { draft.title }, set: { title in
                        draft.title = title
                        if skill == nil && !customName { draft.name = HubKnowledgeSkillDraft.slug(title) }
                    }), prompt: Text.hint("Trip plan"))
                    .accessibilityIdentifier("hub.skill.name")
                }
                HubLabeledField(title: "What you get, in one line") {
                    TextField("What you get, in one line", text: $draft.summary, prompt: Text.hint("Plans a trip day by day"))
                        .accessibilityIdentifier("hub.skill.summary")
                }
            }
            Section {
                TextEditor(text: $draft.description).frame(minHeight: 72)
                    .hubWritingArea("When I plan a trip or ask what to do in a city", empty: draft.description.isEmpty, line: false)
                    .accessibilityLabel("When to use it")
                    .accessibilityIdentifier("hub.skill.when")
            } header: { Text("When to use it") } footer: { room(draft.description.utf16.count, of: HubKnowledgeSkillDraft.whenLimit) }
            Section("What to do") {
                TextEditor(text: $draft.content).frame(minHeight: 200)
                    .hubWritingArea("The steps, what matters to you, and what to avoid", empty: draft.content.isEmpty, line: false)
                    .accessibilityLabel("What to do")
                    .accessibilityIdentifier("hub.skill.content")
            }
            Section {
                HubLabeledField(title: "Something to try") {
                    TextField("Something to try", text: $draft.example, prompt: Text.hint("Plan two days in Antakya"))
                }
                if skill == nil {
                    HubLabeledField(title: "Short name") {
                        TextField("Short name", text: Binding(get: { draft.name }, set: { customName = true; draft.name = $0 }), prompt: Text.hint("trip-plan"))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                HubLabeledField(title: "Tools it needs") {
                    TextField("Tools it needs", text: Binding(get: { tools }, set: { text in
                        tools = text
                        draft.requiredTools = text.split { $0 == "," || $0.isWhitespace }.map(String.init)
                    }), prompt: Text.hint("Leave empty if you are not sure"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } header: { Text("Optional") } footer: {
                if skill?.group == "default" { Text("HUB keeps the original. You can bring it back at any time.").foregroundStyle(.secondary) }
            }
        }
        .disabled(busy)
        .navigationTitle(skill == nil ? "New skill" : "Edit skill")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(edited || busy)
        .interactiveDismissDisabled(edited || busy)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { if edited { Button("Cancel") { discards = true }.disabled(busy) } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }.disabled(busy || !edited || !draft.isValid).accessibilityIdentifier("hub.skill.save")
            }
        }
        .confirmationDialog(skill == nil ? "Discard this skill?" : "Discard your changes?", isPresented: $discards, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
        }
        .alert("Not saved", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(refusal ?? "") }
    }

    /// How full a field is, from the moment that it matters.
    @ViewBuilder private func room(_ count: Int, of limit: Int) -> some View {
        if count > limit * 9 / 10 {
            Text("\(count.formatted()) of \(limit.formatted()) characters")
                .foregroundStyle(count > limit ? HubTint.warm : Color.secondary)
                .accessibilityIdentifier("hub.skill.when.count")
        }
    }

    private func save() async {
        guard !busy else { return }
        if skill != nil && !edited { dismiss(); return }
        if let problem = draft.problem {
            refusal = problem.words
            return
        }
        if skill == nil, model.skill(draft.name) != nil {
            refusal = String(localized: "There is already a skill with this name. Choose another one.")
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await model.save(draft)
            await changed()
            dismiss()
        } catch let failure as HubSkillFailure {
            refusal = failure.reason
        } catch {
            refusal = String(localized: "That was not saved. Your text is still here. Check that HUB is online and try again.")
        }
    }
}
