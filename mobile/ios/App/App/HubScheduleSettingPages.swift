import SwiftUI
import HubNative

/// A page with one text to write, and its name when it has one.
@MainActor
struct HubScheduleTextPage: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    let footer: LocalizedStringKey?
    let save: (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String?
    @State private var text: String
    @State private var saving = false

    init(title: LocalizedStringKey, hint: LocalizedStringKey, footer: LocalizedStringKey? = nil, text: String, name: String? = nil,
         save: @escaping (String, String) async -> Bool) {
        self.title = title
        self.hint = hint
        self.footer = footer
        self.save = save
        _name = State(initialValue: name)
        _text = State(initialValue: text)
    }

    private var ready: Bool {
        guard name != nil else { return true }
        return ![name ?? "", text].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        HubForm {
            if name != nil {
                Section("Name") {
                    TextField("Name", text: Binding(get: { name ?? "" }, set: { name = $0 }), prompt: Text.hint("Name")).accessibilityLabel("Name")
                }
            }
            Section {
                TextEditor(text: $text).frame(minHeight: 160)
                    .hubWritingArea(hint, empty: text.isEmpty)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("hub.schedule.editor")
            } footer: { if let footer { Text(footer).foregroundStyle(.secondary) } }
        }
        .disabled(saving)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { HubScheduleSaveButton(saving: $saving, ready: ready) { await save(name ?? "", text) } done: { dismiss() } }
    }
}

/// Save at the top right; the page closes once HUB has it.
struct HubScheduleSaveButton: ToolbarContent {
    @Binding var saving: Bool
    let ready: Bool
    let save: @MainActor () async -> Bool
    let done: @MainActor () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
                saving = true
                Task { @MainActor in
                    if await save() { done() }
                    saving = false
                }
            }
            .disabled(saving || !ready)
        }
    }
}

/// When it happens.
@MainActor
struct HubScheduleTimePage: View {
    @State var draft: HubScheduleDraft
    let save: (HubScheduleDraft) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    var body: some View {
        HubForm { HubScheduleWhenFields(draft: $draft) }
            .disabled(saving)
            .navigationTitle("When")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { HubScheduleSaveButton(saving: $saving, ready: draft.isValid) { await save(draft) } done: { dismiss() } }
    }
}

/// When a task ends by itself.
@MainActor
struct HubScheduleStopPage: View {
    let save: (Any) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var told: Bool
    @State private var hasEnd: Bool
    @State private var end: Date
    @State private var saving = false

    init(stop: HubSchedule.Stop?, save: @escaping (Any) async -> Bool) {
        self.save = save
        _told = State(initialValue: stop?.told == true)
        _hasEnd = State(initialValue: stop?.at != nil)
        _end = State(initialValue: stop?.at.map { Date(timeIntervalSince1970: $0 / 1_000) } ?? Date().addingTimeInterval(30 * 86_400))
    }

    var body: some View {
        HubForm {
            Section {
                Toggle("After it tells me something", isOn: $told).accessibilityIdentifier("hub.schedule.stop.told")
                Toggle("On a day", isOn: $hasEnd)
                if hasEnd { DatePicker("Last day", selection: $end, in: Date()..., displayedComponents: .date) }
            } footer: {
                Text(told || hasEnd ? "It then moves to Finished, where you can start it again." : "It goes on until you pause or delete it.").foregroundStyle(.secondary)
            }
        }
        .disabled(saving)
        .navigationTitle("Stop")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { HubScheduleSaveButton(saving: $saving, ready: true) { await save(command) } done: { dismiss() } }
    }

    private var command: Any {
        guard told || hasEnd else { return NSNull() }
        var stop: [String: Any] = [:]
        if told { stop["told"] = true }
        // The whole last day counts.
        if hasEnd, let next = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) {
            stop["at"] = Int64(next.timeIntervalSince1970 * 1_000) - 60_000
        }
        return stop
    }
}

/// What makes HUB look closer at a page it watches.
@MainActor
struct HubScheduleRulePage: View {
    let save: ([String: Any]) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var rule: String
    @State private var value: String
    @State private var saving = false

    init(watch: HubSchedule.Watch, save: @escaping ([String: Any]) async -> Bool) {
        self.save = save
        _rule = State(initialValue: watch.rule)
        _value = State(initialValue: watch.value ?? "")
    }

    static func words(_ watch: HubSchedule.Watch) -> String {
        let value = watch.value ?? ""
        switch watch.rule {
        case "contains": return String(localized: "“\(value)” on the page")
        case "not-contains": return String(localized: "“\(value)” gone")
        case "above": return String(localized: "More than \(value)")
        case "below": return String(localized: "Less than \(value)")
        default: return String(localized: "Any change")
        }
    }

    var body: some View {
        HubForm {
            Section {
                Picker("Looks for", selection: $rule) {
                    Text("Any change").tag("changed")
                    Text("Words that appear").tag("contains")
                    Text("Words that go away").tag("not-contains")
                    Text("A number above").tag("above")
                    Text("A number below").tag("below")
                }
                .pickerStyle(.menu)
                if rule != "changed" {
                    TextField("Words or number", text: $value, prompt: Text.hint("Words or number"))
                        .keyboardType(rule == "above" || rule == "below" ? .decimalPad : .default)
                }
            }
        }
        .disabled(saving)
        .navigationTitle("Looks for")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            HubScheduleSaveButton(saving: $saving, ready: rule == "changed" || !value.trimmingCharacters(in: .whitespaces).isEmpty) {
                await save(rule == "changed" ? ["rule": rule] : ["rule": rule, "value": value.trimmingCharacters(in: .whitespaces)])
            } done: { dismiss() }
        }
    }
}
