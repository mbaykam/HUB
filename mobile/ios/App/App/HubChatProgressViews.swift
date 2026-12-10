import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

/// Plain-language steps for the turn that is still running, each with what it
/// worked on: the search, the page, the file or the command.
enum HubLiveSteps {
    struct Step: Identifiable {
        let id: Int
        let title: String
        let detail: String?
        let failed: Bool
        var thought = false
    }

    static let shown = 8

    static func steps(_ entries: [HubChatActivity]) -> [Step] {
        var result: [Step] = []
        for entry in entries {
            switch entry.title {
            case "System prompt", "Context updated", "Tool result", "Command finished", "This turn failed": continue
            case "Tool failed":
                if let index = result.lastIndex(where: { !$0.thought }) {
                    let last = result[index]
                    let reason = entry.detail.map { "Failed: " + $0 }
                    result[index] = Step(id: last.id, title: last.title, detail: reason ?? last.detail, failed: true)
                }
            case "Waiting to retry model request", "Retrying model request":
                result.append(Step(id: entry.sequence, title: "Retrying the model", detail: short(entry.detail), failed: false))
            case "Command started":
                result.append(Step(id: entry.sequence, title: "Running a command", detail: short(entry.detail), failed: false))
            case "Command failed":
                result.append(Step(id: entry.sequence, title: "A command failed", detail: short(entry.detail), failed: true))
            case HubChatActivity.thinkingTitle:
                result.append(Step(id: entry.sequence, title: "Thought it through", detail: short(entry.detail, limit: 4_000), failed: false, thought: true))
            default:
                result.append(Step(id: entry.sequence, title: describe(tool: entry.title),
                                   detail: subject(of: entry.detail), failed: entry.failed))
            }
        }
        return result
    }

    /// The part of a tool call's arguments that says what it is about.
    static func subject(of arguments: String?) -> String? {
        guard let arguments, !arguments.isEmpty else { return nil }
        guard let data = arguments.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return short(arguments)
        }
        let keys = ["query", "q", "queries", "question", "url", "urls", "path", "file", "filename", "name",
                    "command", "cmd", "action", "title", "task", "prompt", "message", "text", "goal", "id"]
        var parts: [String] = []
        for key in keys {
            guard parts.count < 2, let value = object[key] else { continue }
            if let text = value as? String, !text.isEmpty {
                parts.append(key == "url" ? site(text) : text)
            } else if let list = value as? [Any] {
                let texts = list.compactMap { $0 as? String }.filter { !$0.isEmpty }
                if !texts.isEmpty { parts.append(texts.prefix(3).map { key == "urls" ? site($0) : $0 }.joined(separator: " · ")) }
            } else if let number = value as? NSNumber, key == "id" {
                parts.append(number.stringValue)
            }
        }
        return short(parts.isEmpty ? nil : parts.joined(separator: " — "))
    }

    private static func site(_ link: String) -> String {
        guard let url = URL(string: link), let host = url.host else { return link }
        let path = url.path == "/" ? "" : url.path
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + path
    }

    private static func short(_ text: String?, limit: Int = 300) -> String? {
        guard let text else { return nil }
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return clean.count > limit ? String(clean.prefix(limit)) + "…" : clean
    }

    static func describe(tool name: String) -> String {
        let key = name.lowercased()
        let known: [(String, String)] = [
            ("image_search", "Searching for pictures"),
            ("ask_choice", "Asking you a question"),
            ("phone_context", "Checking your phone"),
            ("view_screen", "Looking at your screen"),
            ("highlight_screen", "Pointing at your screen"),
            ("present", "Building a visual"),
            ("research", "Researching"),
            ("delegate", "Handing work to a helper"),
            ("send_message", "Messaging another agent"),
            ("list_agents", "Checking the other agents"),
            ("interrupt_agent", "Stopping a helper"),
            ("switch_character", "Switching assistant"),
            ("planner", "Checking your planner"),
            ("goals", "Updating goals"),
            ("automation", "Updating automations"),
            ("work_plan", "Planning the work"),
            ("save_conversation", "Saving the conversation"),
            ("knowledge", "Searching your knowledge"),
            ("memory", "Checking memory"),
            ("web_search", "Searching the web"),
            ("search", "Searching"),
            ("fetch", "Reading a web page"),
            ("snapshot", "Reading a web page"),
            ("open", "Opening a web page"),
            ("browser", "Using the browser"),
            ("screenshot", "Taking a screenshot"),
            ("read", "Reading files"),
            ("write", "Writing a file"),
            ("edit", "Editing a file"),
            ("bash", "Running a command"),
            ("shell", "Running a command"),
            ("exec", "Running a command"),
        ]
        if let match = known.first(where: { key.contains($0.0) }) { return match.1 }
        var words = key.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." || $0 == "/" }).map(String.init)
        if words.first == "hub" { words.removeFirst() }
        let phrase = words.joined(separator: " ")
        return phrase.isEmpty ? "Working" : "Using " + phrase
    }
}

