import SwiftUI
import HubNative

/// What waits for the user, from all projects, chats and jobs.
@MainActor
final class HubNeedsYouModel: ObservableObject {
    static let shared = HubNeedsYouModel()
    @Published private(set) var items: [HubNeedsYou] = []
    @Published private(set) var deciding: String?
    @Published var notice: String?
    private weak var api: HubConversationAPI?

    func load(_ api: HubConversationAPI) async {
        if self.api !== api { self.api = api; items = [] }
        guard let latest = try? await api.needsYou(), self.api === api, !Task.isCancelled, deciding == nil else { return }
        if items != latest.items { withAnimation(.easeInOut(duration: 0.25)) { items = latest.items } }
    }

    /// While it is on screen.
    func follow(_ api: HubConversationAPI) async {
        while !Task.isCancelled {
            await load(api)
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
        }
    }

    func decide(_ item: HubNeedsYou, approve: Bool) async {
        guard let api, item.canDecide, deciding == nil else { return }
        deciding = item.id
        notice = nil
        do {
            if let script = item.script {
                _ = try await api.changeSchedule(["action": "script", "id": script.jobID, "path": script.path, "approve": approve])
            } else if let decision = item.decision {
                try await api.changeWorkspaceTask(approve ? .approve : .deny, id: decision.goalID, revision: decision.revision, routine: false, approvalID: decision.approvalID)
            }
            withAnimation(.easeInOut(duration: 0.25)) { items.removeAll { $0.id == item.id } }
        } catch { notice = String(localized: "That did not work. Check the connection and try again.") }
        deciding = nil
    }
}

/// One waiting thing: what it is, where it comes from, and a way to answer it.
@MainActor
struct HubNeedsYouRow: View {
    let item: HubNeedsYou
    let open: (HubNeedsYou) -> Void
    @ObservedObject private var model = HubNeedsYouModel.shared

    private var icon: String {
        switch item.kind {
        case .question: return "questionmark.circle.fill"
        case .approval: return "hand.raised.fill"
        case .mail: return "envelope.fill"
        case .job: return "exclamationmark.circle.fill"
        case .script: return "terminal.fill"
        }
    }

    private var source: String {
        let kind: String
        switch item.kind {
        case .question: kind = String(localized: "Question")
        case .approval: kind = String(localized: "Needs your yes")
        case .mail: kind = String(localized: "Email to send")
        case .job: kind = String(localized: "Job keeps failing")
        case .script: kind = String(localized: "Wants to run a script on your PC")
        }
        return [kind, item.project].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open(item) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: icon).foregroundStyle(item.kind == .job ? HubTint.down : HubTint.warm).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                        if !item.detail.isEmpty { Text(item.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                        Text(source).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hub)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("hub.needsYou.\(item.id)")
            if item.canDecide {
                HStack(spacing: 12) {
                    HubAnswerButton(title: item.kind == .script ? "Allow" : "Approve", tint: HubTint.up) { decide(true) }
                    HubAnswerButton(title: "Deny", tint: .secondary) { decide(false) }
                    if model.deciding == item.id { ProgressView() }
                }
                .padding(.leading, 34)
                .disabled(model.deciding != nil)
            }
        }
    }

    private func decide(_ approve: Bool) { Task { await model.decide(item, approve: approve) } }
}

/// On Home, only while something waits.
@MainActor
struct HubNeedsYouCard: View {
    let open: (HubNeedsYou) -> Void
    let all: () -> Void
    @ObservedObject private var model = HubNeedsYouModel.shared
    private static let shown = 2

    var body: some View {
        if !model.items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Needs you").font(.headline).accessibilityAddTraits(.isHeader)
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.down) }
                ForEach(model.items.prefix(Self.shown)) { HubNeedsYouRow(item: $0, open: open) }
                if model.items.count > Self.shown {
                    Button(action: all) {
                        Text("Show all \(model.items.count)").font(.subheadline.weight(.medium)).foregroundStyle(HubWorkspacePalette.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.hub)
                    .accessibilityIdentifier("hub.needsYou.all")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubTile()
            .transition(.opacity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hub.needsYou")
        }
    }
}

/// The whole list, as a page.
@MainActor
struct HubNeedsYouPage: View {
    let api: HubConversationAPI
    var pushed = false
    let open: (HubNeedsYou) -> Void
    @ObservedObject private var model = HubNeedsYouModel.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation(pushed: pushed) {
            HubList {
                if let notice = model.notice { Text(notice).font(.footnote).foregroundStyle(HubTint.down) }
                ForEach(model.items) { HubNeedsYouRow(item: $0, open: open) }
                if model.items.isEmpty {
                    Label("Nothing is waiting for you.", systemImage: "checkmark.circle").foregroundStyle(.secondary).frame(minHeight: 44)
                }
            }
            .refreshable { await model.load(api) }
            .navigationTitle("Needs you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } } }
        }
        .task { await model.follow(api) }
    }
}
