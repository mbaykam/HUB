import Foundation

/// A picture line of a note: ![name|240](path "drawing:strokes on:photo w:357").
/// The width after the bar is how Obsidian writes it, so it holds there too.
public struct HubNotePicture: Equatable, Sendable {
    public var name: String
    /// In points; nil for the width of the page.
    public var width: Double?
    public var path: String
    /// For a drawing: its strokes, the photo under them and how wide the page was.
    public var strokes: String?
    public var photo: String?
    public var page: Double?
    /// A title that is not HUB's own.
    private var title: String?

    public init(name: String, path: String, width: Double? = nil, strokes: String? = nil, photo: String? = nil, page: Double? = nil) {
        self.name = name; self.path = path; self.width = width
        self.strokes = strokes; self.photo = photo; self.page = page
    }

    public init?(_ object: String) {
        guard let found = HubNoteMarkdown.image(object) else { return nil }
        path = found.path
        name = found.alt
        if let bar = found.alt.lastIndex(of: "|"), let width = Double(found.alt[found.alt.index(after: bar)...]), width >= 1, width <= 4_000 {
            name = String(found.alt[..<bar])
            self.width = width
        }
        guard let title = found.title else { return }
        guard title.hasPrefix("drawing:") else { self.title = title; return }
        for part in title.split(separator: " ") {
            if part.hasPrefix("drawing:") { strokes = String(part.dropFirst(8)) }
            else if part.hasPrefix("on:") { photo = String(part.dropFirst(3)) }
            else if part.hasPrefix("w:") { page = Double(part.dropFirst(2)) }
        }
    }

    public var markdown: String {
        let clean = name.filter { !"[]|\n".contains($0) }
        var about = title.map { " \"\($0)\"" } ?? ""
        if let strokes {
            about = " \"drawing:\(strokes)" + (photo.map { " on:\($0)" } ?? "") + (page.map { " w:\(Int($0.rounded()))" } ?? "") + "\""
        }
        return "![\(clean)\(width.map { "|\(Int($0.rounded()))" } ?? "")](\(path)\(about))"
    }
}
