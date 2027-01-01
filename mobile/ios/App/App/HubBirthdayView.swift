import SwiftUI
import HubNative

/// One person's birthday and the reminders that belong to it.
@MainActor
struct HubBirthdayView: View {
    let id: String
    let openChat: (HubConversationChoice) -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @Environment(\.dismiss) private var dismiss
    @State private var deleting = false

    private var birthday: HubScheduleList.Birthday? { model.list?.birthdays.first { $0.id == id } }

    var body: some View {
        HubList {
            if let birthday {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
                Section {
                    ForEach(birthday.jobs) { job in
                        NavigationLink { HubScheduleItemView(id: job.id, openChat: openChat) } label: {
                            HubScheduleRow(icon: "bell", title: before(birthday.daysBefore(job)), detail: job.enabled ? "" : String(localized: "Paused"),
                                           trailing: HubScheduleWords.clock(job.when.hour ?? 0, job.when.minute ?? 0), dimmed: !job.enabled)
                        }
                    }
                } header: { Text("Reminds you") } footer: {
                    Text("Every year. The next one is on \(birthday.day.formatted(.dateTime.day().month(.wide))).").foregroundStyle(.secondary)
                }
                Section {
                    Button(birthday.jobs.count == 1 ? "Delete this reminder" : "Delete all \(birthday.jobs.count) reminders", role: .destructive) { deleting = true }
                        .foregroundColor(.red)
                }
            } else {
                Text("This is no longer on the schedule.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .disabled(model.busy)
        .navigationTitle(birthday?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete the reminders for this birthday?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let ids = birthday?.jobs.map(\.id) ?? []
                Task {
                    for id in ids { guard await model.change(["action": "delete", "id": id]) else { return } }
                    dismiss()
                }
            }
        }
    }

    private func before(_ days: Int) -> String {
        days == 0 ? String(localized: "On the day") : days == 1 ? String(localized: "The day before") : String(localized: "\(days) days before")
    }
}

/// An email HUB waits for. It is looked for without a model.
@MainActor
struct HubMailWaitView: View {
    let id: String
    let openChat: (HubConversationChoice) -> Void
    @ObservedObject private var model = HubScheduleModel.shared
    @Environment(\.dismiss) private var dismiss

    private var mail: HubSchedule.Mail? { model.value?.mail?.first { $0.id == id } }

    var body: some View {
        HubList {
            if let mail {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.warm) }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(HubScheduleWords.mail(mail)).font(.body)
                        if let found = mail.found { Text(found.from).font(.subheadline).foregroundStyle(.secondary) }
                        if let at = mail.checkedAt { Text("Looked \(HubScheduleWords.ago(at))").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    HubActionButton("Open its chat") { openChat(HubConversationChoice(sessionId: mail.sessionId, title: mail.what, updatedAt: 0)) }
                } footer: {
                    if mail.repeats == true { Text("HUB looks in your mail every few minutes and tells you in its chat about each new one. This uses no model.").foregroundStyle(.secondary) }
                    else if mail.status == "waiting" { Text("HUB looks in your mail every few minutes and tells you in its chat when it comes. This uses no model.").foregroundStyle(.secondary) }
                }
                if mail.status == "waiting" {
                    Section {
                        if mail.repeats != true { DatePicker("Waits until", selection: Binding(get: { Date(timeIntervalSince1970: mail.until / 1_000) }, set: { date in
                            Task { await model.change(["action": "mail-until", "id": id, "at": Int64(date.timeIntervalSince1970 * 1_000)]) }
                        }), in: Date().addingTimeInterval(600)...max(Date().addingTimeInterval(14 * 86_400), Date(timeIntervalSince1970: mail.until / 1_000)), displayedComponents: [.date, .hourAndMinute]) }
                        Button(mail.repeats == true ? "Stop watching" : "Stop waiting", role: .destructive) {
                            Task { if await model.change(["action": "mail-cancel", "id": id]) { dismiss() } }
                        }
                        .foregroundColor(.red)
                    }
                }
            } else {
                Text("HUB no longer waits for this email.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .disabled(model.busy)
        .navigationTitle(mail?.what ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}
