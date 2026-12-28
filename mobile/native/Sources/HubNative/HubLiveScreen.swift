import Foundation
import CoreGraphics

/// One picture of the PC (or of the assistant's browser): the whole of it, or
/// only the parts that changed since the picture before.
public struct HubLivePicture: Equatable {
    public struct Area: Equatable {
        public let rect: CGRect
        public let jpeg: Data
    }
    public enum Pointer: UInt8 { case none, arrow, text, hand, leftRight, upDown, busy }

    public let sequence: UInt32
    public let whole: Bool
    /// The real screen, which taps are measured in.
    public let screen: CGSize
    /// The size the parts are drawn in; smaller than the screen in the small window.
    public let size: CGSize
    public let pointerAt: CGPoint
    public let pointer: Pointer
    public let areas: [Area]

    /// Nil for anything that is not a complete, sensible picture.
    public init?(_ data: Data) {
        var reader = Reader(data)
        guard reader.byte() == 1, let sequence = reader.uint32(), let whole = reader.byte(),
              let screenWidth = reader.uint16(), let screenHeight = reader.uint16(),
              let width = reader.uint16(), let height = reader.uint16(),
              let x = reader.uint16(), let y = reader.uint16(),
              let pointer = reader.byte(), let count = reader.byte(),
              screenWidth > 0, screenHeight > 0, width > 0, height > 0 else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: Int(width), height: Int(height))
        var areas: [Area] = []
        for _ in 0..<count {
            guard let left = reader.uint16(), let top = reader.uint16(), let across = reader.uint16(), let down = reader.uint16(),
                  let length = reader.uint32(), let jpeg = reader.bytes(Int(length)) else { return nil }
            let rect = CGRect(x: Int(left), y: Int(top), width: Int(across), height: Int(down))
            guard across > 0, down > 0, bounds.contains(rect) else { return nil }
            areas.append(Area(rect: rect, jpeg: jpeg))
        }
        self.sequence = sequence
        self.whole = whole == 1
        self.areas = areas
        self.pointer = Pointer(rawValue: pointer) ?? .arrow
        screen = CGSize(width: Int(screenWidth), height: Int(screenHeight))
        size = CGSize(width: Int(width), height: Int(height))
        pointerAt = CGPoint(x: Int(Int16(bitPattern: x)), y: Int(Int16(bitPattern: y)))
    }

    /// Little-endian numbers, never read past the end.
    private struct Reader {
        private let data: Data
        private var at: Data.Index
        init(_ data: Data) { self.data = data; at = data.startIndex }
        mutating func bytes(_ count: Int) -> Data? {
            guard count >= 0, data.endIndex - at >= count else { return nil }
            defer { at += count }
            return data.subdata(in: at..<(at + count))
        }
        mutating func byte() -> UInt8? { bytes(1)?.first }
        mutating func uint16() -> UInt16? { bytes(2).map { UInt16($0[0]) | UInt16($0[1]) << 8 } }
        mutating func uint32() -> UInt32? {
            bytes(4).map { UInt32($0[0]) | UInt32($0[1]) << 8 | UInt32($0[2]) << 16 | UInt32($0[3]) << 24 }
        }
    }
}

/// Something the assistant is doing right now.
public struct HubLiveWork: Decodable, Equatable, Identifiable {
    public enum Kind: String { case pc, browser }
    public let id: String
    public let kind: Kind
    public let sessionId: String
    /// The current step in plain words.
    public let text: String
    public let ended: Bool

    private enum Keys: String, CodingKey { case id, kind, sessionId, text, endedAt }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        guard let kind = Kind(rawValue: try values.decode(String.self, forKey: .kind)) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: values, debugDescription: "Unknown kind of work")
        }
        self.kind = kind
        sessionId = try values.decodeIfPresent(String.self, forKey: .sessionId) ?? ""
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        ended = try values.decodeIfPresent(Double.self, forKey: .endedAt) != nil
    }

    public init(id: String, kind: Kind, sessionId: String = "", text: String = "", ended: Bool = false) {
        self.id = id; self.kind = kind; self.sessionId = sessionId; self.text = text; self.ended = ended
    }
}

