import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

struct HubFileDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

/// A project's name, instructions and shared note. Every chat in the project
/// reads the instructions and note; HUB keeps the note up to date as you work.
struct HubProjectSettingsView: View {
    let project: HubProject
    var pushed = false
    let save: (HubProjectChange) async throws -> HubProjectsSnapshot?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var instructions: String
    @State private var note: String
    @State private var saving = false
    @State private var failure: String?

    init(project: HubProject, pushed: Bool = false, save: @escaping (HubProjectChange) async throws -> HubProjectsSnapshot?) {
        self.project = project
        self.pushed = pushed
        self.save = save
        _name = State(initialValue: project.name)
        _instructions = State(initialValue: project.instructions)
        _note = State(initialValue: project.note)
    }

    private var changed: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) != project.name || instructions != project.instructions || note != project.note
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubForm {
                Section("Name") {
                    TextField("Project name", text: $name, prompt: Text.hint("Project name")).accessibilityIdentifier("hub.project.name")
                }
                Section {
                    TextEditor(text: $instructions)
                        .frame(minHeight: 120)
                        .hubWritingArea("What should it know or do in this project?", empty: instructions.isEmpty)
                        .accessibilityIdentifier("hub.project.instructions")
                } header: { Text("Instructions") } footer: {
                    Text("For example \"Be formal, the deadline is 1 March.\"").foregroundStyle(.secondary)
                }
                Section {
                    TextEditor(text: $note)
                        .frame(minHeight: 220)
                        .hubWritingArea("Nothing written yet", empty: note.isEmpty)
                        .accessibilityIdentifier("hub.project.note")
                } header: { Text("Project note") } footer: {
                    Text("Every chat in this project reads it, and it is kept up to date as you work.").foregroundStyle(.secondary)
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Folder on your PC").font(.subheadline)
                        Text(project.folder).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    HStack {
                        Text("Chats")
                        Spacer()
                        Text("\(project.sessionIds.count)").foregroundStyle(.secondary)
                    }
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(HubTint.down).font(.subheadline) }
                }
            }
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // As a page: the back button leaves; with unsaved changes, Cancel replaces it.
                ToolbarItem(placement: .cancellationAction) { if !pushed || changed { Button("Cancel") { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await commit() } }
                        .disabled(!changed || saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationBarBackButtonHidden(pushed && changed)
            .interactiveDismissDisabled(changed)
        }
    }

    private func commit() async {
        saving = true
        defer { saving = false }
        failure = nil
        do {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != project.name { _ = try await save(.rename(id: project.id, name: trimmed)) }
            if instructions != project.instructions { _ = try await save(.instructions(id: project.id, text: instructions)) }
            if note != project.note { _ = try await save(.note(id: project.id, text: note)) }
            dismiss()
        } catch {
            failure = "Could not save. Check the connection and try again; your text is still here."
        }
    }
}
