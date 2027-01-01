import SwiftUI
import HubNative

/// The programs on the PC that a job names, each with the user's answer.
@MainActor
struct HubScheduleScripts: View {
    let jobID: String
    let scripts: [HubSchedule.Script]
    @ObservedObject private var model = HubScheduleModel.shared

    var body: some View {
        Section {
            ForEach(scripts) { script in row(script) }
        } header: {
            Text("Scripts on your PC")
        } footer: {
            Text("It runs only the ones you allow.").foregroundStyle(.secondary)
        }
    }

    private func row(_ script: HubSchedule.Script) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(script.name).font(.body)
            Text(script.path).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            if script.waits {
                HStack(spacing: 12) {
                    HubAnswerButton(title: "Allow", tint: HubTint.up) { decide(script, true) }
                    HubAnswerButton(title: "Deny", tint: .secondary) { decide(script, false) }
                }
            } else {
                Toggle("Allowed", isOn: Binding(get: { script.approved != nil }, set: { decide(script, $0) }))
                    .font(.subheadline)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.schedule.script.\(script.name)")
    }

    private func decide(_ script: HubSchedule.Script, _ approve: Bool) {
        Task { await model.change(["action": "script", "id": jobID, "path": script.path, "approve": approve]) }
    }
}

/// A small yes or no.
struct HubAnswerButton: View {
    let title: LocalizedStringKey
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal, 16).frame(minHeight: 36)
                .background(tint.opacity(0.13), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.hub)
    }
}

/// When it ran, what it did and what came of it.
@MainActor
struct HubScheduleHistoryPage: View {
    let jobID: String
    let title: String
    let openChat: (HubConversationChoice) -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @State private var runs: [HubScheduleHistory.Run]?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        HubList {
            if let runs {
                ForEach(runs) { run in row(run) }
                if runs.isEmpty { Text("It has not run yet.").foregroundStyle(.secondary) }
            } else if failed {
                Text("Could not load the history. Check that HUB is online.").font(.subheadline).foregroundStyle(.secondary)
                HubActionButton("Retry") { failed = false; attempt += 1 }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Loading history")
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        guard let api = model.api else { failed = true; return }
        do { runs = try await api.scheduleHistory(jobID).runs } catch { if !Task.isCancelled { failed = runs == nil } }
    }

    @ViewBuilder private func row(_ run: HubScheduleHistory.Run) -> some View {
        if let session = run.sessionId {
            Button { openChat(HubConversationChoice(sessionId: session, title: title, updatedAt: 0)) } label: { content(run) }
                .buttonStyle(.hub)
                .accessibilityHint("Opens its chat")
        } else { content(run) }
    }

    private func content(_ run: HubScheduleHistory.Run) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: run.failed ? "exclamationmark.circle.fill" : run.running ? "circle.dotted" : run.quiet == true ? "checkmark.circle" : "bubble.left.fill")
                .foregroundStyle(run.failed ? HubTint.warm : run.quiet == true ? Color.secondary : HubWorkspacePalette.accent)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(run.outcome).font(.body).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                if !run.work.isEmpty { Text(run.work).font(.subheadline).foregroundStyle(.secondary) }
                Text(when(run)).font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func when(_ run: HubScheduleHistory.Run) -> String {
        let at = HubScheduleWords.day(Date(timeIntervalSince1970: run.at / 1_000))
        guard let seconds = run.seconds, seconds > 0 else { return at }
        return at + " · " + (seconds < 60 ? String(localized: "\(seconds) s") : String(localized: "\(Int((Double(seconds) / 60).rounded())) min"))
    }
}

/// The regular check: its scripts and its history, behind its settings.
@MainActor
struct HubHeartbeatRunsPage: View {
    let heartbeat: HubSchedule.Heartbeat
    let openChat: (HubConversationChoice) -> Void

    var body: some View {
        if let id = heartbeat.id {
            HubList {
                if let scripts = heartbeat.scripts, !scripts.isEmpty { HubScheduleScripts(jobID: id, scripts: scripts) }
                if let error = heartbeat.error { Section("Last time") { Text(error).foregroundStyle(HubTint.warm) } }
                Section {
                    NavigationLink { HubScheduleHistoryPage(jobID: id, title: String(localized: "Your checklist"), openChat: openChat) } label: { Text("History") }
                        .accessibilityIdentifier("hub.schedule.history")
                }
                Section("What it checks") { Text(heartbeat.checklist).font(.subheadline).textSelection(.enabled) }
            }
            .navigationTitle("Your checklist")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// One thing on the schedule, opened from a notification or from what needs
/// the user: a reminder in full, a job, or the regular check.
@MainActor
struct HubJobOpenView: View {
    let api: HubConversationAPI
    let jobID: String
    var pushed = false
    let openChat: (HubConversationChoice) -> Void
    let openSchedule: () -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @Environment(\.dismiss) private var dismiss

    private var job: HubSchedule.Job? { model.value?.jobs.first { $0.id == jobID } }

    var body: some View {
        Group {
            if let job, !job.isReminder {
                framed { HubScheduleItemView(id: job.id, openChat: openChat) }
            } else if let heartbeat = model.value?.heartbeat, heartbeat.id == jobID {
                framed { HubHeartbeatRunsPage(heartbeat: heartbeat, openChat: openChat) }
            } else {
                HubReminderView(api: api, jobID: jobID, pushed: pushed, openChat: openChat, openSchedule: openSchedule)
            }
        }
        .task {
            model.use(api)
            await model.load()
        }
    }

    private func framed<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        HubNavigation(pushed: pushed) {
            content().toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } } }
        }
    }
}