/// What HUB says on the live connection.
public enum HubLiveMessage: Equatable {
    case hello(key: String)
    /// `owner` is true while somebody controls the PC from a phone.
    case work([HubLiveWork], owner: Bool)
    case beat
    /// Why there is no picture.
    case trouble(String)
    case control(id: String)
    case controlEnded(why: String, text: String?)
    case inputDropped(late: Bool)
    /// Something about control the owner should know; empty when it is over.
    /// `behind`: a window of an administrator is in front, and showing the desktop helps.
    case notice(String, behind: Bool)
    /// Windows shows a screen of its own (a permission prompt, the lock screen), which HUB cannot see.
    /// `ready`: the PC has the program that can. `offer`: its installer is waiting for an iPhone, with this key.
    case guarded(shown: Bool, ready: Bool, offer: Data?)
    /// The sealed line to that program is over.
    case sealedEnded
    /// Said by a newer HUB.
    case unknown

    private struct Wire: Decodable {
        struct Item: Decodable {
            let work: HubLiveWork?
            init(from decoder: Decoder) throws { work = try? HubLiveWork(from: decoder) }
        }
        let t: String
        let key: String?
        let items: [Item]?
        let owner: Bool?
        let text: String?
        let on: Bool?
        let id: String?
        let why: String?
        let behind: Bool?
        let shown: Bool?
        let ready: Bool?
        let offer: String?
    }

    public init?(_ text: String) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)) else { return nil }
        switch wire.t {
        case "hello":
            guard let key = wire.key else { return nil }
            self = .hello(key: key)
        case "work": self = .work((wire.items ?? []).compactMap(\.work), owner: wire.owner ?? false)
        case "beat": self = .beat
        case "screen": self = .trouble(wire.text ?? "")
        case "control":
            if wire.on == true, let id = wire.id { self = .control(id: id) }
            else { self = .controlEnded(why: wire.why ?? "", text: wire.text) }
        case "dropped": self = .inputDropped(late: wire.why == "late")
        case "guard": self = .guarded(shown: wire.shown ?? false, ready: wire.ready ?? false, offer: wire.offer.flatMap { Data(base64Encoded: $0) })
        case "sealed": self = .sealedEnded
        case "notice": self = .notice(wire.text ?? "", behind: wire.behind ?? false)
        default: self = .unknown
        }
    }

    /// What to tell the owner when control ends without them asking for it.
    public static func words(forEnd why: String, text: String?) -> String? {
        if let text, !text.isEmpty { return text }
        switch why {
        case "released", "closed": return nil
        case "moved": return "Another phone took control."
        case "lost": return "The connection dropped, so control ended."
        case "idle": return "Control ended because nothing happened for a few minutes."
        case "signed-out": return "Sign in to HUB again."
        default: return "Control ended."
        }
    }
}

/// What the owner does on the PC, in pixels of its screen.
public enum HubLiveInput: Equatable {
    public enum Button: String { case left = "l", right = "r" }
    case move(CGPoint)
    case down(Button)
    /// A press with keys held, such as "ctrl"; they come up with the button.
    case downHolding(Button, String)
    case up(Button)
    /// 120 is one notch of a mouse wheel; positive scrolls up, or to the right.
    case wheel(Int, horizontal: Bool)
    case text(String)
    /// "ctrl+c"
    case keys(String)

    var wire: [Any] {
        switch self {
        case .move(let point): return ["m", Int(point.x.rounded()), Int(point.y.rounded())]
        case .down(let button): return ["d", button.rawValue]
        case .downHolding(let button, let keys): return ["d", button.rawValue, keys]
        case .up(let button): return ["u", button.rawValue]
        case .wheel(let delta, let horizontal): return ["w", delta, horizontal]
        case .text(let text): return ["t", text]
        case .keys(let keys): return ["k", keys]
        }
    }
}

/// Collects input between two sends, so fast fingers do not fill the line.
public struct HubLiveOutbox {
    public static let eventsPerMessage = 48
    static let textPerEvent = 500, textPerMessage = 1_500
    private var waiting: [HubLiveInput] = []
    private var number = 0
    public init() {}
    public var isEmpty: Bool { waiting.isEmpty }

    public mutating func add(_ inputs: [HubLiveInput]) {
        for input in inputs {
            switch (waiting.last, input) {
            // Only the last of several places in a row matters.
            case (.move?, .move): waiting[waiting.count - 1] = input
            case (.wheel(let before, let was)?, .wheel(let delta, let horizontal)) where was == horizontal:
                waiting[waiting.count - 1] = .wheel(max(-2_400, min(2_400, before + delta)), horizontal: horizontal)
            case (_, .text(let text)): waiting += Self.pieces(text).map(HubLiveInput.text)
            default: waiting.append(input)
            }
        }
    }

