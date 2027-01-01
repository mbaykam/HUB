import SwiftUI
import HubNative

// The Brain tab: your knowledge graph with the whole screen (HubBrainPage).
extension HubHomeView {
    var brainTab: some View {
        HubBrainPage(graph: model.knowledge, projects: projects ?? [], api: connectedAPI == nil ? nil : chatAPI(),
                     active: tab == .brain && uncovered, count: brainCount, typing: $todoFocused,
                     openRecord: { id in
                         knowledgeFromBrain = true
                         selectKnowledgeNode(id)
                     },
                     openProject: { id in projectToEdit = projects?.first { $0.id == id } }) {
            Menu {
                Button { noteOpen = .new() } label: { Label("New note", systemImage: "square.and.pencil") }
                startChatAction("Add files", icon: "paperclip", action: .files)
                startChatAction("Add photos", icon: "photo", action: .photos)
                Divider()
                Button { knowledgeActivityOpen = true } label: { Label("What it learned", systemImage: "clock.arrow.circlepath") }
                Button(action: showKnowledge) { Label("Everything as a list", systemImage: "list.bullet") }
                    .disabled(model.knowledge == nil)
            } label: { HubRoundIcon(systemName: "plus") }
                .accessibilityLabel("Add to your brain")
        } status: {
            connectionRow(for: .graph)
            if model.knowledge == nil, model.connection == .connected, !model.missing.contains(.graph) {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    var brainCount: Text? {
        guard let value = model.knowledge, !value.nodes.isEmpty else { return nil }
        let notes = value.nodes.filter { $0.kind != "conversation" }.count
        let chats = value.nodes.count - notes
        let noteText = notes == 1 ? String(localized: "1 note") : String(localized: "\(notes) notes")
        let chatText = chats == 1 ? String(localized: "1 chat") : String(localized: "\(chats) chats")
        return Text(verbatim: noteText + " · " + chatText)
    }
}
