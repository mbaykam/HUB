import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// The work list and the library plan.
extension HubHomeView {

    func refreshWork() {
        guard model.connection == .connected, let api = chatAPI() else { return }
        Task {
            if let value = try? await api.workActivity(), chatAPI() === api {
                if model.work != value { model.work = value }
                if model.workUnavailable { model.workUnavailable = false }
            }
        }
    }

    /// Your work, live: what needs you, what is running (helpers under the chat
    /// that started them) and what finished recently.
    func workSummary(_ work: HubHomeWork) -> some View {
        let now = Date().timeIntervalSince1970 * 1_000
        let all = work.byId.map { (id: $0.key, item: $0.value) }
        let top = all.filter { $0.item.origin != "subagent" }
        let helpers = all.filter { $0.item.origin == "subagent" }
        let needsYou = top.filter { $0.item.failed && now - $0.item.updatedAt < 2 * 3_600_000 }.sorted { $0.item.updatedAt > $1.item.updatedAt }
        let running = all.filter { $0.item.running && ($0.item.origin != "subagent" || $0.item.parentId == nil || work.byId[$0.item.parentId!]?.running != true) }
            .sorted { ($0.item.since ?? $0.item.updatedAt) > ($1.item.since ?? $1.item.updatedAt) }
        let done = top.filter { !$0.item.running && ($0.item.completed || $0.item.stopped) && now - $0.item.updatedAt < 2 * 3_600_000 }
            .sorted { $0.item.updatedAt > $1.item.updatedAt }
        let stale = model.connection != .connected || model.workUnavailable
        return VStack(alignment: .leading, spacing: 10) {
            if stale { Text("Not connected. This is how it was last time.").font(.subheadline).foregroundStyle(.secondary) }
            if !needsYou.isEmpty {
                workGroup("Needs you", tint: HubTint.down)
                ForEach(needsYou, id: \.id) { entry in workRow(entry.id, entry.item, status: "Did not finish", stop: false) }
            }
            if !running.isEmpty {
                workGroup("Now", tint: HubTint.up)
                ForEach(running, id: \.id) { entry in
                    workRow(entry.id, entry.item, status: Self.doing(entry.item), stop: true)
                    ForEach(helpers.filter { $0.item.parentId == entry.id && $0.item.running }, id: \.id) { helper in
                        workRow(helper.id, helper.item, status: Self.doing(helper.item), stop: true, nested: true)
                    }
                }
            }
            if needsYou.isEmpty && running.isEmpty {
                Text("Nothing running right now.").font(.subheadline).foregroundStyle(.secondary)
            }
            if !done.isEmpty {
                DisclosureGroup(isExpanded: $doneOpen) {
                    ForEach(done.prefix(8), id: \.id) { entry in
                        workRow(entry.id, entry.item, status: entry.item.stopped ? "Stopped" : "Done · " + Self.ago(entry.item.updatedAt), stop: false)
                    }
                } label: {
                    Text("Done · \(done.count)").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("hub.work.done")
            }
        }
    }

    func workGroup(_ title: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    func workRow(_ id: String, _ item: HubHomeWork.Item, status: String, stop: Bool, nested: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if nested { Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
            Button {
                showChat(HubConversationChoice(sessionId: id, title: item.title ?? "Conversation", updatedAt: item.updatedAt))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title?.isEmpty == false ? item.title! : (nested ? "Helper" : "Conversation")).lineLimit(2)
                    if !status.isEmpty { Text(status).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if stop, item.running, let api = chatAPI() {
                Button {
                    Task { try? await api.cancelChat(sessionID: id); refreshWork() }
                } label: {
                    Image(systemName: "stop.circle").font(.title3).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Stop \(item.title ?? "this work")")
            }
        }
        .padding(.leading, nested ? 14 : 0)
        .contextMenu {
            Button {
                showChat(HubConversationChoice(sessionId: id, title: item.title ?? "Conversation", updatedAt: item.updatedAt))
            } label: { Label("Open", systemImage: "arrow.up.forward") }
            if item.running, let api = chatAPI() {
                Button {
                    Task { try? await api.cancelChat(sessionID: id); refreshWork() }
                } label: { Label("Stop", systemImage: "stop.circle") }
            }
        }
        .disabled(model.connection != .connected)
    }

    /// What a running item is doing, in plain words, and for how long.
    static func doing(_ item: HubHomeWork.Item) -> String {
        // Under "Now", how long it has run says enough when the step is not known.
        let time = item.since.map { Self.duration(Date().timeIntervalSince1970 * 1_000 - $0) }
        let since = time.map { " · " + $0 } ?? ""
        let unknown = time.map { String(localized: "For \($0)") } ?? ""
        guard let tool = item.doing else { return unknown }
        let text: String
        switch true {
        case tool.hasPrefix("camofox_") || tool == "web_fetch": text = "Browsing the web"
        case tool.hasPrefix("hub_desktop") || tool == "hub_capture_desktop": text = "Using the PC screen"
        case tool == "pwsh" || tool.hasPrefix("job_"): text = "Running a command"
        case ["read", "write", "edit", "glob", "grep"].contains(tool): text = "Working on files"
        case tool.hasPrefix("hub_knowledge") || tool == "hub_memory_index": text = "Checking Knowledge"
        case tool.hasPrefix("hub_research"): text = "Researching"
        case tool == "hub_delegate" || tool.hasPrefix("hub_character_"): text = "Starting a helper"
        case tool.hasPrefix("hub_mail"): text = "Reading mail"
        case tool == "hub_present": text = "Building a visual"
        case tool == "hub_send_file": text = "Sending you a file"
        case tool.hasPrefix("hub_skill"): text = "Using a skill"
        case tool.hasPrefix("hub_schedule") || tool == "hub_planner": text = "Planning"
        default: return unknown
        }
        return text + since
    }

    static func duration(_ milliseconds: Double) -> String {
        let seconds = max(0, Int(milliseconds / 1_000))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        return "\(seconds / 3_600)h \(seconds % 3_600 / 60)m"
    }

    static func ago(_ milliseconds: Double) -> String {
        duration(Date().timeIntervalSince1970 * 1_000 - milliseconds) + " ago"
    }

    /// Knowledge AI's proposal for the whole library, waiting for the user.
    func libraryPlanCard(_ plan: HubHomeKnowledge.Library.Plan) -> some View {
        Button { libraryPlanOpen = plan } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "books.vertical").font(.title3).foregroundStyle(HubWorkspacePalette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("A plan to tidy your library").font(.headline)
                    Text("\(plan.changes.count) changes for you to check").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(HubWorkspacePalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.knowledge.libraryPlan")
    }

    func decideLibrary(_ plan: HubHomeKnowledge.Library.Plan, approve: Bool) {
        guard let api = chatAPI(), !libraryDeciding else { return }
        libraryDeciding = true
        libraryError = nil
        Task {
            defer { libraryDeciding = false }
            do {
                try await api.decideLibraryPlan(id: plan.id, approve: approve)
                libraryPlanOpen = nil
                await refreshKnowledgeGraph()
            } catch {
                libraryError = "HUB could not save your answer. Check the connection and try again."
            }
        }
    }

}
