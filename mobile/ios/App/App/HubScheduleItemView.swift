import SwiftUI
import HubNative

/// One thing on the schedule: what came of it last time, its settings, and
/// what can be done with it now. A reminder has only its text and its time.
@MainActor
struct HubScheduleItemView: View {
    let id: String
    let openChat: (HubConversationChoice) -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var names: [String: String] = [:]
    @State private var editing = false
    @State private var deleting = false

    private var job: HubSchedule.Job? { model.value?.jobs.first { $0.id == id } }

    var body: some View {
        HubList {
            if let job {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
                if !job.isReminder || job.isFailing { result(job) }
                if let scripts = job.scripts, !scripts.isEmpty { HubScheduleScripts(jobID: id, scripts: scripts) }
                if model.hasSettings { settings(job) } else { older(job) }
                actions(job)
            } else {
                Text("This is no longer on the schedule.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .disabled(model.busy)
        .navigationTitle(job?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard names.isEmpty, let api = model.api else { return }
            var catalog: HubModelCatalog? = await api.savedInBackground(.models)
            if catalog == nil { catalog = try? await api.modelCatalog() }
            names = Dictionary((catalog?.models ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
        .sheet(isPresented: $editing) {
            if let job { HubScheduleJobEditor(draft: HubScheduleDraft(job)) { await model.change($0.command()) } }
        }
        .confirmationDialog(job?.isReminder == true ? "Delete this reminder?" : "Delete this?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { if await model.change(["action": "delete", "id": id]) { dismiss() } }
            }
        }
    }

    // MARK: - What came of it

    @ViewBuilder private func result(_ job: HubSchedule.Job) -> some View {
        Section {
            if let session = job.sessionId {
                Button { openChat(HubConversationChoice(sessionId: session, title: job.name, updatedAt: 0)) } label: { resultRow(job, opens: true) }
                    .buttonStyle(.hub)
                    .accessibilityHint("Opens its chat")
                    .accessibilityIdentifier("hub.schedule.result")
            } else { resultRow(job, opens: false) }
            if job.last != nil, !job.isReminder {
                NavigationLink { HubScheduleHistoryPage(jobID: id, title: job.name, openChat: openChat) } label: { Text("History") }
                    .accessibilityIdentifier("hub.schedule.history")
            }
        } header: { Text(job.isWatching ? "Last check" : "Last time") }
    }

    private func resultRow(_ job: HubSchedule.Job, opens: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(outcome(job)).font(.body).foregroundStyle(job.isFailing ? HubTint.warm : Color.primary)
                    .lineLimit(6).fixedSize(horizontal: false, vertical: true)
                if let change = job.last?.switched {
                    let named = change.named(names)
                    Text("\(named.to) did it. \(named.reason()).").font(.subheadline).foregroundStyle(.secondary)
                }
                if let at = [job.last?.at, job.checkedAt].compactMap({ $0 }).max() {
                    Text(HubScheduleWords.ago(at)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.muted).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
    }

    private func outcome(_ job: HubSchedule.Job) -> String {
        if job.isFailing || job.isWaiting { return job.error ?? job.last?.text ?? String(localized: "It did not work, and HUB does not know why.") }
        if job.last?.status == "running" || ["running", "checking"].contains(job.status) { return String(localized: "Working on it now") }
        if let last = job.last, last.at >= (job.checkedAt ?? 0) || job.when.kind != "other" { return last.text ?? last.status }
        return job.checkedAt == nil ? String(localized: "Not yet") : String(localized: "Nothing changed on the page.")
    }

    // MARK: - Settings

    @ViewBuilder private func settings(_ job: HubSchedule.Job) -> some View {
        Section("Settings") {
            NavigationLink {
                HubScheduleTextPage(title: job.isReminder ? "Text" : "What to do", hint: job.isReminder ? "What should the reminder say?" : "What should \(HubAssistantName.current) do?",
                                    text: job.text, name: job.name) { name, text in await model.set(id, ["name": name, "text": text]) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.isReminder ? "Text" : "What to do")
                    Text(job.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .accessibilityIdentifier("hub.schedule.text")
            if let watch = job.watch { page(watch) }
            if job.when.kind == "every" || job.watch != nil { often(job) } else if job.when.kind != "other" { time(job) }
            if !job.isReminder {
                NavigationLink { HubScheduleRunnerView(id: id) } label: {
                    value("Runs on", HubScheduleWords.runner(job, names: names) ?? "", under: runnerModel(job))
                }
                .accessibilityIdentifier("hub.schedule.runner")
                NavigationLink {
                    HubScheduleTextPage(title: "Tell me when", hint: "For example: only when it is under 30,000",
                                        footer: "Leave it empty to let \(HubAssistantName.current) judge what is worth a message.", text: job.tellWhen ?? "") { _, text in
                        await model.set(id, ["tellWhen": text])
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tell me when")
                        Text(job.tellWhen ?? String(localized: "Something needs you")).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
                .accessibilityIdentifier("hub.schedule.tellWhen")
                if job.when.kind != "once" {
                    NavigationLink { HubScheduleStopPage(stop: job.stop) { await model.set(id, ["stop": $0]) } } label: {
                        value("Stop", HubScheduleWords.stop(job.stop))
                    }
                    .accessibilityIdentifier("hub.schedule.stop")
                }
            }
        }
    }

    @ViewBuilder private func value(_ title: LocalizedStringKey, _ text: String, under: String? = nil) -> some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(under.map { text + " (" + $0 + ")" } ?? text).font(.subheadline).foregroundStyle(.secondary)
            }
        } else {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(text).lineLimit(1)
                    if let under { Text(under).font(.caption).lineLimit(1) }
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    /// The model behind "Automatic" or behind a mode.
    private func runnerModel(_ job: HubSchedule.Job) -> String? {
        guard let route = job.runner?.route, job.runner?.kind != "model" else { return nil }
        return names[route.provider + "/" + route.model] ?? job.runsOn ?? route.model
    }

    private func often(_ job: HubSchedule.Job) -> some View {
        let minutes = job.watch?.minutes ?? job.when.minutes ?? 60
        return Picker(job.isReminder ? "Repeat" : "Check", selection: Binding(get: { minutes }, set: { value in
            guard value != minutes else { return }
            Task { await model.set(id, ["minutes": value]) }
        })) {
            ForEach(HubScheduleWhenFields.choices(with: minutes), id: \.self) { Text("Every \(HubScheduleWords.interval($0))").tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("hub.schedule.often")
    }

    private func time(_ job: HubSchedule.Job) -> some View {
        NavigationLink { HubScheduleTimePage(draft: HubScheduleDraft(job)) { await model.set(id, ["when": $0.when()]) } } label: {
            value("When", job.when.kind == "once" ? job.nextDate.map { HubScheduleWords.day($0) } ?? "" : HubScheduleWords.rhythm(job.when))
        }
        .accessibilityIdentifier("hub.schedule.when")
    }

    @ViewBuilder private func page(_ watch: HubSchedule.Watch) -> some View {
        if let url = URL(string: watch.url), url.scheme == "https" || url.scheme == "http" {
            Link(destination: url) { value("Page", url.host ?? watch.url) }.foregroundStyle(Color.primary)
        }
        NavigationLink { HubScheduleRulePage(watch: watch) { await model.set(id, ["watch": $0]) } } label: { value("Looks for", HubScheduleRulePage.words(watch)) }
    }

    /// HUB on the PC cannot change single settings yet; the old form still works.
    @ViewBuilder private func older(_ job: HubSchedule.Job) -> some View {
        Section {
            Text(job.text).font(.body).textSelection(.enabled)
            Text(HubScheduleWords.joined([HubScheduleWords.when(job), job.runsOn?.capitalized])).font(.subheadline).foregroundStyle(.secondary)
            if job.when.kind != "other" { HubActionButton("Edit") { editing = true } }
        } footer: {
            if !job.isReminder { Text("More settings come with HUB 1.10.81 on your PC.").foregroundStyle(.secondary) }
        }
    }

    // MARK: - Actions

    private func actions(_ job: HubSchedule.Job) -> some View {
        Section {
            if job.isReminder, let session = job.sourceSessionId {
                HubActionButton("Open the chat it was set in") { openChat(HubConversationChoice(sessionId: session, title: job.name, updatedAt: 0)) }
            }
            HubActionButton(job.isReminder ? "Send now" : job.isWatching ? "Check now" : "Run now") {
                let before = job.last?.at
                Task { if await model.change(["action": "run-once", "id": id]) { await follow(from: before) } }
            }
            .accessibilityIdentifier("hub.schedule.now")
            if job.state != "completed" {
                HubActionButton(job.enabled ? "Pause" : "Resume") { Task { await model.change(["action": job.enabled ? "pause" : "resume", "id": id]) } }
            }
            Button("Delete", role: .destructive) { deleting = true }.foregroundColor(.red).accessibilityIdentifier("hub.schedule.delete")
        }
    }

    /// After a run by hand the result shows here as soon as HUB has it.
    private func follow(from before: Double?) async {
        for wait in [2, 3, 5, 5, 10, 10, 15, 15, 30, 30, 60, 60] as [UInt64] {
            do { try await Task.sleep(nanoseconds: wait * 1_000_000_000) } catch { return }
            await model.load()
            guard let job, job.last?.status == "running" || job.last?.at == before else { return }
        }
    }
}

extension HubModelSwitch {
    /// Runs keep the ids of the models; people know them by name.
    func named(_ names: [String: String]) -> HubModelSwitch {
        func name(_ id: String) -> String { names[id] ?? id.split(separator: "/").last.map(String.init) ?? id }
        return HubModelSwitch(from: name(from), to: name(to), why: why, mode: mode, until: until)
    }
}
