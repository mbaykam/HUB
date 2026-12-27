import SwiftUI
import UIKit
import HubNative

/// The Brain tab: the graph has the whole screen. A search lights up what it
/// found together with what is connected to it, and a tap leads from one note
/// to the next without leaving the graph.
struct HubBrainPage<Actions: View, Status: View>: View {
    let graph: HubHomeKnowledge?
    let projects: [HubProject]
    let api: HubConversationAPI?
    let active: Bool
    let count: Text?
    let typing: FocusState<Bool>.Binding
    let openRecord: (String) -> Void
    let openProject: (String) -> Void
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let status: () -> Status

    @StateObject private var explorer = HubBrainExplorer()
    /// How far the search reaches down over the graph, and the card up.
    @State private var top: CGFloat = 0
    @State private var panel: CGFloat = 0

    /// Nothing is searched or looked at.
    private var calm: Bool { !searchOpen && spot == nil && explorer.words.isEmpty }
    /// The keyboard is up for this search, not for a field of another tab.
    private var searchOpen: Bool { active && typing.wrappedValue }
    private var spot: HubBrainSpot? {
        explorer.shown.flatMap { HubBrainSpot($0, graph: graph, projects: projects, found: explorer.walk.found) }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                if let graph, !graph.nodes.isEmpty { drawing(graph) }
                header
                if let spot {
                    HubBrainPanel(explorer: explorer, spot: spot, graph: graph, projects: projects, api: api, compact: searchOpen,
                                  readingHeight: max(180, geometry.size.height * 0.52), openRecord: openRecord, openProject: openProject)
                        .background(GeometryReader { size in
                            Color.clear
                                .onAppear { panel = size.size.height }
                                .onChange(of: size.size.height) { panel = $0 }
                        })
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .animation(.easeOut(duration: 0.22), value: spot == nil)
            .animation(.easeOut(duration: 0.22), value: explorer.reading)
        }
        .task(id: HubBrainExplorer.Search(query: explorer.words, api: api.map { ObjectIdentifier($0) }, retry: explorer.retry)) {
            await explorer.search(graph, api: api)
        }
        .onChange(of: active) { if $0 { explorer.refresh() } }
    }

    private func drawing(_ graph: HubHomeKnowledge) -> some View {
        GeometryReader { geometry in
            HubLivingBrainView(graph: graph, height: geometry.size.height, topInset: top, interactive: true, active: active, projects: projects,
                               openRecord: openRecord,
                               explore: HubBrainExplore(found: explorer.walk.found.map(\.id), focus: explorer.walk.focus,
                                                        bottomInset: spot == nil ? 0 : panel, pick: pick))
        }
        .ignoresSafeArea(edges: .top)
        .accessibilityIdentifier("hub.brain.graph")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            if calm { HubTabTitle(title: Text("Brain"), subtitle: count, trailing: actions) }
            TextField("Search your brain", text: $explorer.query, prompt: Text.hint("Search your brain"))
                .submitLabel(.search)
                .autocorrectionDisabled()
                .focused(typing)
                .accessibilityIdentifier("hub.brain.search")
                .hubSearchField(clearing: $explorer.query)
                .background(Color(uiColor: HubWorkspacePalette.background).opacity(0.85), in: Capsule())
                .disabled(graph == nil)
                .padding(.top, calm ? 0 : 8)
            if calm {
                topics
                status()
                if graph?.nodes.isEmpty == true {
                    Text("Nothing here yet. Notes, files and what you talk about will grow into this space.")
                        .font(.body).foregroundStyle(.secondary)
                }
            } else { answer }
        }
        .padding(.horizontal, 16)
        .background(GeometryReader { geometry in
            // The graph starts at the top of the screen, so its inset does too.
            let bottom = geometry.frame(in: .global).maxY
            Color.clear
                .onAppear { top = bottom }
                .onChange(of: bottom) { top = $0 }
        })
    }

    /// What to know about the search itself.
    @ViewBuilder private var answer: some View {
        if explorer.searching {
            HStack(spacing: 8) { ProgressView(); Text("Searching…") }.font(.subheadline).foregroundStyle(HubWorkspacePalette.muted)
        } else if let words = explorer.searched, explorer.walk.isIdle {
            Text("Nothing found for “\(words)”.").font(.subheadline).foregroundStyle(HubWorkspacePalette.muted)
                .accessibilityIdentifier("hub.brain.nothing")
        }
        if explorer.onlyTitles, explorer.searched != nil, !explorer.searching {
            HStack(spacing: 4) {
                Text("HUB did not answer, so only titles were searched.").foregroundStyle(HubWorkspacePalette.muted)
                Button("Try again") { explorer.again() }.frame(minHeight: 44)
            }
            .font(.footnote)
        }
    }

    /// The big topics, one tap away.
    @ViewBuilder private var topics: some View {
        let domains = (graph?.domains ?? []).filter { $0.status == "active" && $0.parentId == nil }
        if !domains.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(domains) { domain in
                        HubBrainChip(title: domain.title) { explorer.step(to: HubHomeKnowledge.domainPrefix + domain.id) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private func pick(_ node: HubBrainSimulation.Node?) {
        // While typing, a tap next to the dots only puts the keyboard away.
        let wasTyping = typing.wrappedValue
        typing.wrappedValue = false
        if node == nil && wasTyping { return }
        if let node {
            // A group without a record of its own has nothing to show.
            guard HubBrainSpot(node.id, graph: graph, projects: projects, found: explorer.walk.found) != nil else { return }
            UISelectionFeedbackGenerator().selectionChanged()
        }
        explorer.pick(node?.id)
    }
}

/// A name to tap: a topic, or something connected.
struct HubBrainChip: View {
    let title: String
    var icon: String?
    var faint = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.caption).foregroundStyle(HubWorkspacePalette.muted).accessibilityHidden(true) }
                Text(title).lineLimit(1).foregroundStyle(faint ? HubWorkspacePalette.icon : Color.primary)
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: 240)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Capsule().fill(HubWorkspacePalette.tile))
            .overlay(Capsule().strokeBorder(HubWorkspacePalette.border.opacity(0.12), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.hub)
    }
}