    /// Forgets what was not sent yet, except letting go of a button.
    public mutating func drop() { waiting.removeAll { if case .up = $0 { return false } else { return true } } }

    /// Everything waiting, for a line that numbers its messages itself.
    public mutating func takeAll() -> [[HubLiveInput]] {
        defer { waiting = [] }
        return stride(from: 0, to: waiting.count, by: 8).map { Array(waiting[$0..<min($0 + 8, waiting.count)]) }
    }

    /// The messages to send now, in order.
    public mutating func take(control id: String, at milliseconds: Double) -> [String] {
        var messages: [String] = []
        while !waiting.isEmpty {
            var batch: [HubLiveInput] = [], letters = 0
            while let next = waiting.first, batch.count < Self.eventsPerMessage {
                if case .text(let text) = next {
                    if !batch.isEmpty, letters + text.utf16.count > Self.textPerMessage { break }
                    letters += text.utf16.count
                }
                batch.append(waiting.removeFirst())
            }
            number += 1
            let body: [String: Any] = ["t": "in", "id": id, "n": number, "at": milliseconds, "e": batch.map(\.wire)]
            if let data = try? JSONSerialization.data(withJSONObject: body) { messages.append(String(decoding: data, as: UTF8.self)) }
        }
        return messages
    }

    /// Never cuts a character (an emoji, a letter with an accent) in two.
    static func pieces(_ text: String) -> [String] {
        var pieces: [String] = [], piece = "", length = 0
        for character in text {
            let size = String(character).utf16.count
            if length + size > textPerEvent, !piece.isEmpty { pieces.append(piece); piece = ""; length = 0 }
            piece.append(character); length += size
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }
}

/// The other messages the phone sends.
public enum HubLiveRequest: Equatable {
    public enum Source: Equatable { case pc, browser(sessionID: String?) }
    case beat(Double)
    case drawn(UInt32)
    case watch(Source, full: Bool)
    case unwatch
    case control(key: String)
    case release
    /// Shows the desktop when an administrator window is in the way.
    case aside
    /// For the program that shows Windows' own screens: a new conversation, then what is said in it.
    case sealOpen(control: String, Data)
    case seal(control: String, Data, hands: Bool)
    case unseal
    /// This iPhone's key, for the installer that waits for it.
    case pair(Data)

    public var text: String {
        var body: [String: Any]
        switch self {
        case .beat(let at): body = ["t": "beat", "at": at]
        case .drawn(let sequence): body = ["t": "ack", "n": Int(sequence)]
        case .watch(let source, let full):
            body = ["t": "watch", "size": full ? "full" : "small"]
            switch source {
            case .pc: body["source"] = "pc"
            case .browser(let session):
                body["source"] = "browser"
                if let session, !session.isEmpty { body["sessionId"] = session }
            }
        case .unwatch: body = ["t": "unwatch"]
        case .control(let key): body = ["t": "control", "key": key]
        case .release: body = ["t": "release"]
        case .aside: body = ["t": "aside"]
        case .sealOpen(let control, let key): body = ["t": "seal", "id": control, "open": key.base64EncodedString()]
        case .seal(let control, let data, let hands): body = ["t": "seal", "id": control, "d": data.base64EncodedString(), "hands": hands]
        case .unseal: body = ["t": "unseal"]
        case .pair(let key): body = ["t": "pair", "key": key.base64EncodedString()]
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// When to try again after the connection dropped, and how old the picture is.
public enum HubLiveHealth {
    public static func delay(afterFailures failures: Int) -> Double {
        let steps: [Double] = [0.3, 1, 2, 4, 8, 15]
        return steps[min(max(failures, 1), steps.count) - 1]
    }
    /// HUB sends something at least every second, so silence means trouble.
    public static func note(connected: Bool, pictureAge: Double?) -> String? {
        guard let age = pictureAge else { return connected ? nil : "Connecting" }
        if age < 3 { return connected ? nil : "Reconnecting" }
        let old = age < 60 ? "\(Int(age)) s" : "\(Int(age / 60)) min"
        return connected ? "This picture is \(old) old" : "Reconnecting, this picture is \(old) old"
    }
}
