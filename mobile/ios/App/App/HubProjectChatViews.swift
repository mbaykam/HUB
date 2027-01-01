import SwiftUI
import HubNative

// The main chat of a project: its title, the threads it started and the work
// that came back from them.

/// A line that rises and turns towards what belongs to it.
struct HubThreadHook: Shape {
    func path(in rect: CGRect) -> Path {
        let turn = min(8, rect.width, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY + turn))
        path.addQuadCurve(to: CGPoint(x: rect.minX + turn, y: rect.midY), control: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// The same project always keeps its colour.
struct HubProjectIcon: View {
    let id: String
    let name: String
    var size: CGFloat = 36

    /// Its first letter, or the emoji its name starts with.
    private var letter: String { name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "#" }

    static func tint(_ id: String) -> Color {
        let tints = [HubTint.teal, HubTint.lilac, HubTint.blue, HubTint.warm]
        return tints[id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % tints.count]
    }

    var body: some View {
        let tint = Self.tint(id)
        Text(verbatim: letter).font(.system(size: size * 0.46, weight: .semibold, design: .rounded)).foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: size * (size > 60 ? 0.5 : 0.28), style: .continuous))
            .accessibilityHidden(true)
    }
}

/// How a piece of work stands.
struct HubThreadStateIcon: View {
    let state: HubThread.State

    var body: some View {
        Group {
            switch state {
            case .working: ProgressView().controlSize(.small)
            case .waiting: Image(systemName: "questionmark.circle.fill").foregroundStyle(HubTint.warm)
            case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(HubTint.down)
            case .idle: Image(systemName: "checkmark.circle.fill").foregroundStyle(HubTint.up.opacity(0.75))
            }
        }
        .font(.body)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// What a project's page and its main chat show of the work, kept between visits.
@MainActor
final class HubProjectWorkModel: ObservableObject {
    static let shared = HubProjectWorkModel()
    @Published private(set) var work: [String: HubProjectWork] = [:]
    private weak var api: HubConversationAPI?

    func load(_ api: HubConversationAPI, _ projectID: String) async {
        if self.api !== api { work = [:]; self.api = api }
        guard let value = try? await api.projectWork(projectID), self.api === api, !Task.isCancelled else { return }
        if work[projectID] != value { withAnimation(.easeInOut(duration: 0.2)) { work[projectID] = value } }
    }

    func made(in sessionID: String) -> [HubProjectWork.Made] {
        work.values.flatMap(\.made).filter { $0.sessionId == sessionID }.sorted { $0.at > $1.at }
    }
}

/// The project's name in its main chat, with what goes on right now. A tap
/// opens everything about the project.
@MainActor
struct HubLeadTitle: View {
    let api: HubConversationAPI
    let projectID: String
    let sessionID: String
    let name: String
    let answering: Bool
    @ObservedObject private var threads = HubThreadsModel.shared

    private struct Load: Equatable { let id: String; let answering: Bool; let working: Int }

    private var work: [HubThread] {
        (threads.threads ?? []).filter { $0.projectId == projectID && $0.sessionId != sessionID && !$0.archived }
    }

    var body: some View {
        let working = work.filter { $0.state == .working }.count, waiting = work.contains { $0.state == .waiting }
        HStack(spacing: 8) {
            HubProjectIcon(id: projectID, name: name, size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Group {
                    if answering { Text("Thinking it through") }
                    else if waiting { Text("Waiting for you").foregroundColor(HubTint.warm) }
                    else if working > 0 { Text(working == 1 ? "1 thread working" : "\(working) threads working") }
                    else { Text("Tasks and files") }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .task(id: projectID) { await threads.follow(api) { nil } }
        .task(id: Load(id: projectID, answering: answering, working: working)) { await HubProjectWorkModel.shared.load(api, projectID) }
    }
}

/// Over a reply: the thread whose work it presents.
@MainActor
struct HubThreadOriginLine: View {
    let sessionID: String
    let open: (HubConversationChoice) -> Void
    @ObservedObject private var threads = HubThreadsModel.shared

    var body: some View {
        let known = threads.threads?.first { $0.sessionId == sessionID }?.title ?? ""
        let title = known.isEmpty ? String(localized: "Finished work") : known
        Button { open(HubConversationChoice(sessionId: sessionID, title: title, updatedAt: 0)) } label: {
            HStack(spacing: 7) {
                HubThreadHook().stroke(HubWorkspacePalette.border.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: 16, height: 22).padding(.top, 10)
                Image(systemName: "bubble.left").font(.footnote)
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 8)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .padding(.bottom, -10)
        .accessibilityLabel("From \(title)")
        .accessibilityHint("Opens the thread.")
        .accessibilityIdentifier("hub.chat.origin")
    }
}

/// A piece of work the chat handed to a thread: how it stands, one tap away.
@MainActor
struct HubStartedThreadCard: View {
    let started: HubStartedThread
    let open: (HubConversationChoice) -> Void
    @ObservedObject private var threads = HubThreadsModel.shared
    @ObservedObject private var work = HubProjectWorkModel.shared

    var body: some View {
        let row = threads.threads?.first { $0.sessionId == started.sessionId }
        let made = work.made(in: started.sessionId).count
        // Not in the list yet: it began a moment ago.
        let state = row?.state ?? .working
        let title = [row?.title, started.title].compactMap { $0 }.first { !$0.isEmpty } ?? String(localized: "New thread")
        Button { open(HubConversationChoice(sessionId: started.sessionId, title: title, updatedAt: row?.updatedAt ?? 0)) } label: {
            HStack(spacing: 10) {
                HubThreadStateIcon(state: state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Group {
                        if state == .working, let doing = row?.doing { Text(HubToolWords.doing(doing)) }
                        else if let words = HubThreadWords.state(state) { Text(words.text).foregroundColor(words.color) }
                        else if let result = row?.line, row?.lineRole == "assistant", !result.isEmpty { Text(verbatim: result) }
                        else { Text("Done") }
                    }
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    if state != .working, made > 0 {
                        Label(made == 1 ? String(localized: "1 file made") : String(localized: "\(made) files made"), systemImage: "doc")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.chat.started.\(started.sessionId)")
    }
}

/// What a thread made, under the reply that presents it.
@MainActor
struct HubMadeByThread: View {
    let api: HubConversationAPI
    let projectID: String
    let sessionID: String
    @ObservedObject private var model = HubProjectWorkModel.shared

    var body: some View {
        let made = model.made(in: sessionID)
        if !made.isEmpty { HubMadeStrip(api: api, projectID: projectID, made: made) }
    }
}

/// The main chat of a project before anything was said in it.
struct HubLeadWelcome: View {
    let projectID: String
    let name: String

    var body: some View {
        VStack(spacing: 12) {
            HubProjectIcon(id: projectID, name: name, size: 64)
            Text(name).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text("Talk about anything in this project here. Bigger work gets its own thread, and the result comes back to this chat.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.chat.leadWelcome")
    }
}
