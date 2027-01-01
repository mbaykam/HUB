import SwiftUI
import HubNative

/// Everything that happens at a time or by itself: what is coming up, what
/// repeats, what HUB looks out for, and the birthdays, folded into one row. A
/// tap on a row opens its settings.
@MainActor
struct HubScheduleView: View {
    let api: HubConversationAPI
    var pushed = false
    var load: () async throws -> HubWorkspaceTasks
    let openChat: (HubConversationChoice) -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var heartbeatOpen = false
    @State private var olderOpen = false
    @State private var birthdaysOpen = false
    @State private var finishedOpen = false

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
                if let schedule = model.value, let list = model.list {
                    parts(list, schedule)
                } else if model.failed {
                    HubActionButton("Retry loading the schedule") { Task { await model.load() } }
                } else {
                    ProgressView("Loading the schedule…")
                }
            }
            .navigationTitle("Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a reminder or job")
                        .disabled(model.value == nil)
                }
            }
            .refreshable { await model.load() }
            .task {
                model.use(api)
                await model.load()
                if model.wantsNew { model.wantsNew = false; adding = model.value != nil }
            }
            .sheet(isPresented: $adding) {
                HubScheduleJobEditor(draft: HubScheduleDraft()) { await model.change($0.command()) }
            }
            .sheet(isPresented: $heartbeatOpen) {
                if let heartbeat = model.value?.heartbeat {
                    HubHeartbeatEditor(heartbeat: heartbeat) { await model.change($0) }
                }
            }
            .hubPage(isPresented: $olderOpen) { pushed in HubTasksView(load: load, api: api, openChat: openChat, pushed: pushed) }
        }
    }

    @ViewBuilder private func parts(_ list: HubScheduleList, _ schedule: HubSchedule) -> some View {
        if list.isEmpty {
            Text("Nothing scheduled. Ask \(HubAssistantName.current) in any chat (“remind me tomorrow at 9”) or tap + to add something.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if !list.coming.isEmpty {
            Section("Coming up") { ForEach(list.coming) { comingRow($0) } }
        }
        if !list.repeating.isEmpty {
            Section("Repeating") { ForEach(list.repeating) { repeatingRow($0) } }
        }
        Section("Watching") {
            ForEach(list.mail) { mailRow($0) }
            ForEach(list.watching) { watchingRow($0) }
            checklistRow(schedule.heartbeat)
            if schedule.heartbeat.last != nil, let id = schedule.heartbeat.id {
                NavigationLink { HubHeartbeatRunsPage(heartbeat: schedule.heartbeat, openChat: openChat) } label: {
                    HubScheduleRow(icon: "clock.arrow.circlepath", title: String(localized: "What your checklist did"),
                                   detail: schedule.heartbeat.error ?? schedule.heartbeat.last?.text ?? "", warning: schedule.heartbeat.error != nil)
                }
                .accessibilityIdentifier("hub.schedule.runs.\(id)")
            }
        }
        if !list.birthdays.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $birthdaysOpen) {
                    ForEach(list.birthdays) { birthdayRow($0) }
                } label: {
                    HubScheduleRow(icon: "gift", title: String(localized: "Birthdays"), detail: HubScheduleWords.birthdays(list.birthdays))
                }
                .accessibilityIdentifier("hub.schedule.birthdays")
            }
        }
        if !list.finished.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $finishedOpen) {
                    ForEach(list.finished) { job in
                        link(job) { HubScheduleRow(icon: job.isReminder ? "bell" : "checkmark.circle", title: job.name, detail: job.last?.text ?? "", trailing: job.last.map { HubScheduleWords.ago($0.at) }) }
                    }
                } label: {
                    HubScheduleRow(icon: "checkmark.circle", title: String(localized: "Finished"), detail: String(localized: "In the last three days"))
                }
                .accessibilityIdentifier("hub.schedule.finished")
            }
        }
        Section {
            Button { olderOpen = true } label: { HubScheduleRow(icon: "archivebox", title: String(localized: "Older goals and automations")) }
                .buttonStyle(.hub)
        }
    }

    // MARK: - Rows

    @ViewBuilder private func comingRow(_ item: HubScheduleList.Coming) -> some View {
        switch item {
        case .job(let job):
            link(job) {
                HubScheduleRow(icon: job.isReminder ? "bell" : "sparkles", title: job.name, detail: state(job) ?? kind(job),
                               trailing: job.nextDate.map { HubScheduleWords.day($0) }, warning: job.isFailing, dimmed: !job.enabled)
            }
        case .birthday(let birthday):
            NavigationLink { HubBirthdayView(id: birthday.id, openChat: openChat) } label: {
                HubScheduleRow(icon: "gift", title: birthday.title, detail: String(localized: "Reminder"),
                               trailing: HubScheduleWords.day(birthday.day, time: false))
            }
        }
    }

    private func repeatingRow(_ job: HubSchedule.Job) -> some View {
        let line = HubScheduleWords.joined([HubScheduleWords.rhythm(job.when), job.isReminder ? String(localized: "Reminder") : HubScheduleWords.runner(job)])
        return link(job) {
            HubScheduleRow(icon: job.isReminder ? "bell" : "repeat", title: job.name, detail: state(job) ?? line, warning: job.isFailing, dimmed: !job.enabled)
        }
    }

    private func watchingRow(_ job: HubSchedule.Job) -> some View {
        let line = HubScheduleWords.joined([HubScheduleWords.watch(job), job.isFailing || !job.enabled ? nil : HubScheduleWords.runner(job)])
        return link(job) { HubScheduleRow(icon: "eye", title: job.name, detail: line, warning: job.isFailing, dimmed: !job.enabled) }
    }

    private func mailRow(_ mail: HubSchedule.Mail) -> some View {
        NavigationLink { HubMailWaitView(id: mail.id, openChat: openChat) } label: {
            HubScheduleRow(icon: "envelope", title: mail.what, detail: HubScheduleWords.mail(mail))
        }
        .accessibilityIdentifier("hub.schedule.mail.\(mail.id)")
    }

    /// The regular check, which also stays quiet until something needs the user.
    private func checklistRow(_ heartbeat: HubSchedule.Heartbeat) -> some View {
        let hours = String(localized: "Every \(HubScheduleWords.interval(heartbeat.everyMinutes)), \(HubScheduleWords.clock(heartbeat.start)) to \(HubScheduleWords.clock(heartbeat.end))")
        return Button { heartbeatOpen = true } label: {
            HubScheduleRow(icon: "checklist", title: String(localized: "Your checklist"),
                           detail: heartbeat.checklist.isEmpty ? String(localized: "Off. Add things to check now and then") : heartbeat.enabled ? hours : String(localized: "Off"),
                           dimmed: !heartbeat.enabled)
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.schedule.heartbeat")
    }

    private func birthdayRow(_ birthday: HubScheduleList.Birthday) -> some View {
        NavigationLink { HubBirthdayView(id: birthday.id, openChat: openChat) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(birthday.title).lineLimit(2)
                Spacer(minLength: 0)
                Text(HubScheduleWords.day(birthday.day, time: false)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityIdentifier("hub.schedule.birthday.\(birthday.title)")
    }

    private func kind(_ job: HubSchedule.Job) -> String {
        job.isReminder ? String(localized: "Reminder") : String(localized: "\(HubAssistantName.current) does it")
    }

    /// What is out of the ordinary; nil when it simply goes on.
    private func state(_ job: HubSchedule.Job) -> String? {
        if job.isFailing { return HubScheduleWords.failure(job) }
        if !job.enabled { return String(localized: "Paused") }
        return job.isWaiting ? String(localized: "Waits until its model can be used again") : nil
    }

    private func link<Label: View>(_ job: HubSchedule.Job, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink { HubScheduleItemView(id: job.id, openChat: openChat) } label: { label() }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { Task { await model.change(["action": "delete", "id": job.id]) } } label: { SwiftUI.Label("Delete", systemImage: "trash") }.tint(.red)
                if job.state != "completed" {
                    Button { Task { await model.change(["action": job.enabled ? "pause" : "resume", "id": job.id]) } } label: {
                        SwiftUI.Label(job.enabled ? "Pause" : "Resume", systemImage: job.enabled ? "pause" : "play")
                    }
                    .tint(.gray)
                }
            }
            .accessibilityIdentifier("hub.schedule.job.\(job.id)")
    }
}

/// One line of the schedule: what it is, a few words under it, and when.
struct HubScheduleRow: View {
    let icon: String
    let title: String
    var detail = ""
    var trailing: String?
    var warning = false
    var dimmed = false
    /// With very large type the time goes below, or no room is left for the name.
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: warning ? "exclamationmark.triangle" : icon)
                .foregroundStyle(warning ? HubTint.warm : dimmed ? HubWorkspacePalette.muted : HubWorkspacePalette.icon)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(dimmed ? HubWorkspacePalette.muted : Color.primary).lineLimit(2)
                if type.isAccessibilitySize, let trailing { Text(trailing).font(.subheadline).foregroundStyle(.secondary) }
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(warning ? HubTint.warm : Color.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if !type.isAccessibilitySize, let trailing { Text(trailing).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
