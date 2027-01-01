import SwiftUI
import HubNative

/// The threads of a project on its page: what needs a look with what it made,
/// then the other open ones. Done ones have a page of their own.
@MainActor
struct HubProjectTaskList: View {
    let api: HubConversationAPI
    let projectID: String
    let tasks: HubProjectTasks
    let loaded: Bool
    let reachable: Bool
    let searching: Bool
    let row: (HubThread) -> HubThreadRow
    @ObservedObject var work = HubProjectWorkModel.shared
    @State private var all = false

    private static let shown = 5

    var body: some View {
        if !loaded {
            Section {
                if reachable { ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Loading tasks") }
                else { Text("Could not load the tasks. They show up when your PC is reachable.").foregroundStyle(.secondary) }
            }
        } else if searching {
            Section {
                ForEach(tasks.important + tasks.open + tasks.resolved) { row($0) }
                if tasks.isEmpty { Text("No thread with these words.").foregroundStyle(.secondary) }
            }
        } else if tasks.isEmpty {
            Section {
                Text("Nothing here yet. Start a thread, or ask for something in the chat.").foregroundStyle(.secondary)
            } header: { Text("Tasks") }
        } else {
            Section {
                ForEach(tasks.important) { thread in
                    row(thread)
                    let made = work.made(in: thread.sessionId)
                    if !made.isEmpty {
                        HubMadeStrip(api: api, projectID: projectID, made: Array(made.prefix(4)))
                            .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 8, trailing: 0))
                            .listRowSeparator(.hidden, edges: .top)
                    }
                }
                if tasks.important.isEmpty {
                    Label("All quiet", systemImage: "checkmark.circle").foregroundStyle(.secondary).frame(minHeight: 44)
                        .accessibilityIdentifier("hub.project.quiet")
                }
            } header: { Text("Important") }
            if !tasks.open.isEmpty {
                Section {
                    ForEach(all ? tasks.open : Array(tasks.open.prefix(Self.shown))) { row($0) }
                    if tasks.open.count > Self.shown {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { all.toggle() } } label: {
                            Text(all ? "Show fewer" : "Show all \(tasks.open.count)").font(.subheadline.weight(.medium))
                                .foregroundStyle(HubWorkspacePalette.accent).frame(minHeight: 36)
                        }
                        .accessibilityIdentifier("hub.project.allTasks")
                    }
                } header: { Text("All tasks · \(tasks.open.count)") }
            }
            if !tasks.resolved.isEmpty {
                Section {
                    NavigationLink {
                        HubList { ForEach(tasks.resolved) { row($0) } }
                            .navigationTitle("Resolved")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        HStack {
                            Label("Resolved", systemImage: "checkmark.circle")
                            Spacer()
                            Text("\(tasks.resolved.count)").foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("hub.project.resolved")
                }
            }
        }
    }
}

/// Jobs that were asked for in a chat of this project.
@MainActor
struct HubProjectJobsPage: View {
    let jobs: [HubSchedule.Job]
    let openChat: (HubConversationChoice) -> Void

    static func jobs(_ schedule: HubSchedule?, in sessions: Set<String>) -> [HubSchedule.Job] {
        (schedule?.jobs ?? []).filter { job in (job.askedIn ?? job.sourceSessionId).map(sessions.contains) ?? false }
    }

    var body: some View {
        HubList {
            ForEach(jobs) { job in
                NavigationLink { HubScheduleItemView(id: job.id, openChat: openChat) } label: {
                    HubScheduleRow(icon: job.isReminder ? "bell" : job.watching == true ? "eye" : "repeat", title: job.name,
                                   detail: HubScheduleWords.when(job), warning: job.isFailing, dimmed: !job.enabled)
                }
            }
        }
        .navigationTitle("Scheduled jobs")
        .navigationBarTitleDisplayMode(.inline)
    }
}
