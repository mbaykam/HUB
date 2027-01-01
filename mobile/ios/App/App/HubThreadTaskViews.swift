import SwiftUI
import HubNative

// A project's thread as a piece of work: how it stands and what it made on
// top, and a way to close it at the end.

/// Over a thread's messages: its name, how it stands and its files.
@MainActor
struct HubTaskHeader: View {
    let api: HubConversationAPI
    let projectID: String
    let sessionID: String
    let title: String
    let running: Bool
    @ObservedObject private var threads = HubThreadsModel.shared
    @ObservedObject private var work = HubProjectWorkModel.shared

    var body: some View {
        let row = threads.threads?.first { $0.sessionId == sessionID }
        let state: HubThread.State = running ? .working : row?.state ?? .idle, made = work.made(in: sessionID)
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                HubThreadStateIcon(state: state)
                Text(HubThreadWords.standing(state, doing: row?.doing, resolved: row?.resolved == true))
                    .font(.subheadline).foregroundStyle(HubThreadWords.state(state)?.color ?? .secondary)
            }
            if !made.isEmpty { HubMadeStrip(api: api, projectID: projectID, made: made).padding(.horizontal, -16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.thread.header")
        .task(id: "\(projectID)/\(running)") { await work.load(api, projectID) }
    }
}

/// Above the message box of a thread that has finished: only the user closes
/// work. Once closed it leads back to the list; a new message opens it again.
@MainActor
struct HubTaskEnd: View {
    let sessionID: String
    let toList: () -> Void
    @ObservedObject private var threads = HubThreadsModel.shared
    @State private var closing = false

    var body: some View {
        if threads.complete, let row = threads.threads?.first(where: { $0.sessionId == sessionID }), row.state != .working {
            HStack(spacing: 10) {
                if row.resolved {
                    Label("All done", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium)).foregroundStyle(HubTint.up)
                    Button("Reopen") { change(false) }.font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
                        .accessibilityIdentifier("hub.thread.reopen")
                    Spacer(minLength: 0)
                    Button(action: toList) { pill("Back to the list", icon: nil) }.accessibilityIdentifier("hub.thread.list")
                } else {
                    Spacer(minLength: 0)
                    Button { change(true) } label: { pill("Mark as done", icon: "checkmark") }
                        .accessibilityIdentifier("hub.thread.done")
                }
            }
            .buttonStyle(.hub)
            .disabled(closing)
            .padding(.horizontal, 4)
            .transition(.opacity)
        }
    }

    private func pill(_ title: LocalizedStringKey, icon: String?) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
            Text(title).font(.subheadline.weight(.medium))
        }
        .foregroundStyle(HubWorkspacePalette.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(HubWorkspacePalette.accent.opacity(0.12), in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func change(_ resolved: Bool) {
        closing = true
        Task {
            await threads.change(.resolve(sessionID, resolved))
            closing = false
        }
    }
}

/// Threads the user started on the project, until their result is back. Those
/// the chat started itself have their card under the message that did so.
@MainActor
struct HubStartedByUser: View {
    let projectID: String
    let open: (HubConversationChoice) -> Void
    @ObservedObject private var threads = HubThreadsModel.shared

    private var rows: [HubThread] {
        let all: [HubThread] = threads.threads ?? []
        let mine = all.filter { (row: HubThread) -> Bool in row.started && row.projectId == projectID && !row.archived }
        return mine.sorted { (a: HubThread, b: HubThread) -> Bool in a.updatedAt < b.updatedAt }
    }

    var body: some View {
        ForEach(rows) { row in
            HubStartedThreadCard(started: HubStartedThread(sessionId: row.sessionId, title: row.title), open: open)
        }
    }
}
