import Foundation

/// A reply that is still being written, ready to be shown with its headings,
/// lists and tables.
///
/// The parts that cannot change any more are kept apart from the one that still
/// grows, so only that one is laid out again for every new word. In it, marks
/// whose other half has not been written yet are closed or held back: nobody
/// sees `**` or half a link for a moment.
public struct HubStreamingMarkdown: Equatable, Sendable {
    public let blocks: [String]
    /// A drawing is being written. Its code says nothing to the reader.
    public let drawing: Bool
    public var isEmpty: Bool { blocks.isEmpty && !drawing }

    public init(_ text: String) {
        var settled: [String] = []
        var current: [String] = []
        var fence: Fence?, fenceStart = 0
        var afterBlank = false, hasList = false
        let lines = text.components(separatedBy: "\n")

        for (index, line) in lines.enumerated() {
            let isLast = index == lines.count - 1
            let words = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                current.append(line)
                if open.isClosed(by: words) { fence = nil }
                continue
            }
            if words.isEmpty {
                current.append(line)
                afterBlank = true
                continue
            }
            let isItem = Self.matches(Self.item, line)
            let certain = !isLast || !Self.matches(Self.unclear, words)
            let starts = line.first?.isWhitespace == false && (!isItem || !hasList)
            if afterBlank, starts, certain, current.contains(where: { !$0.isEmpty }) {
                settled.append(Self.joined(current))
                current = []
                hasList = false
            }
            afterBlank = false
            if isItem { hasList = true }
            if let opened = Fence(words) { fence = opened; fenceStart = current.count }
            current.append(line)
        }

        var drawing = false
        if let fence {
            if fence.isDrawing {
                drawing = true
                current.removeSubrange(fenceStart...)
            } else if let last = current.last, current.count - 1 > fenceStart, !last.isEmpty,
                      last.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == fence.mark }) {
                // Half of the line that ends the code.
                current.removeLast()
            }
        } else {
            current = Self.tidied(current)
        }
        let tail = Self.joined(current)
        blocks = settled + (tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [tail])
        self.drawing = drawing
    }

    private static func joined(_ lines: [String]) -> String {
        var lines = lines
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    // MARK: Code

    private struct Fence {
        let mark: Character
        let length: Int
        let isDrawing: Bool

        init?(_ words: String) {
            guard let first = words.first, first == "`" || first == "~" else { return nil }
            let run = words.prefix { $0 == first }.count, rest = words.dropFirst(run)
            // A short piece of code between ``` marks on one line opens nothing.
            guard run >= 3, !rest.contains("`") else { return nil }
            mark = first
            length = run
            isDrawing = ["svg", "diagram"].contains(rest.trimmingCharacters(in: .whitespaces).lowercased())
        }

        func isClosed(by words: String) -> Bool {
            words.count >= length && words.allSatisfy { $0 == mark }
        }
    }

    // MARK: The line that is being written

    private static let item = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d{1,9}[.)])(?:\s|$)"#)
    /// Could still become a list, a heading, a rule or a table.
    private static let unclear = try! NSRegularExpression(pattern: #"^(?:\d{1,9}[.)]?|[-*+>|#=_~`]+)$"#)
    private static let halfLink = try! NSRegularExpression(pattern: #"!?\[([^\[\]\n]*)(?:\](?:\([^()\s]*)?)?$"#)

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Only the mark of a line whose words come next: "-", "##", "3.", "- [ ]", "- **".
    private static func isBare(_ words: String) -> Bool {
        let parts = words.split(whereSeparator: \.isWhitespace)
        let isTask = parts.first.map { ["-", "*", "+"].contains($0) } ?? false
        return parts.allSatisfy { part in
            if part.allSatisfy({ "-*+>|#=_~`".contains($0) }) { return true }
            if isTask, ["[", "]", "[x", "[X", "[x]", "[X]", "[]"].contains(String(part)) { return true }
            guard let end = part.last, end == "." || end == ")" else { return false }
            let number = part.dropLast()
            return (1...9).contains(number.count) && number.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }

    private static func tidied(_ lines: [String]) -> [String] {
        var lines = lines
        guard let last = lines.last else { return lines }
        // A table shows once its second line says that it is one, then row by row.
        let isRow: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        let complete = last.isEmpty ? lines.count - 1 : lines.count
        let rows = lines[..<complete].reversed().prefix(while: isRow).count
        if rows > 0 {
            let written = last.isEmpty ? rows : rows - 1
            if written < 2 { lines.removeSubrange((complete - rows)..<complete) }
            else if !last.isEmpty { lines.removeLast() }
            return lines
        }
        guard !last.isEmpty else { return lines }
        let words = last.trimmingCharacters(in: .whitespaces)
        // A picture on a line of its own shows once its address is there.
        if isBare(words) || words.hasPrefix("![") && !words.hasSuffix(")") { lines.removeLast() }
        else { lines[lines.count - 1] = closed(last) }
        return lines
    }

    /// Closes what the line has opened: bold, italic, struck out, code, a link.
    static func closed(_ line: String) -> String {
        var line = line
        let whole = NSRange(line.startIndex..., in: line)
        if let half = halfLink.firstMatch(in: line, range: whole), let range = Range(half.range, in: line),
           let label = Range(half.range(at: 1), in: line), line[..<range.lowerBound].filter({ $0 == "`" }).count % 2 == 0 {
            line = String(line[..<range.lowerBound]) + String(line[label])
        }
        var text = Array(line)
        while text.last?.isWhitespace == true { text.removeLast() }
        // Every open mark with the place where its words begin.
        var open: [(mark: String, start: Int)] = [], code: (ticks: Int, start: Int)?
        var index = 0
        while index < text.count {
            let sign = text[index]
            if sign == "\\", code == nil { index += 2; continue }
            guard sign == "`" || code == nil && (sign == "*" || sign == "~") else { index += 1; continue }
            var end = index
            while end < text.count, text[end] == sign { end += 1 }
            let run = end - index
            if sign == "`" {
                if code == nil { code = (run, end) } else if code?.ticks == run { code = nil }
                index = end
                continue
            }
            let before = index > 0 ? text[index - 1] : nil, next = end < text.count ? text[end] : nil
            let closes = before.map { !$0.isWhitespace } ?? false
            let opens = (next.map { !$0.isWhitespace } ?? false) && !(before.map { $0.isLetter || $0.isNumber } ?? false)
            var left = sign == "~" && run != 2 ? 0 : run
            while left > 0 {
                if closes, let last = open.last, last.mark.first == sign, last.mark.count <= left {
                    open.removeLast()
                    left -= last.mark.count
                } else if opens {
                    let mark = String(repeating: sign, count: min(2, left))
                    open.append((mark, end))
                    left -= mark.count
                } else {
                    // The first half of a mark, at the very end.
                    if next == nil { text.removeLast(left) }
                    left = 0
                }
            }
            index = end
        }
        if let code {
            if code.start >= text.count { text.removeLast(min(code.ticks, text.count)) }
            else { text.append(contentsOf: String(repeating: "`", count: code.ticks)) }
        }
        while text.last?.isWhitespace == true { text.removeLast() }
        for (mark, start) in open.reversed() {
            if start >= text.count { text.removeLast(min(mark.count, text.count)) }
            else { text.append(contentsOf: mark) }
        }
        while text.last?.isWhitespace == true { text.removeLast() }
        return String(text)
    }
}
