import SwiftUI
import HubNative

/// What is under the graph while something is found or looked at: a short card,
/// or the whole note, always with what is connected to it.
struct HubBrainPanel: View {
    @ObservedObject var explorer: HubBrainExplorer
    let spot: HubBrainSpot
    let graph: HubHomeKnowledge?
    let projects: [HubProject]
    let api: HubConversationAPI?
    /// The keyboard is up: only the card itself.
    let compact: Bool
    let readingHeight: CGFloat
    let openRecord: (String) -> Void
    let openProject: (String) -> Void

    @ScaledMetric(relativeTo: .body) private var cardHeight: CGFloat = 116

    private var walk: HubBrainWalk { explorer.walk }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            bar.padding(.horizontal, 16)
            if explorer.reading {
                reading
            } else {
                card
                if !compact { connections }
            }
        }
        .padding(.bottom, compact ? 8 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: HubWorkspacePalette.background))
        .overlay(alignment: .top) { HubHairline() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.brain.panel")
    }

    // MARK: The line on top

    private var bar: some View {
        HStack(spacing: 0) {
            if let last = walk.trail.last {
                Button { explorer.back() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.footnote.weight(.semibold))
                        Text(name(last)).lineLimit(1)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.hub)
                .accessibilityLabel("Back to \(name(last))")
                .accessibilityIdentifier("hub.brain.back")
            } else if !walk.found.isEmpty {
                Group {
                    if let place = walk.place { Text("\(place + 1) of \(walk.found.count)") }
                    else { Text("\(walk.found.count) found") }
                }
                .monospacedDigit()
                .accessibilityIdentifier("hub.brain.count")
            } else {
                Text(spot.kindName)
            }
            Spacer(minLength: 8)
            if explorer.reading, spot.hasText || spot.kind == .project {
                icon("arrow.up.forward", label: "Open the whole page", id: "hub.brain.open") {
                    if spot.kind == .project { openProject(String(spot.id.dropFirst("project:".count))) } else { openRecord(spot.id) }
                }
            }
            if !compact {
                icon(explorer.reading ? "chevron.down" : "chevron.up", label: explorer.reading ? "Show less" : "Read it here",
                     id: "hub.brain.read") { explorer.reading.toggle() }
            }
            icon("xmark", label: "Close", id: "hub.brain.close") { explorer.close() }
                .padding(.trailing, -10)
        }
        .font(.subheadline)
        .foregroundStyle(HubWorkspacePalette.icon)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        // Up to read, down to put away.
        .gesture(DragGesture(minimumDistance: 16).onEnded { move in
            if move.translation.height < -30, !compact { explorer.reading = true }
            else if move.translation.height > 30 {
                if explorer.reading { explorer.reading = false } else { explorer.close() }
            }
        })
    }

    private func icon(_ name: String, label: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { HubRoundIcon(systemName: name) }
            .buttonStyle(.hub)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func name(_ id: String) -> String {
        HubBrainSpot(id, graph: graph, projects: projects, found: walk.found)?.title ?? String(localized: "Back")
    }

    // MARK: The short card

    @ViewBuilder private var card: some View {
        if walk.amongFound, walk.found.count > 1 {
            // Swipe from one found note to the next; the graph follows.
            TabView(selection: Binding(get: { explorer.shown ?? "" }, set: { explorer.turn(to: $0) })) {
                ForEach(walk.found, id: \.id) { node in
                    if let spot = HubBrainSpot(node.id, graph: graph, projects: projects, found: walk.found) { summary(spot).tag(node.id) }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: min(cardHeight, 210))
        } else {
            summary(spot).frame(height: min(cardHeight, 210))
        }
    }

    private func summary(_ spot: HubBrainSpot) -> some View {
        Button { explorer.reading = true } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(spot.title).font(.headline).lineLimit(1)
                about(spot)
                excerpt(spot).font(.subheadline).lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("hub.brain.card")
        .modifier(HubBrainLoads(explorer: explorer, spot: spot, api: api))
    }

    private func about(_ spot: HubBrainSpot) -> some View {
        // The line on top says what it is when nothing else is there.
        let said = walk.trail.isEmpty && walk.found.isEmpty
        return HStack(spacing: 5) {
            if !said { Text(spot.kindName) }
            if let domain = spot.domain {
                if !said { Text(verbatim: "·") }
                Text(domain.title)
            }
        }
        .font(.caption).foregroundStyle(HubWorkspacePalette.muted).lineLimit(1)
    }

    @ViewBuilder private func excerpt(_ spot: HubBrainSpot) -> some View {
        if !spot.hasText {
            Text(spot.near.count == 1 ? LocalizedStringKey("1 thing connected") : LocalizedStringKey("\(spot.near.count) things connected"))
                .foregroundStyle(HubWorkspacePalette.icon)
        } else if let note = explorer.notes[spot.id] {
            Text(HubBrainExcerpt.text(note.content, around: explorer.searched ?? "", title: spot.title)).foregroundStyle(HubWorkspacePalette.icon)
        } else if explorer.failed.contains(spot.id) {
            Text("Could not load it.").foregroundStyle(HubWorkspacePalette.muted)
        } else if api == nil {
            Text("Its text shows once HUB on your PC answers.").foregroundStyle(HubWorkspacePalette.muted)
        } else {
            Text(verbatim: String(repeating: "Loading ", count: 14)).foregroundStyle(HubWorkspacePalette.muted).redacted(reason: .placeholder)
                .accessibilityLabel("Loading")
        }
    }

    @ViewBuilder private var connections: some View {
        if spot.domain != nil || !spot.near.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let domain = spot.domain {
                        HubBrainChip(title: domain.title, icon: "circle.hexagongrid") { explorer.step(to: HubHomeKnowledge.domainPrefix + domain.id) }
                            .accessibilityHint("The topic it is in")
                    }
                    ForEach(spot.near) { other in
                        HubBrainChip(title: other.title, icon: other.isChat ? "bubble.left" : nil, faint: other.why == .similar) { explorer.step(to: other.id) }
                            .accessibilityHint(reason(other))
                    }
                }
                .padding(.horizontal, 16)
            }
            .id(spot.id)
            .accessibilityIdentifier("hub.brain.connections")
        }
    }

    private func reason(_ other: HubBrainNeighbor) -> Text {
        switch other.why {
        case .similar: return Text("About something similar")
        case .inside: return other.isChat ? Text("Chat") : Text("Note")
        case .linked: return other.isChat ? Text("A chat it comes from") : Text("Linked")
        }
    }

    // MARK: Reading

    private var reading: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(spot.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    about(spot)
                }
                if spot.hasText { text }
                if spot.domain != nil || !spot.near.isEmpty { list }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(spot.id)
        .hubFadesAtBottom(20)
        .frame(height: readingHeight)
        .modifier(HubBrainLoads(explorer: explorer, spot: spot, api: api))
    }

    @ViewBuilder private var text: some View {
        if let note = explorer.notes[spot.id] {
            if !note.pictureSessions.isEmpty, let api { HubConversationPicturesStrip(api: api, sessionIDs: note.pictureSessions) }
            HubMarkdownText(source: HubBrainExcerpt.body(note.content, title: spot.title))
        } else if explorer.failed.contains(spot.id) {
            HubActionButton("Try again") { Task { await explorer.load(spot.id, api: api) } }
        } else if api == nil {
            Text("Its text shows once HUB on your PC answers.").foregroundStyle(HubWorkspacePalette.muted)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Connected").font(.subheadline).foregroundStyle(HubWorkspacePalette.muted).padding(.bottom, 8)
            if let domain = spot.domain {
                row(domain.title, icon: "circle.hexagongrid", why: Text("Topic")) { explorer.step(to: HubHomeKnowledge.domainPrefix + domain.id) }
            }
            ForEach(spot.near) { other in
                row(other.title, icon: other.isChat ? "bubble.left" : "doc.text", why: reason(other)) { explorer.step(to: other.id) }
            }
        }
        .padding(.top, 6)
    }

    private func row(_ title: String, icon: String, why: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(HubWorkspacePalette.icon).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).lineLimit(2).multilineTextAlignment(.leading)
                    why.font(.caption).foregroundStyle(HubWorkspacePalette.muted)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .overlay(alignment: .top) { HubHairline() }
    }
}

/// Reads the note a card is about.
private struct HubBrainLoads: ViewModifier {
    let explorer: HubBrainExplorer
    let spot: HubBrainSpot
    let api: HubConversationAPI?

    private struct Key: Hashable {
        let id: String
        let round: Int
        let api: ObjectIdentifier?
    }

    func body(content: Content) -> some View {
        content.task(id: Key(id: spot.id, round: explorer.round, api: api.map { ObjectIdentifier($0) })) {
            if spot.hasText { await explorer.load(spot.id, api: api) }
        }
    }
}
