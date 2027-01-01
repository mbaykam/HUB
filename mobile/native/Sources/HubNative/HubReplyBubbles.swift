import Foundation

/// One piece of a reply as the chat draws it.
public enum HubReplyPart: Equatable, Sendable {
    /// Words, in a bubble on the assistant's side.
    case bubble(String)
    /// A table, code, pictures or a drawing: these need the whole width.
    case wide(String)

    public var source: String {
        switch self { case .bubble(let text), .wide(let text): return text }
    }
}

/// Cuts a reply into a few bubbles, the way a person would send it.
///
/// A cut is only made between paragraphs and never depends on what comes later,
/// so bubbles that are already there stay as they are while the rest is written.
/// Each one may be longer than the one before: a long answer gets a few bubbles
/// and not twenty.
public enum HubReplyBubbles {
    static let sizes = [240, 420, 760, 1_300, 2_400]

    public static func split(_ source: String) -> [HubReplyPart] {
        // Links may be explained at the end of the text; cut apart they would not work.
        if matches(reference, source) { return source.isEmpty ? [] : [.bubble(source)] }
        var parts: [HubReplyPart] = [], words = "", bubbles = 0
        func close() {
            if !words.isEmpty { parts.append(.bubble(words)); bubbles += 1 }
            words = ""
        }
        for block in blocks(source) {
            switch block {
            case .wide(let text):
                close()
                // Pictures below each other are one strip.
                if case .wide(let before)? = parts.last, isPicture(before), isPicture(text) { parts[parts.count - 1] = .wide(before + "\n" + text) }
                else { parts.append(block) }
            case .bubble(let text):
                let size = sizes[min(bubbles, sizes.count - 1)]
                if !words.isEmpty, belongsApart(words, text, size: size) { close() }
                words += words.isEmpty ? text : "\n\n" + text
            }
        }
        close()
        return parts
    }

    private static func belongsApart(_ words: String, _ next: String, size: Int) -> Bool {
        let last = words.components(separatedBy: "\n").last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
        let trimmed = last.trimmingCharacters(in: .whitespaces)
        // A heading, or words that announce what follows, stay with it.
        if trimmed.hasPrefix("#") || trimmed.hasSuffix(":") || trimmed.hasSuffix(":**") { return false }
        // The next point of the same list, or more about the last one.
        let insideList = matches(item, last) || last.first?.isWhitespace == true
        if insideList, matches(item, next) || next.first?.isWhitespace == true { return words.count >= size * 3 }
        if next.hasPrefix("#") { return words.count >= size / 2 }
        return words.count >= size
    }

    private static func blocks(_ source: String) -> [HubReplyPart] {
        var result: [HubReplyPart] = [], text: [String] = [], table: [String] = [], code: [String] = [], fence: (mark: Character, length: Int)?
        func flushText() {
            let words = text.joined(separator: "\n")
            if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(.bubble(words)) }
            text = []
        }
        func flushTable() {
            if !table.isEmpty { result.append(.wide(table.joined(separator: "\n"))) }
            table = []
        }
        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                code.append(line)
                if trimmed.count >= open.length, trimmed.allSatisfy({ $0 == open.mark }) {
                    result.append(.wide(code.joined(separator: "\n")))
                    code = []; fence = nil
                }
                continue
            }
            // Code that is indented belongs to a point of a list.
            if line.first?.isWhitespace != true, let mark = trimmed.first, mark == "`" || mark == "~" {
                let run = trimmed.prefix { $0 == mark }.count
                if run >= 3, !trimmed.dropFirst(run).contains("`") {
                    flushText(); flushTable()
                    fence = (mark, run); code = [line]
                    continue
                }
            }
            if line.hasPrefix("|") { flushText(); table.append(line); continue }
            flushTable()
            if isPicture(line) { flushText(); result.append(.wide(line)); continue }
            if trimmed.isEmpty { flushText() } else { text.append(line) }
        }
        if fence != nil { result.append(.wide(code.joined(separator: "\n"))) }
        flushText(); flushTable()
        return result
    }

    private static let item = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d{1,9}[.)])\s"#)
    private static let picture = try! NSRegularExpression(pattern: #"^\s*!\[[^\]]*\]\(https://[^)\s]+\)\s*$"#)
    private static let reference = try! NSRegularExpression(pattern: #"(?m)^\[[^\]\n]+\]:\s*\S"#)

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    private static func isPicture(_ text: String) -> Bool {
        matches(picture, text.components(separatedBy: "\n").last ?? text)
    }
}
