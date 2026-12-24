import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// The Knowledge page: graph, records, notes and search.
extension HubHomeView {
    var knowledgeManageMenu: some View {
        Menu {
            Button("Domains") { knowledgeDomainsOpen = true }
            Button("Backups") { knowledgeBackupsOpen = true }
            Button("Conversation archives") { knowledgeArchivesOpen = true }
            Button("Skills") { knowledgeSkillsOpen = true }
            Button("Attachments") { knowledgeAssetsOpen = true }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 36)
        }
        .accessibilityLabel("Manage Knowledge")
        .disabled(model.connection != .connected)
    }

    func knowledgeScreen(pushed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pushed { HStack {
                if selectedNoteID != nil {
                    Button(action: clearKnowledgeSelection) { Label("Knowledge", systemImage: "chevron.left") }
                        .disabled(noteSaving || noteEditing)
                } else {
                    Text("Knowledge").font(.headline).accessibilityAddTraits(.isHeader)
                    Menu {
                        Button("Domains") { knowledgeDomainsOpen = true }
                        Button("Backups") { knowledgeBackupsOpen = true }
                        Button("Conversation archives") { knowledgeArchivesOpen = true }
                        Button("Skills") { knowledgeSkillsOpen = true }
                        Button("Attachments") { knowledgeAssetsOpen = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 36)
                    }
                    .accessibilityLabel("Manage Knowledge")
                    .disabled(model.connection != .connected)
                }
                Spacer()
                Button("Done") { knowledgeOpen = false }.disabled(noteSaving || noteEditing)
            } }
            if let id = selectedNoteID {
                Group {
                    if let note = selectedNote {
                        knowledgeNote(note)
                    } else if noteLoadFailed {
                        Button("Retry loading note") { noteLoadFailed = false; noteAttempt += 1 }
                    } else {
                        ProgressView("Loading note…")
                    }
                }
                .task(id: noteAttempt) {
                    do {
                        let note = try await readKnowledgeNote(id)
                        if !Task.isCancelled, selectedNoteID == id { selectedNote = note }
                    } catch {
                        if !Task.isCancelled, selectedNoteID == id { noteLoadFailed = true }
                    }
                }
            } else if let graph = model.knowledge {
                knowledgeOverview(graph)
            } else {
                connectionRow
                if model.connection == .connected && !model.refreshing && !model.incomplete {
                    Button("Load Knowledge", action: connect)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, pushed ? 4 : 18)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .tint(accent)
        .hubBackdrop()
        .interactiveDismissDisabled(noteSaving || noteEditing)
        .navigationTitle("Knowledge")
        .navigationBarTitleDisplayMode(.inline)
        // A note opened inside Knowledge has its own way back to the overview.
        .navigationBarBackButtonHidden(selectedNoteID != nil || noteSaving || noteEditing)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if selectedNoteID != nil {
                    Button(action: clearKnowledgeSelection) { Label("Knowledge", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                        .disabled(noteSaving || noteEditing)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if selectedNoteID == nil { knowledgeManageMenu }
            }
        }
        .hubPage(isPresented: $knowledgeDomainsOpen) { pushed in
            if let api = chatAPI() {
                HubKnowledgeDomainsView(api: api, pushed: pushed, changed: refreshKnowledgeGraph, openNote: { id in
                    knowledgeDomainsOpen = false
                    selectKnowledgeNode(id)
                })
            }
        }
        .hubPage(isPresented: $knowledgeBackupsOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeBackupsView(api: api, pushed: pushed) }
        }
        .hubPage(isPresented: $knowledgeArchivesOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeArchivesView(api: api, pushed: pushed, changed: refreshKnowledgeGraph) }
        }
        .hubPage(isPresented: $knowledgeSkillsOpen) { pushed in
            if let api = chatAPI() { HubKnowledgeSkillsView(api: api, pushed: pushed, changed: refreshKnowledgeGraph) }
        }
        .hubPage(isPresented: $knowledgeAssetsOpen) { pushed in
            if let api = chatAPI() {
                HubKnowledgeAssetsView(api: api, note: selectedNote, pushed: pushed) { updated in
                    if let updated, selectedNoteID == updated.id { selectedNote = updated }
                    await refreshKnowledgeGraph()
                }
            }
        }
        .hubPage(isPresented: $knowledgeConnectionsOpen) { pushed in
            if let api = chatAPI(), let note = selectedNote {
                HubKnowledgeConnectionsView(api: api, note: note, pushed: pushed) { id in
                    knowledgeConnectionsOpen = false
                    selectKnowledgeNode(id)
                }
            }
        }
        .hubPage(item: $selectedKnowledgeSource) { source, pushed in
            if let api = chatAPI() { HubKnowledgeOriginalSourceView(api: api, source: source, pushed: pushed) }
        }
        .sheet(isPresented: $knowledgeForgetOpen) {
            if let api = chatAPI(), let note = selectedNote {
                HubKnowledgeForgetView(api: api, note: note) { updated in
                    if selectedNoteID == updated.id, chatAPI() === api { selectedNote = updated }
                    await refreshKnowledgeGraph()
                }
            }
        }
    }

    func refreshKnowledgeGraph() async {
        guard let api = chatAPI() else { return }
        do {
            let graph = try await api.knowledge()
            guard chatAPI() === api else { return }
            model.knowledge = graph
            knowledgeRefreshError = false
        } catch {
            if chatAPI() === api { knowledgeRefreshError = true }
        }
    }

    func knowledgeNote(_ note: HubKnowledgeNote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(note.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if noteEditing {
                    Button("Cancel") { noteEditing = false; noteSaveFailed = false }.disabled(noteSaving)
                    Button("Save") { Task { await saveNote(note) } }.disabled(noteSaving || noteDraft == note.content || noteSaveFailed)
                } else if note.kind != "conversation", note.protected != true, note.hash != nil {
                    Button("Edit") { noteDraft = note.content; noteEditing = true }
                    Button { knowledgeAssetsOpen = true } label: { Image(systemName: "paperclip").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Attach file to note")
                        .disabled(model.connection != .connected)
                    Menu {
                        Button("Forget a passage", role: .destructive) { knowledgeForgetOpen = true }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Note actions")
                    .disabled(model.connection != .connected)
                }
            }
            if noteEditing {
                TextEditor(text: $noteDraft).disabled(noteSaving).accessibilityLabel("Note content")
                if noteSaving { ProgressView("Saving…") }
                if noteSaveFailed {
                    Text("Could not confirm the save. Copy your draft before reopening this note to check the saved version.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !note.pictureSessions.isEmpty, let api = chatAPI() {
                            HubConversationPicturesStrip(api: api, sessionIDs: note.pictureSessions)
                        }
                        HubMarkdownText(source: note.content)
                        noteFiles(note.content)
                        Button {
                            knowledgeConnectionsOpen = true
                        } label: {
                            Label("Connections and sources", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .frame(minHeight: 44)
                        if model.knowledge?.nodes.contains(where: { $0.id == note.id }) == true {
                            Button {
                                knowledgeLocalCenter = note.id
                                knowledgeFocusedDomain = nil
                                knowledgeQuery = ""
                                knowledgeTab = .graph
                                clearKnowledgeSelection()
                            } label: { Label("Local graph", systemImage: "point.3.connected.trianglepath.dotted") }
                            .frame(minHeight: 44)
                        }
                        knowledgeLinks("Links", nodes: note.links ?? [])
                        knowledgeLinks("Backlinks", nodes: note.backlinks ?? [])
                        knowledgeSources(note.sources ?? [])
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// Files a note links to (an HTML game, a document, an image), opened inside HUB.
    @ViewBuilder func noteFiles(_ content: String) -> some View {
        let files = HubKnowledgeAttachmentLink.find(in: content)
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Files").font(.subheadline.bold()).foregroundStyle(.secondary)
                ForEach(files) { file in
                    Button { Task { await openNoteFile(file) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: file.isHTML ? "play.rectangle.fill" : "doc.fill")
                                .font(.title3).foregroundStyle(accent)
                                .frame(width: 40, height: 40)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(file.isHTML ? "Open and run in HUB" : "Open in HUB").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if noteFileBusy == file.id { ProgressView() } else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(10)
                        .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(noteFileBusy != nil || model.connection != .connected)
                    .accessibilityIdentifier("hub.knowledge.file.\(file.fileName)")
                }
                if noteFileFailed {
                    Text("Could not open this file. Check the connection and try again.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .hubPage(item: $openedNoteFile) { file, pushed in
                HubNavigation(pushed: pushed) {
                    HubKnowledgeFilePreview(name: file.asset.name, mediaType: file.asset.mediaType, data: file.data)
                        .navigationTitle(file.asset.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { openedNoteFile = nil } } }
                            ToolbarItem(placement: .primaryAction) { HubShareFileButton(bytes: file.data, name: file.asset.name, label: "Share or save file") }
                        }
                }
            }
        }
    }

    func openNoteFile(_ file: HubKnowledgeAttachmentLink) async {
        guard noteFileBusy == nil, let api = chatAPI() else { return }
        noteFileBusy = file.id
        noteFileFailed = false
        defer { noteFileBusy = nil }
        do {
            guard let asset = file.asset(in: try await api.knowledgeAssets()) else { throw HubAttachmentError.invalidResponse }
            let data = try await api.knowledgeAssetBytes(asset)
            openedNoteFile = HubOpenedKnowledgeFile(asset: asset, data: data)
        } catch {
            noteFileFailed = true
        }
    }

    @ViewBuilder func knowledgeLinks(_ title: String, nodes: [HubHomeKnowledge.Node]) -> some View {
        if !nodes.isEmpty {
            DisclosureGroup(title) {
                ForEach(nodes, id: \.id) { node in
                    Button(node.title ?? "Knowledge record") { selectKnowledgeNode(node.id) }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder func knowledgeSources(_ sources: [HubKnowledgeNote.Source]) -> some View {
        if !sources.isEmpty {
            DisclosureGroup("Sources") {
                ForEach(sources.indices, id: \.self) { index in
                    let source = sources[index]
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            if let id = source.conversationId { selectKnowledgeNode(id) }
                            else { selectedKnowledgeSource = source }
                        } label: {
                            Label(source.channel.capitalized, systemImage: "doc.text.magnifyingglass").frame(minHeight: 44)
                        }
                        let time = source.evidence?.occurredAt ?? source.completedAt
                        if time.isFinite, time > 0 {
                            Text(Date(timeIntervalSince1970: time / 1000).formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                        if let reason = source.reason { Text(reason).font(.footnote) }
                        if let quote = source.evidence?.quote { Text(quote).italic().font(.footnote).textSelection(.enabled) }
                    }
                }
            }
        }
    }

    func saveNote(_ note: HubKnowledgeNote) async {
        guard !noteSaving, let api = chatAPI() else { return }
        noteSaving = true
        defer { noteSaving = false }
        do {
            let saved = try await api.saveKnowledgeNote(note, content: noteDraft)
            guard selectedNoteID == note.id else { return }
            selectedNote = saved
            noteEditing = false
            noteSaveFailed = false
        } catch {
            if selectedNoteID == note.id { noteSaveFailed = true }
        }
    }

    func knowledgeOverview(_ graph: HubHomeKnowledge) -> some View {
        let query = knowledgeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let api = chatAPI()
        let neighborhood = knowledgeLocalCenter.flatMap { graph.neighborhood(of: $0) }
        let domainGraph = knowledgeFocusedDomain.flatMap { graph.graphForDomain($0) }
        let graphToShow = neighborhood ?? domainGraph ?? graph
        let graphScope: HubKnowledgeGraphView.Scope = knowledgeFocusedDomain == HubKnowledgeLayout.archiveID && domainGraph != nil
            ? .archive : neighborhood != nil || domainGraph != nil ? .all : knowledgeScope
        let search = KnowledgeSearch(query: query, scope: knowledgeScope, retry: knowledgeSearchRetry, apiID: api.map { ObjectIdentifier($0) })
        let response = knowledgeSearchResponse.flatMap { $0.request == search ? $0 : nil }
        let records = (query.isEmpty ? (knowledgeTab == .graph ? graphToShow.nodes : graph.nodes) : response?.nodes ?? [])
            .filter { (query.isEmpty && knowledgeTab == .graph ? graphScope : knowledgeScope).includes($0) }
        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 8) {
                if knowledgeRefreshError {
                    Button("Retry refreshing Knowledge") { Task { await refreshKnowledgeGraph() } }
                        .font(.footnote).frame(minHeight: 44)
                }
                HubKnowledgeSearchField(query: $knowledgeQuery, focusOnOpen: $knowledgeSearchOnOpen)
                // While searching, the results take the graph's place.
                if query.isEmpty {
                    Picker("Knowledge view", selection: $knowledgeTab) {
                        Text("Graph").tag(KnowledgeTab.graph)
                        Text("Records").tag(KnowledgeTab.records)
                    }
                    .pickerStyle(.segmented)
                }
                Picker("Knowledge scope", selection: $knowledgeScope) {
                    ForEach(HubKnowledgeGraphView.Scope.allCases) { scope in Text(scope.rawValue).tag(scope) }
                }
                .pickerStyle(.segmented)
                if knowledgeTab == .graph && query.isEmpty {
                    knowledgeGraphSection(graph, displayed: graphToShow, neighborhood: neighborhood,
                                          domainGraph: domainGraph, scope: graphScope)
                }
                if query.utf16.count > 200 {
                    Text("Use 200 characters or fewer.").foregroundStyle(.secondary)
                } else if !query.isEmpty, let response, response.nodes == nil {
                    Button("Retry searching Knowledge") { knowledgeSearchRetry += 1 }
                } else if response == nil && !query.isEmpty {
                    ProgressView("Searching Knowledge…")
                } else if records.isEmpty {
                    Text("No matching records").foregroundStyle(.secondary)
                }
                ForEach(records, id: \.id) { node in
                    Button { selectKnowledgeNode(node.id) } label: {
                        HStack {
                            Text(node.title ?? "Untitled").lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hub.knowledge.record.\(node.id)")
                    Divider()
                }
            }
        }
        .hubDismissesKeyboardOnScroll(hideKeyboard)
        .task(id: search) { await searchKnowledge(search, api: api) }
    }

    func knowledgeGraphSection(
        _ graph: HubHomeKnowledge, displayed: HubHomeKnowledge, neighborhood: HubHomeKnowledge?,
        domainGraph: HubHomeKnowledge?, scope: HubKnowledgeGraphView.Scope
    ) -> some View {
        let canFocus = neighborhood == nil && domainGraph == nil
        let domains = canFocus ? (graph.domains ?? []).filter { $0.status != "merged" } : []
        let onDomain: ((String) -> Void)? = canFocus ? { id in self.focusKnowledgeDomain(id) } : nil
        let canvas = HubKnowledgeGraphView(graph: displayed, height: 400, scope: scope, spatial: knowledgeSpatial,
                                           focusID: neighborhood == nil ? nil : knowledgeLocalCenter,
                                           selectDomain: onDomain, select: selectKnowledgeNode)
        let identity = [scope.rawValue, String(knowledgeSpatial), String(knowledgeLiving), knowledgeLocalCenter ?? "",
                        knowledgeFocusedDomain ?? "", String(knowledgeGraphReset)].joined(separator: "/")
        return VStack(alignment: .leading, spacing: 8) {
            knowledgeGraphHeader(graph, neighborhood: neighborhood, domainGraph: domainGraph)
            Group {
                if knowledgeLiving {
                    HubLivingBrainView(graph: displayed, height: 460, interactive: true, scope: scope,
                                       active: knowledgeOpen && !knowledgeDomainsOpen, nodeLimit: 420,
                                       openRecord: selectKnowledgeNode, openDomain: onDomain)
                        .background(Color(uiColor: HubWorkspacePalette.background).opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                } else {
                    canvas
                }
            }
            .id(identity).overlay(alignment: .topTrailing) {
                knowledgeGraphMenu(domains: domains, canFocus: canFocus)
            }
            if canFocus, scope != .archive {
                // A legend that doubles as navigation: tap a domain to look inside it.
                let summary = HubKnowledgeLayout.summary(graph)
                if !summary.isEmpty {
                    HubKnowledgeDomainStrip(domains: summary, limit: 12) { id in focusKnowledgeDomain(id) }
                }
            }
        }
    }

    @ViewBuilder func knowledgeGraphHeader(_ graph: HubHomeKnowledge, neighborhood: HubHomeKnowledge?,
                                                  domainGraph: HubHomeKnowledge?) -> some View {
        if let center = knowledgeLocalCenter, let neighborhood {
            let title = neighborhood.nodes.first { $0.id == center }?.title ?? "Local graph"
            knowledgeScopeHeader(title: title, identifier: "hub.knowledge.leave-local-graph") { knowledgeLocalCenter = nil }
            if neighborhood.edges.isEmpty {
                Text("This record has no connections yet.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let domain = knowledgeFocusedDomain, let domainGraph {
            knowledgeScopeHeader(title: domainTitle(domain, in: graph), identifier: "hub.knowledge.leave-domain") { knowledgeFocusedDomain = nil }
            if domainGraph.nodes.isEmpty {
                Text("No records in this domain.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    func knowledgeScopeHeader(title: String, identifier: String, close: @escaping () -> Void) -> some View {
        HStack {
            Button(action: close) { Label("All knowledge", systemImage: "chevron.left") }
                .accessibilityIdentifier(identifier)
            Spacer()
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    var knowledgeGraphModeName: String {
        knowledgeLiving ? "Brain" : knowledgeSpatial ? "3D" : "2D"
    }

    func knowledgeGraphMenu(domains: [HubHomeKnowledge.Domain], canFocus: Bool) -> some View {
        Menu {
            Button("Brain") { knowledgeLiving = true }
            Button("2D") { knowledgeLiving = false; knowledgeSpatial = false }
            Button("3D") { knowledgeLiving = false; knowledgeSpatial = true }
            Button("Reset view") { knowledgeGraphReset += 1 }
            Button("Refresh graph") { Task { await refreshKnowledgeGraph() } }
            if canFocus {
                Section("Focus domain") {
                    ForEach(domains) { domain in Button(domain.title) { focusKnowledgeDomain(domain.id) } }
                    Button("Chat archive") { focusKnowledgeDomain(HubKnowledgeLayout.archiveID) }
                }
            }
        } label: {
            Text(knowledgeGraphModeName).font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .hubGlass(Capsule(), interactive: true)
                .frame(minHeight: 44)
        }
        .padding(6)
        .accessibilityLabel("Graph view")
        .accessibilityValue(knowledgeGraphModeName)
    }

    func domainTitle(_ id: String, in graph: HubHomeKnowledge) -> String {
        if id == HubKnowledgeLayout.archiveID { return "Chat archive" }
        return graph.domains?.first { $0.id == id }?.title ?? "Domain"
    }

    func focusKnowledgeDomain(_ id: String) {
        knowledgeLocalCenter = nil
        knowledgeQuery = ""
        knowledgeFocusedDomain = id
    }

    enum KnowledgeTab { case graph, records }

    struct KnowledgeSearch: Equatable {
        let query: String
        let scope: HubKnowledgeGraphView.Scope
        let retry: Int
        let apiID: ObjectIdentifier?
    }

    struct KnowledgeSearchResponse {
        let request: KnowledgeSearch
        let nodes: [HubHomeKnowledge.Node]?
    }

    func searchKnowledge(_ search: KnowledgeSearch, api: HubConversationAPI?) async {
        guard !Task.isCancelled, !search.query.isEmpty, search.query.utf16.count <= 200 else { return }
        guard let api else {
            knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: nil)
            return
        }
        let scope: HubHomeKnowledge.SearchScope = search.scope == .all ? .all : search.scope == .notes ? .brain : .archive
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            let records = try await api.searchKnowledge(search.query, scope: scope)
            if !Task.isCancelled, chatAPI() === api {
                knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: records)
            }
        } catch {
            if !Task.isCancelled, chatAPI() === api {
                knowledgeSearchResponse = KnowledgeSearchResponse(request: search, nodes: nil)
            }
        }
    }

    @ViewBuilder var connectionRow: some View {
        switch model.connection {
        case .connected:
            // Data already on screen refreshes quietly, like other chat apps.
            if model.refreshing && model.conversations == nil {
                Text("Updating your workspace…").font(.footnote).foregroundStyle(.secondary)
            } else if model.incomplete {
                Button("Retry loading workspace data", action: connect).font(.footnote)
            }
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Connecting to HUB…")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("hub.home.connecting")
        case .needsSetup, .signInRequired, .unavailable:
            let title = model.connection == .needsSetup ? "Connect to HUB"
                : model.connection == .signInRequired ? "Sign in to HUB" : "Reconnect"
            Button(action: connect) { Label(title, systemImage: "arrow.clockwise") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hub.home.connection")
        }
    }
}

/// Knowledge's search at the top of the page.
struct HubKnowledgeSearchField: View {
    @Binding var query: String
    @Binding var focusOnOpen: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find records", text: $query)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($focused)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .background(HubWorkspacePalette.border.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .task {
            guard focusOnOpen else { return }
            focusOnOpen = false
            // The page is still sliding in; focus asked for too early is dropped.
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { focused = true }
        }
    }
}
