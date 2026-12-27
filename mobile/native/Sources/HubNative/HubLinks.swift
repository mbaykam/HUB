import Foundation

/// Web and mail addresses in plain text, so that every one of them can be tapped.
public enum HubLinks {
    public struct Found: Equatable, Sendable {
        public let range: Range<String.Index>
        public let url: URL
        /// Written out with https://, not just a name such as example.com.
        public let full: Bool
    }

    /// Endings that are far more often a file than a site when nothing else says so.
    private static let files: Set<String> = ["md", "py", "sh", "rs", "ps", "cc", "mm", "zip", "mov"]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    public static func find(in text: String) -> [Found] {
        // Most messages have none, and this is far quicker than looking for them.
        guard text.contains(where: { $0 == "." || $0 == "@" || $0 == ":" }), let detector else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text), let url = match.url else { return nil }
            let words = text[range]
            guard let safe = address(url, written: String(words)) else { return nil }
            return Found(range: range, url: safe, full: words.contains("://"))
        }
    }

    /// Only what Safari or Mail opens, and never one that hides a user name or password.
    public static func opens(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host?.isEmpty == false && url.user == nil && url.password == nil
        case "mailto": return true
        default: return false
        }
    }

    private static func address(_ url: URL, written: String) -> URL? {
        guard opens(url) else { return nil }
        guard !written.contains("://"), url.scheme?.lowercased() == "http" else { return url }
        // "notes.md" is a file; "example.md/page" and "www.example.md" are sites.
        if !written.contains("/"), !written.lowercased().hasPrefix("www."),
           let ending = url.host?.split(separator: ".").last, files.contains(ending.lowercased()) { return nil }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        return parts?.url ?? url
    }

    /// The same words, with their addresses as links.
    public static func linked(_ text: String) -> AttributedString {
        var result = AttributedString()
        var place = text.startIndex
        for found in find(in: text) where found.range.lowerBound >= place {
            result.append(AttributedString(String(text[place..<found.range.lowerBound])))
            var link = AttributedString(String(text[found.range]))
            link.link = found.url
            result.append(link)
            place = found.range.upperBound
        }
        result.append(AttributedString(String(text[place...])))
        return result
    }
}
