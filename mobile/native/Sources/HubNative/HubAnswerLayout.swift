import Foundation

/// Small decisions about how an answer is laid out.
public enum HubAnswerLayout {
    /// A price, share, amount or time: such table columns line up on the right.
    public static func isNumber(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 20, value.contains(where: \.isNumber) else { return false }
        // Room for a unit or a currency ("12 kg", "USD 40"), not for words.
        return value.filter(\.isLetter).count <= 3
    }

    /// Whether a column holds numbers; empty cells and dashes do not count against it.
    public static func isNumberColumn(_ cells: [String]) -> Bool {
        let filled = cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !["", "-", "–", "—"].contains($0) }
        return !filled.isEmpty && filled.allSatisfy(isNumber)
    }

    /// "[ ] Buy glue" and "[x] Buy glue": done or not, and the text after the box.
    public static func checkbox(_ text: String) -> (done: Bool, length: Int)? {
        if text.hasPrefix("[ ] ") { return (false, 4) }
        if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") { return (true, 4) }
        return nil
    }
}