struct HubLiveStepsView: View {
    let steps: [HubLiveSteps.Step]
    /// What the model is thinking right now, when it shares it.
    var thinking: String = ""
    @State private var showAll = false
    @State private var opened: Set<Int> = []
    @State private var thoughtOpen = false

    var body: some View {
        let hidden = showAll ? 0 : max(0, steps.count - HubLiveSteps.shown)
        let visible = Array(steps.suffix(steps.count - hidden))
        let thought = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            if hidden > 0 {
                Button("\(hidden) earlier step\(hidden == 1 ? "" : "s")") { withAnimation { showAll = true } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(HubWorkspacePalette.accent)
                    .accessibilityIdentifier("hub.chat.liveSteps.earlier")
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, step in
                let current = thought.isEmpty && index == visible.count - 1
                row(step, current: current)
            }
            if !thought.isEmpty { thinkingRow(thought) }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HubWorkspacePalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: steps.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Working: " + steps.suffix(3).map(\.title).joined(separator: ", "))
        .accessibilityIdentifier("hub.chat.liveSteps")
    }

    private func row(_ step: HubLiveSteps.Step, current: Bool) -> some View {
        let open = opened.contains(step.id)
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if step.failed {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                } else if current {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(HubWorkspacePalette.accent.opacity(0.7))
                }
            }
            .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(.footnote.weight(current ? .semibold : .regular))
                    .foregroundStyle(current ? Color.primary : Color.secondary)
                    .lineLimit(1)
                if let detail = step.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(open ? nil : 2)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard step.detail != nil else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                if open { opened.remove(step.id) } else { opened.insert(step.id) }
            }
        }
    }

    private func thinkingRow(_ thought: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().controlSize(.mini).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text("Thinking").font(.footnote.weight(.semibold))
                // The newest lines while closed, everything when opened.
                Text(thoughtOpen ? thought : String(thought.suffix(420)))
                    .font(.caption)
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(thoughtOpen ? nil : 4)
                    .truncationMode(.head)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { thoughtOpen.toggle() } }
        .accessibilityIdentifier("hub.chat.liveThinking")
    }
}

struct HubThinkingIndicator: View {
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(HubWorkspacePalette.accent)
                    .frame(width: 7, height: 7)
                    .opacity(phase == index ? 1 : 0.3)
                    .scaleEffect(phase == index ? 1.15 : 0.9)
            }
        }
        .padding(.vertical, 6)
        .animation(.easeInOut(duration: 0.3), value: phase)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 350_000_000)
                phase = (phase + 1) % 3
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Working")
    }
}

