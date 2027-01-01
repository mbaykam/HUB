import SwiftUI
import HubNative

// Calendar and to-dos: the page that opens from Home's Coming up and To do
// tiles, with what the assistant does by itself underneath.
extension HubHomeView {
    func planPage(pushed: Bool) -> some View {
        HubNavigation(pushed: pushed) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    connectionRow(for: .planner)
                    if let planner = model.planner { planCards(planner) }
                    else if model.connection == .connected, !model.missing.contains(.planner) { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
                    if let api = chatAPI(), canOpen {
                        HubAutonomyCard(api: api, visible: planOpen && !planScheduleOpen) { planScheduleOpen = true }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .erased()
            }
            .hubDismissesKeyboardOnScroll(hideKeyboard)
            .hubFadesAtTop()
            .hubBackdrop()
            .navigationTitle("Calendar and to-dos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { planOpen = false } } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { plannerEditor = PlannerEdit(item: nil, kind: .event) } label: { Label("New event", systemImage: "calendar.badge.plus") }
                        Button { plannerEditor = PlannerEdit(item: nil, kind: .todo) } label: { Label("New to-do", systemImage: "checklist") }
                        Button { schedule.wantsNew = true; planScheduleOpen = true } label: { Label("New reminder", systemImage: "bell") }
                    } label: { Image(systemName: "plus") }
                    .disabled(!canEditPlanner)
                    .accessibilityLabel("Add an event, to-do or reminder")
                    .accessibilityIdentifier("hub.plan.new")
                }
            }
            .hubPage(isPresented: $planScheduleOpen) { pushed in
                if let api = chatAPI() { HubScheduleView(api: api, pushed: pushed, load: readTasks, openChat: showChat) }
            }
            // Home leaves the editor to this page while it is open.
            .sheet(item: $plannerEditor, content: plannerEditorView)
        }
        .tint(accent)
    }

    @ViewBuilder func planCards(_ planner: HubHomePlanner) -> some View {
        let open = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" }
        let ahead = HubSpecialDays.upcoming(open, within: 90).filter { !Calendar.current.isDate($0.date, inSameDayAs: agendaDate) }
        let todos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" }
        homeCalendar(open).frame(maxWidth: .infinity, alignment: .leading).hubTile()
        if !ahead.isEmpty { comingUp(Array(ahead.prefix(5))) }
        VStack(alignment: .leading, spacing: 10) {
            Text("To do").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            todoList(planner, nearCount: todos.filter { ($0.horizon ?? "near") == "near" }.count,
                     laterCount: todos.filter { $0.horizon == "later" }.count)
            if model.plannerSaving { ProgressView().accessibilityLabel("Saving to planner") }
            if let error = model.plannerError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(HubTint.down)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubTile()
    }
}

/// What the assistant does without being asked, each with its switch: writing
/// first, the regular check, jobs it runs, and the next reminders.
@MainActor
struct HubAutonomyCard: View {
    let api: HubConversationAPI
    let visible: Bool
    let openSchedule: () -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @State private var checkIn: HubCheckIn?
    @State private var changing: Set<String> = []
    @State private var notice: String?

    /// Birthdays have their own row on the Schedule page.
    private var live: [HubSchedule.Job] {
        guard let list = model.list else { return [] }
        let coming = list.coming.compactMap { item -> HubSchedule.Job? in if case .job(let job) = item { return job } else { return nil } }
        return (coming + list.repeating + list.watching).sorted { ($0.nextAt ?? .infinity) < ($1.nextAt ?? .infinity) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(HubAssistantName.current) does this for you").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            if let schedule = model.value {
                if let checkIn {
                    row("write-first", "Writes to you first", String(localized: "At most \(checkIn.perDay) a day, when something matters"), checkIn.enabled) { on in
                        self.checkIn = try await api.setCheckIn(enabled: on)
                    }
                }
                if !schedule.heartbeat.checklist.isEmpty {
                    row("heartbeat", "Goes through your checklist", String(localized: "Every \(HubScheduleWords.interval(schedule.heartbeat.everyMinutes))"),
                        schedule.heartbeat.enabled) { on in
                        try await save(["action": "heartbeat", "heartbeat": ["enabled": on]])
                    }
                }
                let jobs = live.filter { !$0.isReminder }.prefix(5) + live.filter(\.isReminder).prefix(3)
                ForEach(Array(jobs)) { job in
                    row(job.id, job.name, HubScheduleWords.when(job), job.enabled) { on in
                        try await save(["action": on ? "resume" : "pause", "id": job.id])
                    }
                }
                if jobs.isEmpty && checkIn == nil {
                    Text("Nothing yet. Say “remind me tomorrow at 9” in any chat.").font(.body).foregroundStyle(.secondary).padding(.vertical, 6)
                }
                Button(action: openSchedule) {
                    Text(live.count > jobs.count ? "All \(live.count) reminders and jobs" : "Open Schedule")
                        .font(.body).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.hub).foregroundStyle(HubWorkspacePalette.accent)
                .accessibilityIdentifier("hub.plan.schedule")
            } else if model.failed {
                HubActionButton("Retry loading") { Task { await load() } }.frame(minHeight: 44)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            }
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubTile()
        .task(id: visible) { if visible { await load() } }
    }

    private func row(_ id: String, _ title: String, _ detail: String, _ on: Bool, change: @escaping (Bool) async throws -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { value in
            guard !changing.contains(id) else { return }
            changing.insert(id)
            Task {
                defer { changing.remove(id) }
                do { try await change(value); notice = nil }
                catch { notice = String(localized: "Could not save that change. Check that HUB is online, then try again.") }
            }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).lineLimit(1)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .disabled(changing.contains(id))
        .frame(minHeight: 56)
        .accessibilityIdentifier("hub.plan.switch.\(id)")
    }

    private func save(_ command: [String: Any]) async throws {
        guard await model.change(command) else { throw HubAttachmentError.unavailable }
    }

    private func load() async {
        model.use(api)
        await model.load()
        // Older HUB versions on the PC cannot write first; the row stays away.
        let mayWrite = try? await api.checkIn()
        if !Task.isCancelled { checkIn = mayWrite }
    }
}
