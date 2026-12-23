import SwiftUI
import HubNative

// The Brain tab: your knowledge graph with the whole screen, a search and the
// domains above it.
extension HubHomeView {
    @ViewBuilder var brainTab: some View {
        ZStack(alignment: .top) {
            if let value = model.knowledge, !value.nodes.isEmpty {
                GeometryReader { geometry in
                    HubLivingBrainView(graph: value, height: geometry.size.height, topInset: brainHeaderHeight, interactive: true, active: tab == .brain && uncovered,
                                       projects: projects ?? [], openRecord: selectKnowledgeNode,
                                       openProject: { id in projectToEdit = projects?.first { $0.id == id } },
                                       openDomain: openDomain)
                }
                .ignoresSafeArea(edges: .top)
                .accessibilityIdentifier("hub.brain.graph")
            }
            VStack(alignment: .leading, spacing: 12) {
                HubTabTitle(title: Text("Brain"), subtitle: brainCount) {
                    Menu {
                        Button { notesOpen = HubNotesRequest(startNew: true) } label: { Label("New note", systemImage: "square.and.pencil") }
                        startChatAction("Add files", icon: "paperclip", action: .files)
                        startChatAction("Add photos", icon: "photo", action: .photos)
                        Divider()
                        Button { notesOpen = HubNotesRequest() } label: { Label("My notes", systemImage: "note.text") }
                        Button { knowledgeActivityOpen = true } label: { Label("What it learned", systemImage: "clock.arrow.circlepath") }
                    } label: { HubRoundIcon(systemName: "plus") }
                        .accessibilityLabel("Add to your brain")
                }
                Button {
                    knowledgeSearchOnOpen = true
                    showKnowledge()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        Text("Search everything").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .font(.body)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .hubGlass(Capsule(), interactive: true)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.knowledge == nil)
                .accessibilityLabel("Search your knowledge")
                .accessibilityIdentifier("hub.brain.search")
                domainChips
                connectionRow
                if model.knowledge?.nodes.isEmpty == true {
                    Text("Nothing here yet. Notes, files and what you talk about will grow into this space.")
                        .font(.body).foregroundStyle(.secondary)
                } else if model.knowledge == nil, model.connection == .connected {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(.horizontal, 16)
            .background(GeometryReader { geometry in
                // The graph starts at the top of the screen, so its inset does too.
                let bottom = geometry.frame(in: .global).maxY
                Color.clear
                    .onAppear { brainHeaderHeight = bottom }
                    .onChange(of: bottom) { brainHeaderHeight = $0 }
            })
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

    func openDomain(_ id: String) {
        showKnowledge()
        focusKnowledgeDomain(id)
    }

    @ViewBuilder var domainChips: some View {
        let domains = (model.knowledge?.domains ?? []).filter { $0.status == "active" && $0.parentId == nil }
        if !domains.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(domains) { domain in
                        Button { openDomain(domain.id) } label: {
                            Text(domain.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(HubWorkspacePalette.tile))
                                .overlay(Capsule().strokeBorder(HubWorkspacePalette.border.opacity(0.12), lineWidth: 0.8))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }
}