/// A running helper in the chat: its task, a live indicator, Open and Stop.
struct HubHelperCard: View {
    let helper: HubHomeWork.Helper
    let open: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    HubHelperStateIcon(state: helper.state)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(helper.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(HubHelperStateIcon.label(helper.state)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the helper's steps")
            if helper.state == .running {
                Button(action: stop) { Image(systemName: "stop.circle").font(.title3).frame(width: 44, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop helper")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(HubWorkspacePalette.border.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("hub.chat.helper.\(helper.id)")
    }
}

struct HubHelperStateIcon: View {
    let state: HubHomeWork.Helper.State

    static func label(_ state: HubHomeWork.Helper.State) -> String {
        switch state {
        case .running: return "Working…"
        case .done: return "Done"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        }
    }

    var body: some View {
        Group {
            switch state {
            case .running: ProgressView()
            case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            case .stopped: Image(systemName: "stop.circle.fill").foregroundColor(.secondary)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// Everything a chat's helpers did.
struct HubHelpersSheet: View {
    let api: HubConversationAPI
    let helpers: [HubHomeWork.Helper]
    var opened: HubHomeWork.Helper?
    let stop: (HubHomeWork.Helper) async -> Void
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?

    var body: some View {
        HubNavigation(pushed: pushed) {
            List {
                Section {
                    Text("Helpers are separate tasks with their own recorded work and model. Open one to see its progress, findings and result.")
                        .font(.footnote).foregroundStyle(.secondary)
                    HubHelperRoutingPolicySection()
                }
                if helpers.isEmpty { Text("This chat has not started any helpers.").foregroundStyle(.secondary) }
                ForEach(helpers) { helper in
                    NavigationLink(tag: helper.id, selection: $selection) {
                        HubHelperTransparencyView(api: api, helper: helper)
                    } label: {
                        HStack(spacing: 10) {
                            HubHelperStateIcon(state: helper.state)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(helper.title).lineLimit(2)
                                Text("\(HubHelperStateIcon.label(helper.state)) · \(Date(timeIntervalSince1970: helper.updatedAt / 1000).formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Helpers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { if !pushed { Button("Done") { dismiss() } } } }
            .onAppear { if selection == nil { selection = opened?.id } }
        }
    }
}

/// One helper's work, read-only: its brief, each step and what it wrote.
struct HubHelperWorkView: View {
    let api: HubConversationAPI
    let helper: HubHomeWork.Helper
    let stop: (HubHomeWork.Helper) async -> Void
    @State private var work: HubHelperWork?
    @State private var failed = false
    @State private var stopping = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let work {
                    Text("Task").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HubMarkdownText(source: work.brief.isEmpty ? helper.title : work.brief)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HubWorkspacePalette.border.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    ForEach(Array(work.entries.enumerated()), id: \.offset) { _, entry in
                        if entry.kind == "step" {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title ?? "Step").font(.footnote.weight(.semibold))
                                    if let detail = entry.detail, !detail.isEmpty {
                                        Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                                    }
                                }
                            } icon: {
                                Image(systemName: entry.failed == true ? "xmark.circle" : "wrench.and.screwdriver")
                                    .foregroundColor(entry.failed == true ? .orange : .secondary)
                            }
                        } else if let text = entry.text {
                            HubMarkdownText(source: text)
                        }
                    }
                    if work.running {
                        HStack(spacing: 8) { ProgressView(); Text("Working…").foregroundStyle(.secondary) }
                    }
                } else if failed {
                    Text("Could not load this helper's work. Check that HUB is online.").foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading…")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .navigationTitle(helper.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if work?.running ?? (helper.state == .running) {
                ToolbarItem(placement: .primaryAction) {
                    Button(stopping ? "Stopping…" : "Stop") {
                        stopping = true
                        Task { await stop(helper); stopping = false }
                    }
                    .disabled(stopping)
                }
            }
        }
        .task {
            // Refreshes while the helper is still working.
            while !Task.isCancelled {
                if let value = try? await api.helperWork(sessionID: helper.id) { work = value; failed = false }
                else if work == nil { failed = true }
                guard work?.running == true else { return }
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }
}
