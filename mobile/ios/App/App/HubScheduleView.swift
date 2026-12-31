import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// One scheduled reminder in full, opened from its notification. The banner
/// cuts a long reminder short, and a reminder is not a calendar entry, so the
/// agenda had nothing to show for it.
@MainActor
struct HubReminderView: View {
    let api: HubConversationAPI
    let jobID: String
    var pushed = false
    let openChat: (HubConversationChoice) -> Void
    let openSchedule: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var job: HubSchedule.Job?
    @State private var missing = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let job {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(job.name, systemImage: "bell").font(.headline)
                            Text(HubScheduleWords.when(job)).font(.caption).foregroundStyle(.secondary)
                            Text(job.text)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        }
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("hub.reminder.text")
                    }
                    Section {
                        if let session = job.sourceSessionId {
                            Button {
                                openChat(HubConversationChoice(sessionId: session, title: job.name, updatedAt: 0))
                            } label: { Label("Open the chat it was set in", systemImage: "text.bubble") }
                        }
                        Button { openSchedule() } label: { Label("Open Schedule", systemImage: "clock") }
                    }
                } else if missing {
                    Text("This reminder is no longer listed. HUB keeps a sent reminder for three days, and a deleted one is gone.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { openSchedule() } label: { Label("Open Schedule", systemImage: "clock") }
                } else if failed {
                    Text("Could not load the reminder. Check that HUB is online.").font(.subheadline).foregroundStyle(.secondary)
                    HubActionButton("Retry") { failed = false; attempt += 1 }
                } else {
                    ProgressView("Loading the reminder…")
                }
            }
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
            }
            .task(id: attempt) {
                do {
                    let schedule = try await api.schedule()
                    guard !Task.isCancelled else { return }
                    job = schedule.jobs.first { $0.id == jobID }
                    missing = job == nil
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }
}

