import Foundation

/// The part of a text that a search found, with the words it looked for marked.
public enum HubSearchMatch {
    public struct Piece: Equatable {
        public let text: String
        public let hit: Bool
    }

    /// Whether a name has these words in it: "cinar" finds "Çınar".
    public static func finds(_ query: String, in text: String) -> Bool {
        let words = dotted(query).trimmingCharacters(in: .whitespacesAndNewlines)
        return !words.isEmpty && dotted(text).range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
    /// Swift takes a dotless i for another letter. As many letters as before, so places stay the same.
    static func dotted(_ text: String) -> String { String(text.map { $0 == "ı" ? "i" : $0 }) }

    /// Starts shortly before the first match, so the match is on the first line.
    public static func excerpt(_ text: String, query: String, before: Int = 24) -> [Piece] {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = hits(in: line, query: query).first else { return pieces(line, query: query) }
        let letters = Array(line)
        guard first.lowerBound > before + 8 else { return pieces(line, query: query) }
        // Never starts in the middle of a word.
        let from = letters[(first.lowerBound - before)..<first.lowerBound].firstIndex(of: " ").map { $0 + 1 } ?? first.lowerBound
        return pieces("…" + String(letters[from...]), query: query)
    }

    /// The whole text, cut where a searched word begins and ends.
    public static func pieces(_ text: String, query: String) -> [Piece] {
        let letters = Array(text)
        var out: [Piece] = [], at = 0
        for hit in hits(in: text, query: query) {
            if hit.lowerBound > at { out.append(Piece(text: String(letters[at..<hit.lowerBound]), hit: false)) }
            out.append(Piece(text: String(letters[hit]), hit: true))
            at = hit.upperBound
        }
        if at < letters.count { out.append(Piece(text: String(letters[at...]), hit: false)) }
        return out
    }

    /// In letters from the start, in order and never overlapping. Accents,
    /// capitals and a dotless i do not matter, as in the search itself.
    private static func hits(in text: String, query: String) -> [Range<Int>] {
        let searched = dotted(text)
        var found: [Range<Int>] = []
        for word in dotted(query).split(whereSeparator: \.isWhitespace) {
            var from = searched.startIndex
            while from < searched.endIndex,
                  let match = searched.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<searched.endIndex), !match.isEmpty {
                let start = searched.distance(from: searched.startIndex, to: match.lowerBound)
                found.append(start..<(start + searched.distance(from: match.lowerBound, to: match.upperBound)))
                from = match.upperBound
            }
        }
        var out: [Range<Int>] = []
        for hit in found.sorted(by: { $0.lowerBound < $1.lowerBound }) where hit.lowerBound >= (out.last?.upperBound ?? 0) { out.append(hit) }
        return out
    }
}