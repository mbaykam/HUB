import Foundation

/// Undo and redo for a note: what it said and where the caret was. Quick
/// typing counts as one step, so an undo takes back a phrase, not a letter.
public struct HubNoteHistory: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var markdown: String
        public var caret: Int
        public init(markdown: String, caret: Int) { self.markdown = markdown; self.caret = caret }
    }

    private var before: [Step] = []
    private var after: [Step] = []
    private var current: Step
    private var typedAt: Date?

    public init(_ start: Step) { current = start }

    public var canUndo: Bool { !before.isEmpty }
    public var canRedo: Bool { !after.isEmpty }

    public mutating func add(_ step: Step, typing: Bool, at now: Date = Date()) {
        guard step.markdown != current.markdown else { current.caret = step.caret; return }
        let goesOn = typing && typedAt.map { now.timeIntervalSince($0) < 1.5 } == true
            && before.last.map { abs(step.markdown.utf16.count - $0.markdown.utf16.count) < 80 } == true
        if !goesOn {
            before.append(current)
            if before.count > 100 { before.removeFirst() }
        }
        after = []
        current = step
        typedAt = typing ? now : nil
    }

    public mutating func undo() -> Step? {
        guard let step = before.popLast() else { return nil }
        after.append(current)
        current = step
        typedAt = nil
        return step
    }

    public mutating func redo() -> Step? {
        guard let step = after.popLast() else { return nil }
        before.append(current)
        current = step
        typedAt = nil
        return step
    }
}

extension HubNoteMarkdown {
    /// Ticked items go under the open ones of the same list. What is indented
    /// under an item goes with it.
    public static func tickedLast(_ lines: [HubNoteLine]) -> [HubNoteLine] {
        lists(lines) { items in items.filter { !$0[0].checked } + items.filter { $0[0].checked } }
    }

    /// The same lists without their ticked items. An open item under a ticked
    /// one stays and moves up to its place.
    public static func withoutTicked(_ lines: [HubNoteLine]) -> [HubNoteLine] {
        lists(lines) { items in
            items.map { item in
                item.filter { !$0.checked }.map { line in
                    var kept = line
                    if item[0].checked { kept.indent = max(0, line.indent - 1) }
                    return kept
                }
            }
        }
    }

    private static func lists(_ lines: [HubNoteLine], _ change: ([[HubNoteLine]]) -> [[HubNoteLine]]) -> [HubNoteLine] {
        var out: [HubNoteLine] = [], index = 0
        func isItem(_ line: HubNoteLine) -> Bool { line.object == nil && line.kind == .checklist }
        while index < lines.count {
            guard isItem(lines[index]) else { out.append(lines[index]); index += 1; continue }
            var items: [[HubNoteLine]] = []
            let depth = lines[index].indent
            while index < lines.count, isItem(lines[index]) {
                if lines[index].indent > depth, !items.isEmpty { items[items.count - 1].append(lines[index]) } else { items.append([lines[index]]) }
                index += 1
            }
            out += change(items).flatMap { $0 }
        }
        return out
    }
}

/// Notes under the time they were last changed, newest first.
public struct HubNotesGroup: Equatable, Identifiable, Sendable {
    public enum When: Hashable, Sendable { case today, yesterday, week, thirtyDays, month(Int), year(Int) }
    public let id: When
    public var notes: [HubNoteSummary]

    public static func groups(_ notes: [HubNoteSummary], now: Date = Date(), calendar: Calendar = .current) -> [HubNotesGroup] {
        var found: [HubNotesGroup] = []
        for note in notes.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let when = Self.when(Date(timeIntervalSince1970: note.updatedAt / 1_000), now: now, calendar: calendar)
            if found.last?.id == when { found[found.count - 1].notes.append(note) } else { found.append(HubNotesGroup(id: when, notes: [note])) }
        }
        return found
    }

    static func when(_ date: Date, now: Date, calendar: Calendar) -> When {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return .today }
        if days == 1 { return .yesterday }
        if days <= 7 { return .week }
        if days <= 30 { return .thirtyDays }
        let year = calendar.component(.year, from: date)
        return year == calendar.component(.year, from: now) ? .month(calendar.component(.month, from: date)) : .year(year)
    }
}
