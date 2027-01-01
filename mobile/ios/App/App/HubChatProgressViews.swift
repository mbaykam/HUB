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
        var callID: String? = nil
        /// A step on the PC, which says itself what it did.
        var onPC = false
        /// A search or a page, to watch live.
        var web: HubResearchWatch? = nil
        /// Its result is there. Tools can run side by side, so the order says nothing.
        var finished = false

        var isRunning: Bool { !failed && !finished && !thought && callID != nil }
        /// "Reading a web page" while it runs, "Read a web page" after.
        var words: String { failed || isRunning ? title : HubLiveSteps.past(title) }
    }

    static let shown = 8

    /// What goes on at this moment, in one line: the step with what it is
    /// about, and between two steps what the assistant does itself.
    static func now(_ steps: [Step], writing: Bool) -> String {
        guard let step = steps.last(where: { $0.isRunning }) else {
            return writing ? String(localized: "Writing the answer") : String(localized: "Thinking")
        }
        let about = step.detail?.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return about.isEmpty ? step.title : "\(step.title): \(about.prefix(80))"
    }

    /// The first word of what a tool does, once it is done.
    static func past(_ title: String) -> String {
        let done = ["Looking": "Looked", "Using": "Used", "Taking": "Took", "Searching": "Searched", "Asking": "Asked", "Checking": "Checked",
                    "Pointing": "Pointed", "Building": "Built", "Researching": "Researched", "Handing": "Handed", "Messaging": "Messaged",
                    "Stopping": "Stopped", "Switching": "Switched", "Updating": "Updated", "Planning": "Planned", "Saving": "Saved",
                    "Reading": "Read", "Opening": "Opened", "Writing": "Wrote", "Editing": "Edited", "Running": "Ran", "Retrying": "Retried",
                    "Closing": "Closed", "Showing": "Showed", "Minimizing": "Minimized", "Maximizing": "Maximized", "Restoring": "Restored",
                    "Clicking": "Clicked", "Typing": "Typed", "Scrolling": "Scrolled", "Pressing": "Pressed"]
        let first = String(title.prefix(while: { $0 != " " }))
        return done[first].map { $0 + title.dropFirst(first.count) } ?? title
    }

    static func steps(_ entries: [HubChatActivity]) -> [Step] {
        var result: [Step] = []
        var controls: [String: String] = [:]
        for entry in HubModelSwitch.tidy(entries) {
            if let seen = entry.controls { controls = seen }
            // The line above the reply says it already.
            if entry.switched != nil { continue }
            switch entry.title {
            case "System prompt", "Context updated", "Command finished", "This turn failed": continue
            case "Tool result":
                if let id = entry.callID, let index = result.lastIndex(where: { $0.callID == id }) {
                    if result[index].onPC, let words = entry.detail {
                        result[index] = Step(id: result[index].id, title: HubComputerWords.done(words), detail: nil, failed: false, callID: id, onPC: true)
                    }
                    result[index].finished = true
                }
            case "Tool failed":
                // Several tools can run at once, so the failure goes to the call it names.
                let named = entry.callID.flatMap { id in result.lastIndex { $0.callID == id } }
                if let index = named ?? result.lastIndex(where: { !$0.thought && ($0.callID == nil || entry.callID == nil) }) {
                    let last = result[index]
                    let reason = entry.detail.map { "Failed: " + $0 }
                    result[index] = Step(id: last.id, title: last.title, detail: reason ?? last.detail, failed: true, callID: last.callID, web: last.web)
                }
            case "Waiting to retry model request", "Retrying model request", "Neither model answered":
                result.append(Step(id: entry.sequence, title: "Retrying the model", detail: short(entry.detail), failed: false))
            case "Command started":
                result.append(Step(id: entry.sequence, title: "Running a command", detail: short(entry.detail), failed: false))
            case "Command failed":
                result.append(Step(id: entry.sequence, title: "A command failed", detail: short(entry.detail), failed: true))
            case HubChatActivity.thinkingTitle:
                result.append(Step(id: entry.sequence, title: "Thought it through", detail: short(entry.detail, limit: 4_000), failed: false, thought: true))
            default:
                let doing = HubComputerWords.doing(entry.title, arguments: entry.detail, controls: controls)
                result.append(Step(id: entry.sequence, title: doing ?? describe(tool: entry.title),
                                   detail: doing == nil ? subject(of: entry.detail) : nil, failed: entry.failed, callID: entry.callID, onPC: doing != nil,
                                   web: watch(tool: entry.title, arguments: entry.detail)))
            }
        }
        return result
    }

    /// What a web step opens: its own page, or the research that is going on.
    private static func watch(tool: String, arguments: String?) -> HubResearchWatch? {
        let key = tool.lowercased()
        guard ["web_search", "web_research", "web_fetch"].contains(where: { key.contains($0) }) else { return nil }
        guard key.contains("web_fetch") else { return HubResearchWatch() }
        let object = arguments.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
        guard let url = (object?["url"] as? String).flatMap({ URL(string: $0) }), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return HubResearchWatch(page: url)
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
            ("skill_read", "Using a skill"),
            ("skill_save", "Saving a skill"),
            ("use_pc", "Using the PC"),
            ("pc_learned", "Checking what it knows about the PC"),
            ("hub_pc", "Using the PC"),
            ("desktop_look", "Looking at the PC screen"),
            ("desktop_act", "Using the PC"),
            ("capture_desktop", "Taking a picture of the PC"),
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

/// The running turn: one grey line with the step of the moment, or the last
/// one, and all of them under it once it is tapped. That the assistant is at it
/// is what the typing bubble below says.
struct HubLiveStepsView: View {
    let steps: [HubLiveSteps.Step]
    /// What the model is thinking right now, when it shares it.
    var thinking: String = ""
    /// The words of the answer are coming in.
    var writing = false
    var watch: (HubResearchWatch) -> Void = { _ in }
    @State private var showAll = false
    @State private var opened: Set<Int> = []
    @State private var thoughtOpen = false

    var body: some View {
        HubWorkLine(words: HubLiveSteps.now(steps, writing: writing), running: true, name: "hub.chat.liveSteps") { list }
    }

    private var list: some View {
        let hidden = showAll ? 0 : max(0, steps.count - HubLiveSteps.shown)
        let visible = Array(steps.suffix(steps.count - hidden))
        let thought = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            if hidden > 0 {
                Button("\(hidden) earlier step\(hidden == 1 ? "" : "s")") { withAnimation { showAll = true } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.hub)
                    .foregroundStyle(HubWorkspacePalette.accent)
                    .accessibilityIdentifier("hub.chat.liveSteps.earlier")
            }
            ForEach(visible) { step in
                row(step, current: step.isRunning)
            }
            if !thought.isEmpty { thinkingRow(thought) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: steps.map(\.id))
    }

    private func row(_ step: HubLiveSteps.Step, current: Bool) -> some View {
        let open = opened.contains(step.id)
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if step.failed {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(HubTint.warm)
                } else if current {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "checkmark").font(.caption2.weight(.semibold)).foregroundStyle(HubWorkspacePalette.muted)
                }
            }
            .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(current ? step.title : step.words)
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
            if let web = step.web, !step.failed {
                Button { watch(web) } label: {
                    Label(current ? LocalizedStringKey("Watch") : LocalizedStringKey("Open"), systemImage: "globe").font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                        .padding(.horizontal, 10).frame(minHeight: 32)
                        .background(HubWorkspacePalette.accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.hub)
                .accessibilityIdentifier("hub.chat.step.watch")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let web = step.web, !step.failed { watch(web); return }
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
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(HubTint.warm)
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
                    Text("Helpers work on separate jobs. Open one to see how it is going.")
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