/// Add or change one reminder or job.
@MainActor
struct HubScheduleJobEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: HubScheduleDraft
    let save: (HubScheduleDraft) async -> Bool
    @State private var saving = false

    var body: some View {
        NavigationView {
            HubForm {
                Section {
                    Picker("Kind", selection: $draft.kind) {
                        Text("Reminder").tag(HubScheduleDraft.Kind.reminder)
                        Text("\(HubAssistantName.current) does it").tag(HubScheduleDraft.Kind.task)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(draft.kind == .reminder
                         ? "At the time, your phone gets this text as a notification."
                         : "At the time, \(HubAssistantName.current) does this in the background and tells you only if something needs you.")
                }
                Section {
                    TextField("Name", text: $draft.name, prompt: Text.hint("Name"))
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 90)
                        .accessibilityLabel(draft.kind == .reminder ? "Reminder text" : "What \(HubAssistantName.current) should do")
                } header: { Text(draft.kind == .reminder ? "Reminder" : "What \(HubAssistantName.current) should do") }
                HubScheduleWhenFields(draft: $draft)
            }
            .disabled(saving)
            .navigationTitle(draft.id == nil ? "New" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            if await save(draft) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(!draft.isValid || saving)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// When something happens: once, or again and again.
@MainActor
struct HubScheduleWhenFields: View {
    @Binding var draft: HubScheduleDraft

    static let everyChoices = [15, 30, 60, 120, 240, 480, 720, 1_440, 10_080]

    var body: some View {
        Section("When") {
            Picker("Repeat", selection: $draft.repeats) {
                Text("Once").tag(HubScheduleDraft.Repeat.once)
                Text("Daily").tag(HubScheduleDraft.Repeat.daily)
                Text("Monthly").tag(HubScheduleDraft.Repeat.monthly)
                Text("Yearly").tag(HubScheduleDraft.Repeat.yearly)
                Text("Every…").tag(HubScheduleDraft.Repeat.every)
            }
            .pickerStyle(.menu)
            switch draft.repeats {
            case .once:
                DatePicker("Date and time", selection: $draft.at, in: Date()..., displayedComponents: [.date, .hourAndMinute])
            case .daily:
                DatePicker("Time", selection: $draft.at, displayedComponents: .hourAndMinute)
                dayPicker
            case .monthly, .yearly:
                DatePicker(draft.repeats == .yearly ? "Day of the year" : "Day of the month",
                           selection: $draft.at, displayedComponents: [.date, .hourAndMinute])
            case .every:
                Picker("Every", selection: $draft.everyMinutes) {
                    ForEach(Self.choices(with: draft.everyMinutes), id: \.self) { Text(HubScheduleWords.interval($0)).tag($0) }
                }
            }
        }
    }

    /// The usual ones, and the one it has now.
    static func choices(with current: Int) -> [Int] { Set(everyChoices + [current]).sorted() }

    private var dayPicker: some View {
        let names = Calendar.current.veryShortWeekdaySymbols
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { day in
                let on = draft.days.contains(day)
                Button {
                    if on { draft.days.remove(day) } else { draft.days.insert(day) }
                } label: {
                    Text(names.indices.contains(day) ? names[day] : "\(day)")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? HubWorkspacePalette.accent.opacity(0.25) : HubWorkspacePalette.border.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.hub)
                .accessibilityLabel(Calendar.current.weekdaySymbols.indices.contains(day) ? Calendar.current.weekdaySymbols[day] : "\(day)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The heartbeat: how often, between which hours, and what to check.
@MainActor
struct HubHeartbeatEditor: View {
    @Environment(\.dismiss) private var dismiss
    let save: ([String: Any]) async -> Bool
    @State private var enabled: Bool
    @State private var every: Int
    @State private var start: Date
    @State private var end: Date
    @State private var checklist: String
    @State private var saving = false

    private static let everyChoices = [30, 60, 120, 240, 480]

    init(heartbeat: HubSchedule.Heartbeat, save: @escaping ([String: Any]) async -> Bool) {
        self.save = save
        _enabled = State(initialValue: heartbeat.enabled || heartbeat.checklist.isEmpty)
        _every = State(initialValue: Self.everyChoices.contains(heartbeat.everyMinutes) ? heartbeat.everyMinutes : 60)
        _start = State(initialValue: Self.time(heartbeat.start) ?? Self.time("08:00")!)
        _end = State(initialValue: Self.time(heartbeat.end) ?? Self.time("23:00")!)
        _checklist = State(initialValue: heartbeat.checklist)
    }

    var body: some View {
        NavigationView {
            HubForm {
                Section {
                    Toggle("Heartbeat on", isOn: $enabled)
                    Picker("Check every", selection: $every) {
                        ForEach(Self.everyChoices, id: \.self) { Text(HubScheduleWords.interval($0)).tag($0) }
                    }
                    DatePicker("From", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: $end, displayedComponents: .hourAndMinute)
                } footer: {
                    Text("Outside these hours HUB does not check at all.").foregroundStyle(.secondary)
                }
                Section {
                    TextEditor(text: $checklist).frame(minHeight: 140).accessibilityLabel("Things to check")
                } header: {
                    Text("Things to check")
                } footer: {
                    Text("One per line, for example \"anything due today in my planner I haven't done\". HUB stays quiet when there is nothing to tell you.").foregroundStyle(.secondary)
                }
            }
            .disabled(saving)
            .navigationTitle("Regular check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        let list = checklist.trimmingCharacters(in: .whitespacesAndNewlines)
                        let command: [String: Any] = ["action": "heartbeat", "heartbeat": [
                            "enabled": enabled && !list.isEmpty, "everyMinutes": every,
                            "start": Self.text(start), "end": Self.text(end), "checklist": list,
                            "timezone": TimeZone.current.identifier]]
                        Task {
                            if await save(command) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving || Self.text(start) == Self.text(end))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private static func time(_ text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    private static func text(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

@MainActor
struct HubTasksView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: HubWorkspaceTasks?
    @State private var failed = false
    @State private var attempt = 0
    @State private var changing = false
    @State private var changeError = false
    @State private var pending: PendingAction?
    @State private var taskEditor: TaskEdit?
    @State private var exportingOutput = false
    @State private var output: HubWorkspaceTask.OutputFile?
    @State private var outputError: String?
    @State private var loadingOutput: String?
    var load: () async throws -> HubWorkspaceTasks
    let api: HubConversationAPI
    let openChat: (HubConversationChoice) -> Void
    var pushed = false

    private struct PendingAction {
        let action: HubWorkspaceTaskAction
        let label: String
        let task: HubWorkspaceTask
        let routine: Bool
        var approvalID: String?
        var approvalDescription: String?
    }

    private struct TaskEdit: Identifiable {
        let id = UUID()
        let taskID: String?
        let routine: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pushed {
                HStack {
                    Text("Tasks").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }
                }
            }
            if let tasks {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        taskSection("Goals", tasks.goals, routine: false)
                        taskSection("Routines", tasks.routines, routine: true)
                    }
                }
                HubActionButton("Refresh") { attempt += 1 }
                if let outputError { Text(outputError).font(.footnote).foregroundStyle(.secondary) }
                if changeError { Text("Could not confirm the change. Refresh the task before trying again.").font(.footnote) }
            } else if failed {
                HubActionButton("Retry loading tasks") { failed = false; attempt += 1 }
            } else {
                ProgressView("Loading tasks…")
            }
        }
        .task(id: attempt) {
            do {
                let result = try await load()
                if !Task.isCancelled { tasks = result; failed = false }
            } catch {
                if !Task.isCancelled { tasks = nil; failed = true }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .hubBackdrop()
        .navigationTitle("Tasks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $taskEditor) { edit in
            if edit.routine {
                HubRoutineEditorView(api: api, id: edit.taskID, goals: tasks?.goals ?? []) { attempt += 1 }
            } else {
                HubGoalEditorView(api: api, id: edit.taskID) { attempt += 1 }
            }
        }
        .fileExporter(isPresented: $exportingOutput, document: output.map { HubFileDocument(bytes: $0.data) },
                      contentType: output.flatMap { UTType(filenameExtension: ($0.name as NSString).pathExtension) } ?? .data,
                      defaultFilename: output?.name, onCompletion: { result in
            output = nil
            if case .failure = result { outputError = "Could not save the file to the chosen location." }
        })
        .confirmationDialog(pending?.label ?? "Confirm task action",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { command in
            Button(command.label, role: destructive(command.action) ? .destructive : nil) {
                Task { await change(command) }
            }
        } message: { command in
            Text(command.approvalDescription ?? command.task.title)
        }
    }

    private func taskSection(_ title: String, _ items: [HubWorkspaceTask], routine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { taskEditor = TaskEdit(taskID: nil, routine: routine) } label: {
                    Label(routine ? "New routine" : "New goal", systemImage: "plus").frame(minHeight: 44)
                }
            }
            let visible = items.filter { $0.state != "archived" }.sorted { $0.updatedAt > $1.updatedAt }
            if visible.isEmpty { Text("No \(title.lowercased())").foregroundStyle(.secondary) }
            ForEach(visible) { task in
                DisclosureGroup {
                    if let detail = task.objective ?? task.prompt { Text(detail).textSelection(.enabled) }
                    if let reason = task.reason ?? task.lastError { Text(reason).font(.footnote).foregroundStyle(.secondary) }
                    if let nextAt = task.nextAt, task.state == "active" {
                        Text(Date(timeIntervalSince1970: nextAt / 1_000).formatted()).foregroundStyle(.secondary)
                    }
                    taskDetails(task, routine: routine)
                    taskActions(task, routine: routine)
                    if (routine ? !["running", "checking"].contains(task.status) : !["stopped", "archived"].contains(task.state)) {
                        Button(routine ? "Edit routine" : "Edit goal") {
                            taskEditor = TaskEdit(taskID: task.id, routine: routine)
                        }
                        .frame(minHeight: 44)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title).font(.body.weight(.medium))
                        HStack(spacing: 6) {
                            Circle().fill(hubTaskStatusColor(task.status)).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text(hubTaskStatusLabel(task.status)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                Divider()
            }
        }
    }

    @ViewBuilder private func taskDetails(_ task: HubWorkspaceTask, routine: Bool) -> some View {
        if let checkpoint = task.checkpoint {
            DisclosureGroup("Checkpoint") {
                Text(checkpoint.summary).textSelection(.enabled)
                Text(checkpoint.nextAction).font(.footnote)
                if let result = checkpoint.result { Text(result).textSelection(.enabled) }
            }
        }
        if let plan = task.plan, !plan.isEmpty {
            DisclosureGroup("Milestones") {
                ForEach(plan) { step in
                    Label(step.title, systemImage: step.status == "done" ? "checkmark.circle" : "circle")
                }
            }
        }
        if let evidence = task.evidence, !evidence.isEmpty {
            DisclosureGroup("Evidence & output") {
                ForEach(evidence.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.label).font(.subheadline.weight(.semibold))
                        Text(Date(timeIntervalSince1970: entry.at / 1_000).formatted()).font(.caption).foregroundStyle(.secondary)
                        Text(entry.detail).textSelection(.enabled)
                        if entry.kind == "file", entry.sha256 != nil {
                            Button(loadingOutput == entry.id ? "Preparing file…" : "Save to Files") {
                                Task { await saveOutput(task, evidence: entry) }
                            }
                            .disabled(loadingOutput != nil || exportingOutput)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        if let runs = task.runs ?? task.rounds, !runs.isEmpty {
            DisclosureGroup("Runs") {
                ForEach(Array(runs.suffix(20).reversed())) { run in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(run.status.capitalized).font(.subheadline.bold())
                        Text(Date(timeIntervalSince1970: run.at / 1000).formatted()).font(.caption)
                        Text("Estimated cost $\(run.estimatedCost, specifier: "%.4f")").font(.caption)
                        if let detail = run.result ?? run.summary ?? run.error {
                            Text(detail).lineLimit(4)
                        }
                        HubActionButton("Open work session") {
                            openChat(HubConversationChoice(sessionId: run.sessionId, title: task.title, updatedAt: run.at))
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        if !routine, let approvals = task.approvals?.filter({ $0.status == "pending" }), !approvals.isEmpty {
            DisclosureGroup("Pending approvals") {
                ForEach(approvals) { approval in
                    Text(approval.description)
                    Text(approval.tool).font(.caption)
                    if let arguments = approval.arguments, !arguments.displayText.isEmpty {
                        Text(arguments.displayText).font(.footnote.monospaced()).textSelection(.enabled)
                        taskAction("Approve once", action: .approve, task: task, routine: false, approval: approval)
                    }
                    taskAction("Deny request", action: .deny, task: task, routine: false, approval: approval)
                }
            }
        }
    }

    private func saveOutput(_ task: HubWorkspaceTask, evidence: HubWorkspaceTask.Evidence) async {
        guard loadingOutput == nil, !exportingOutput else { return }
        output = nil
        loadingOutput = evidence.id
        outputError = nil
        defer { loadingOutput = nil }
        do {
            output = try await api.workspaceTaskOutput(goalID: task.id, evidence: evidence)
            exportingOutput = true
        } catch {
            outputError = "Could not retrieve the verified file. Refresh the goal and try again."
        }
    }

    @ViewBuilder private func taskActions(_ task: HubWorkspaceTask, routine: Bool) -> some View {
        if task.state == "active" { taskAction("Pause", action: .pause, task: task, routine: routine) }
        if task.state == "paused" { taskAction("Resume", action: .resume, task: task, routine: routine) }
        if task.status == "waiting-credit" {
            taskAction("Credits restored", action: .resumeCredit, task: task, routine: routine)
        }
        if routine {
            if task.state != "cancelled" {
                taskAction("Run once", action: .runOnce, task: task, routine: true)
                taskAction("Cancel routine", action: .cancel, task: task, routine: true)
            }
        } else {
            if task.state == "draft" { taskAction("Start goal", action: .start, task: task, routine: false) }
            if ["active", "paused", "draft"].contains(task.state) {
                taskAction("Stop goal", action: .stop, task: task, routine: false)
            }
            if ["completed", "stopped"].contains(task.state) {
                taskAction("Archive goal", action: .archive, task: task, routine: false)
            }
            if task.status == "needs-approval", task.approvals?.contains(where: { $0.status == "pending" }) != true {
                taskAction("Accept result", action: .acceptResult, task: task, routine: false)
            }
        }
    }

    private func taskAction(_ label: String, action: HubWorkspaceTaskAction, task: HubWorkspaceTask,
                            routine: Bool, approval: HubWorkspaceTask.Approval? = nil) -> some View {
        Button(label) {
            let command = PendingAction(action: action, label: label, task: task, routine: routine,
                                        approvalID: approval?.id, approvalDescription: approval?.description)
            if action == .pause { Task { await change(command) } }
            else { pending = command }
        }
        .disabled(changing || (routine ? tasks?.routinesRevision : task.revision) == nil)
    }

    private func destructive(_ action: HubWorkspaceTaskAction) -> Bool {
        [.stop, .archive, .cancel, .deny].contains(action)
    }

    private func change(_ command: PendingAction) async {
        guard !changing, let revision = command.routine ? tasks?.routinesRevision : command.task.revision else { return }
        changing = true
        changeError = false
        defer { changing = false }
        do {
            try await api.changeWorkspaceTask(command.action, id: command.task.id, revision: revision,
                                              routine: command.routine, approvalID: command.approvalID)
        }
        catch { changeError = true }
        attempt += 1
    }
}
