import SwiftUI
import HubNative

/// The latest notifications and what became of each; a row opens its chat.
struct HubNotificationHistoryView: View {
    /// Opened from Home it slides in like the other pages.
    var pushed = true
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [HubPushReceipt]?
    @State private var problem: String?

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubForm {
                if let rows, rows.isEmpty {
                    Section { Text("Nothing was sent in the last three days.").foregroundStyle(.secondary) }
                } else if let rows {
                    Section {
                        ForEach(rows) { row in
                            Button { HubNotifications.shared.open(row) } label: { HubNotificationHistoryRow(row: row) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("hub.notifications.row")
                        }
                    } footer: {
                        Text("“Arrived” is what this iPhone reported. “Sent” means Apple took it; one you swiped away before opening HUB stays like that.").foregroundStyle(.secondary)
                    }
                } else if let problem {
                    Section {
                        Text(problem).foregroundStyle(.secondary)
                        HubActionButton("Try again") { Task { await load() } }
                    }
                } else {
                    Section { ProgressView("Loading…") }
                }
            }
            .navigationTitle("Latest notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { if !pushed { Button("Done") { dismiss() } } } }
            .refreshable { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        problem = nil
        do { rows = try await HubNotifications.shared.recent() }
        catch { if rows == nil { problem = HubNotifications.describe(error) } }
    }
}

private struct HubNotificationHistoryRow: View {
    let row: HubPushReceipt

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(row.state == .failed ? HubTint.down : HubWorkspacePalette.icon).frame(width: 24).padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.subheadline.weight(.semibold))
                if !row.body.isEmpty { Text(row.body).font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
                Text(row.date.formatted(date: .abbreviated, time: .shortened) + " · " + state).font(.caption).foregroundStyle(row.state == .failed ? HubTint.down : HubWorkspacePalette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var icon: String {
        switch row.state {
        case .arrived: return "checkmark.circle"
        case .sent: return "paperplane"
        case .summary: return "sun.horizon"
        case .waiting: return "moon"
        case .trying: return "arrow.clockwise"
        case .failed: return "exclamationmark.triangle"
        }
    }

    private var state: String {
        switch row.state {
        case .arrived: return String(localized: "Arrived")
        case .sent: return String(localized: "Sent")
        case .summary: return String(localized: "Told in a summary")
        case .waiting: return String(localized: "Waits for the morning")
        case .trying: return String(localized: "Being sent")
        case .failed: return String(localized: "Could not be delivered")
        }
    }
}
