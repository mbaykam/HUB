import SwiftUI
import HubNative

/// A task for a project, typed once: it starts in a thread of its own, and the
/// result comes back to the project's main chat.
@MainActor
struct HubNewThreadSheet: View {
    let api: HubConversationAPI
    let projectID: String
    let projectName: String
    /// The thread started; its row may not be in the list yet.
    var started: (HubConversationChoice) -> Void = { _ in }
    @State private var task = ""
    /// Kept while the sheet is open, so trying again never starts two.
    @State private var sessionID = "session-" + UUID().uuidString.lowercased()
    @State private var busy = false
    @State private var failed = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    private var words: String { task.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HubNavigation {
            HubForm {
                Section {
                    TextEditor(text: $task)
                        .frame(minHeight: 140)
                        .hubWritingArea("What should be done?", empty: task.isEmpty)
                        .focused($typing)
                        .disabled(busy)
                        .accessibilityIdentifier("hub.thread.new.task")
                } footer: {
                    Text("It starts at once in its own thread. The result comes back to the chat of \(projectName).").foregroundStyle(.secondary)
                }
                if failed {
                    Section {
                        Text("It did not start. Check the connection and try again; your text is still here.")
                            .font(.subheadline).foregroundStyle(HubTint.down)
                    }
                }
            }
            .navigationTitle("New thread")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView().accessibilityLabel("Starting") }
                    else {
                        Button("Start") { Task { await start() } }.disabled(words.isEmpty)
                            .accessibilityIdentifier("hub.thread.new.start")
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy || !words.isEmpty)
        .onAppear { typing = true }
    }

    private func start() async {
        busy = true
        failed = false
        defer { busy = false }
        do {
            let snapshot = try await api.startThread(in: projectID, sessionID: sessionID, task: words)
            await HubThreadsModel.shared.load(api, projects: snapshot)
            started(HubConversationChoice(sessionId: sessionID, title: String(words.prefix(60)), updatedAt: 0))
            dismiss()
        } catch { failed = true }
    }
}
