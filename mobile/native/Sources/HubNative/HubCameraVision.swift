import CoreGraphics
import Foundation

/// Things the phone recognised on a camera frame, numbered as drawn on it.
/// Coordinates are fractions of the frame, top-left origin.
public struct HubVisionScene: Equatable, Sendable {
    public struct Mark: Codable, Equatable, Sendable {
        public let id: Int
        public let label: String?
        public let text: String?
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public init(id: Int, label: String?, text: String?, x: Double, y: Double, width: Double, height: Double) {
            self.id = id; self.label = label; self.text = text
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    public var marks: [Mark]

    public init(marks: [Mark]) { self.marks = marks }

    /// Base64url JSON for the `x-hub-screen-scene` header, trimmed to stay
    /// well inside header limits: at most 20 marks and short strings.
    public var headerValue: String {
        let trimmed = marks.prefix(20).map { mark in
            Mark(id: mark.id, label: mark.label.map { String($0.prefix(40)) }, text: mark.text.map { String($0.prefix(80)) },
                 x: Self.clamp(mark.x), y: Self.clamp(mark.y), width: Self.clamp(mark.width), height: Self.clamp(mark.height))
        }
        struct Payload: Encodable { let marks: [Mark] }
        let data = (try? JSONEncoder().encode(Payload(marks: trimmed))) ?? Data("{\"marks\":[]}".utf8)
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (min(1, max(0, value)) * 1000).rounded() / 1000
    }
}

/// Names on the live picture for things the phone recognised: each name once,
/// never over another name or over what the assistant is pointing out.
public enum HubCameraNames {
    public struct Thing: Equatable, Sendable {
        public let id: Int
        public let label: String
        public let text: String?
        public let box: CGRect
        public init(id: Int, label: String, text: String?, box: CGRect) { self.id = id; self.label = label; self.text = text; self.box = box }

        /// What to call it: its own words, or what it is. A shape the phone
        /// could not name gets nothing; "Object" helps nobody.
        public var name: String? {
            if let words = text?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty {
                return words.count <= 24 ? words : words.prefix(23).trimmingCharacters(in: .whitespaces) + "…"
            }
            return ["Text", "Panel", "Object", "Fingertip"].contains(label) ? nil : label
        }
    }

    public struct Placed: Equatable, Sendable {
        public let id: Int
        public let name: String
        public let box: CGRect
    }

    /// `taken` holds the assistant's own labels, `pointed` the spots it points
    /// at and `said` the names it already shows.
    public static func place(_ things: [Thing], in area: CGRect, taken: [CGRect] = [], pointed: [CGPoint] = [],
                             said: [String] = [], limit: Int = 6) -> [Placed] {
        var used = Set(said.map(key)), boxes = taken, placed: [Placed] = []
        // First seen comes first, so names do not swap while the camera moves.
        for thing in things.sorted(by: { $0.id < $1.id }) where placed.count < limit {
            guard let name = thing.name, !used.contains(key(name)), !pointed.contains(where: { thing.box.contains($0) }) else { continue }
            let size = CGSize(width: CGFloat(name.count) * 7.6 + 26, height: 26)
            let centers = [CGPoint(x: thing.box.midX, y: thing.box.midY),
                           CGPoint(x: thing.box.midX, y: thing.box.minY - 17),
                           CGPoint(x: thing.box.midX, y: thing.box.maxY + 17)]
            let spots = centers.map { CGRect(x: $0.x - size.width / 2, y: $0.y - size.height / 2, width: size.width, height: size.height) }
            let free = spots.first { box in
                area.contains(box) && !boxes.contains(where: { $0.insetBy(dx: -4, dy: -4).intersects(box) })
            }
            guard let free else { continue }
            used.insert(key(name)); boxes.append(free)
            placed.append(Placed(id: thing.id, name: name, box: free))
        }
        return placed
    }

    private static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Overlays an assistant pinned into the live camera view. A point or box is
/// a fraction of the frame with `sequence`; a mark follows the recognised thing.
public struct HubCameraOverlay: Decodable, Equatable, Sendable {
    public enum Style: String, Decodable, Sendable { case arrow, circle, box, label, step, text, path, area, cross }

    public struct Item: Decodable, Equatable, Sendable {
        public let mark: Int?
        public let x: Double?
        public let y: Double?
        public let width: Double?
        public let height: Double?
        public let style: Style
        public let label: String?
        public let step: Int?
        /// Along the way, or around the edge.
        public let points: [CGPoint]?
        /// What a text card says.
        public let text: String?

        public init(mark: Int? = nil, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil,
                    style: Style, label: String? = nil, step: Int? = nil, points: [CGPoint]? = nil, text: String? = nil) {
            self.mark = mark; self.x = x; self.y = y; self.width = width; self.height = height
            self.style = style; self.label = label; self.step = step; self.points = points; self.text = text
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            mark = try container.decodeIfPresent(Int.self, forKey: .mark)
            x = try container.decodeIfPresent(Double.self, forKey: .x)
            y = try container.decodeIfPresent(Double.self, forKey: .y)
            width = try container.decodeIfPresent(Double.self, forKey: .width)
            height = try container.decodeIfPresent(Double.self, forKey: .height)
            // An unknown future style still shows, as a ring.
            style = (try? container.decode(Style.self, forKey: .style)) ?? .circle
            label = try container.decodeIfPresent(String.self, forKey: .label)
            step = try container.decodeIfPresent(Int.self, forKey: .step)
            points = try container.decodeIfPresent([[Double]].self, forKey: .points)?.map { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : CGPoint(x: -1, y: -1) }
            text = try container.decodeIfPresent(String.self, forKey: .text).map { String($0.prefix(160)) }
        }

        private enum CodingKeys: String, CodingKey { case mark, x, y, width, height, style, label, step, points, text }

        /// A mark, or a point inside the frame; anything else is not drawn.
        public var isDrawable: Bool {
            if style == .path || style == .area {
                guard let points, points.count >= (style == .area ? 3 : 2), points.count <= 8 else { return false }
                return points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
            }
            if style == .text, text?.isEmpty != false { return false }
            if let mark { return (1...99).contains(mark) }
            guard let x, let y, (0...1).contains(x), (0...1).contains(y) else { return false }
            if width == nil && height == nil { return true }
            guard let width, let height else { return false }
            return width > 0 && height > 0 && x + width <= 1.0001 && y + height <= 1.0001
        }
    }

    public let id: String
    public let items: [Item]
    public let note: String
    public let sequence: Int
    public let clear: Bool

    public var drawable: [Item] { Array(items.prefix(8).filter(\.isDrawable)) }
}
