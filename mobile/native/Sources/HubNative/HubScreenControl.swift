import Foundation
import CoreGraphics

/// Where the PC's screen lies on the phone: zoomed and moved, and back from a
/// finger to the exact pixel under it.
public struct HubScreenMap: Equatable {
    /// The part of the phone's screen the picture may use.
    public var area: CGRect { didSet { settle() } }
    /// The PC's screen in its own pixels.
    public var screen: CGSize { didSet { if screen != oldValue { center = CGPoint(x: screen.width / 2, y: screen.height / 2); settle() } } }
    /// 1 shows the whole screen.
    public private(set) var zoom: CGFloat = 1
    /// The PC pixel in the middle of `area`.
    public private(set) var center: CGPoint

    public init(area: CGRect, screen: CGSize) {
        self.area = area; self.screen = screen
        center = CGPoint(x: screen.width / 2, y: screen.height / 2)
        settle()
    }

    /// Points on the phone for one pixel of the PC.
    public var scale: CGFloat {
        guard screen.width > 0, screen.height > 0, area.width > 0, area.height > 0 else { return 1 }
        return min(area.width / screen.width, area.height / screen.height) * zoom
    }
    /// Up to three points for a pixel: enough for the smallest buttons.
    public var largestZoom: CGFloat { max(2, 3 / (scale / zoom)) }

    /// The whole picture on the phone; larger than `area` when zoomed in.
    public var frame: CGRect {
        CGRect(x: area.midX - center.x * scale, y: area.midY - center.y * scale, width: screen.width * scale, height: screen.height * scale)
    }
    public func pixel(at point: CGPoint) -> CGPoint {
        clamped(CGPoint(x: center.x + (point.x - area.midX) / scale, y: center.y + (point.y - area.midY) / scale))
    }
    public func point(of pixel: CGPoint) -> CGPoint {
        CGPoint(x: area.midX + (pixel.x - center.x) * scale, y: area.midY + (pixel.y - center.y) * scale)
    }
    public func clamped(_ pixel: CGPoint) -> CGPoint {
        CGPoint(x: min(max(pixel.x, 0), max(screen.width - 1, 0)), y: min(max(pixel.y, 0), max(screen.height - 1, 0)))
    }

    /// Zooms while the pixel under the fingers stays under them.
    public mutating func zoom(by factor: CGFloat, around point: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        let before = scale
        let kept = CGPoint(x: center.x + (point.x - area.midX) / before, y: center.y + (point.y - area.midY) / before)
        zoom = min(max(zoom * factor, 1), largestZoom)
        center = CGPoint(x: kept.x - (point.x - area.midX) / scale, y: kept.y - (point.y - area.midY) / scale)
        settle()
    }
    public mutating func pan(by distance: CGSize) {
        center = CGPoint(x: center.x - distance.width / scale, y: center.y - distance.height / scale)
        settle()
    }
    /// Moves just enough to keep a pixel in sight, for example the pointer.
    public mutating func keepInSight(_ pixel: CGPoint, margin: CGFloat = 44) {
        let at = point(of: pixel), inside = area.insetBy(dx: min(margin, area.width / 4), dy: min(margin, area.height / 4))
        let move = CGSize(width: min(max(at.x, inside.minX), inside.maxX) - at.x, height: min(max(at.y, inside.minY), inside.maxY) - at.y)
        if abs(move.width) > 0.5 || abs(move.height) > 0.5 { pan(by: move) }
    }

    /// Puts a pixel in the middle at a given size: `points` on the phone for one pixel.
    public mutating func focus(on pixel: CGPoint, points: CGFloat) {
        guard points.isFinite, points > 0 else { return }
        zoom = points / (scale / zoom)
        center = pixel
        settle()
    }
    /// Smallest size at which the PC's letters can be read while typing.
    public static let readable: CGFloat = 0.75

    /// No empty space next to the picture, and the middle when it is smaller.
    private mutating func settle() {
        zoom = min(max(zoom, 1), largestZoom)
        func settled(_ value: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat {
            let half = room / 2 / scale
            return length <= half * 2 ? length / 2 : min(max(value, half), length - half)
        }
        center = CGPoint(x: settled(center.x, screen.width, area.width), y: settled(center.y, screen.height, area.height))
    }
}

/// Turns fingers on the picture into what a mouse would do.
///
/// Touch: tap clicks where you tap, hold is a right click, one finger drags,
/// two scroll. Trackpad: one finger moves the pointer, a tap clicks at it, tap
/// and then move drags. In both, two fingers tap for a right click and pinch
/// to zoom. While only watching, one finger moves the zoomed picture.
public struct HubScreenGestures {
    public enum Mode: Equatable { case watch, touch, trackpad }
    public enum Output: Equatable {
        case input(HubLiveInput)
        case zoom(CGFloat, around: CGPoint)
        case pan(CGSize)
        /// A right click happened under a finger that is still down.
        case feel
        /// A single tap while only watching: show or hide the buttons.
        case tapped
    }

    static let slop: CGFloat = 9, holdTime = 0.5, dragDelay = 0.09, doubleTime = 0.4, doubleDistance: CGFloat = 34, twoTapTime = 0.35
    /// Wheel units for one pixel of the PC: a notch of 120 moves most pages about 57 pixels.
    static let wheelPerPixel: CGFloat = 2.1

    public var mode: Mode { didSet { if mode != oldValue { state = fingersDown ? .waiting : .idle; lastTap = nil } } }
    /// A mouse button beside the trackpad is down: fingers only move, they do not click.
    public var pressed = false {
        didSet {
            guard pressed != oldValue, case .one(var one) = state, !one.moving else { return }
            // This finger has had its part in the click; now it only moves.
            one.moving = true
            state = .one(one)
        }
    }
    /// Where the pointer is, as far as the phone knows.
    public private(set) var pointer: CGPoint = .zero

    private struct One {
        let id: Int, start: CGPoint, since: Double
        var last: CGPoint, lastAt: Double
        var moving = false, holding = false
        /// Trackpad: this touch came right after a tap, so moving it drags.
        let afterTap: Bool
    }
    private struct Two {
        enum Kind { case undecided, scroll(vertical: Bool), zoom }
        let since: Double, start: CGPoint, startSpread: CGFloat
        var kind = Kind.undecided
        var center: CGPoint, spread: CGFloat, at: Double
        var rest: CGFloat = 0, speed: CGFloat = 0
    }
    private enum State {
        case idle, one(One), two(Two)
        /// Everything was said; the fingers only have to leave.
        case waiting
        case coasting(speed: CGFloat, vertical: Bool, rest: CGFloat, at: Double)
    }
    private var state = State.idle
    private var lastTap: (at: Double, point: CGPoint, pixel: CGPoint)?
    private var fingersDown = false
    /// A flick goes on once the last finger has left, which is rarely both at once.
    private var flick: (speed: CGFloat, vertical: Bool, rest: CGFloat, at: Double)?

    public init(mode: Mode = .watch) { self.mode = mode }

    /// True while time alone can change something: a hold, or a scroll running out.
    public var needsTime: Bool {
        switch state { case .one, .coasting: return true; default: return false }
    }
    public var idle: Bool { if case .idle = state { return true } else { return false } }

    /// The PC's own word on the pointer, used while no finger moves it.
    public mutating func pointerSeen(at pixel: CGPoint) { if case .idle = state { pointer = pixel } }

    /// Call with all fingers that are down whenever one changes, and on every
    /// frame while `needsTime`.
    public mutating func update(_ touches: [Int: CGPoint], at time: Double, map: HubScreenMap) -> [Output] {
        fingersDown = !touches.isEmpty
        switch state {
        case .idle: return began(touches, time, map)
        case .coasting:
            if touches.isEmpty { return coast(time, map) }
            state = .idle
            return began(touches, time, map)
        case .waiting:
            guard touches.isEmpty else { return [] }
            state = .idle
            if let flick, time - flick.at < 0.15 { state = .coasting(speed: flick.speed, vertical: flick.vertical, rest: flick.rest, at: time) }
            flick = nil
            return []
        case .one(let one): return oneFinger(one, touches, time, map)
        case .two(let two): return twoFingers(two, touches, time, map)
        }
    }

    /// The system took the fingers away, or control ended: let go of everything.
    public mutating func cancel() -> [Output] {
        defer { state = .idle; lastTap = nil; flick = nil; fingersDown = false }
        if case .one(let one) = state, one.holding { return [.input(.up(.left))] }
        return []
    }

    private mutating func began(_ touches: [Int: CGPoint], _ time: Double, _ map: HubScreenMap) -> [Output] {
        if touches.count >= 2 { return startTwo(touches, time) }
        guard let (id, point) = touches.first else { return [] }
        let chained = mode == .trackpad && !pressed && lastTap.map { time - $0.at < Self.doubleTime } == true
        state = .one(One(id: id, start: point, since: time, last: point, lastAt: time, afterTap: chained))
        return []
    }

    private mutating func startTwo(_ touches: [Int: CGPoint], _ time: Double) -> [Output] {
        guard touches.count == 2 else { state = .waiting; return [] }
        let (center, spread) = Self.shape(touches)
        state = .two(Two(since: time, start: center, startSpread: spread, center: center, spread: spread, at: time))
        return []
    }

    // MARK: One finger

    private mutating func oneFinger(_ before: One, _ touches: [Int: CGPoint], _ time: Double, _ map: HubScreenMap) -> [Output] {
        var one = before
        if touches.count > 1, !one.holding { return startTwo(touches, time) }
        guard let point = touches[one.id] else {
            state = touches.isEmpty ? .idle : .waiting
            if one.holding { return [.input(.up(.left))] }
            return one.moving ? [] : tap(one, time, map)
        }
        var output: [Output] = []
        let distance = hypot(point.x - one.start.x, point.y - one.start.y)
        if !one.moving {
            // A second finger often lands a moment later, so a drag waits for it.
            guard distance > Self.slop, mode != .touch || time - one.since >= Self.dragDelay else {
                if mode != .watch, !pressed, distance <= Self.slop, time - one.since >= Self.holdTime, !one.afterTap {
                    state = .waiting; lastTap = nil
                    if mode == .touch { pointer = map.pixel(at: one.start) }
                    return [.input(.move(pointer)), .input(.down(.right)), .input(.up(.right)), .feel]
                }
                state = .one(one)
                return []
            }
            one.moving = true
            if mode == .touch {
                pointer = map.pixel(at: one.start)
                output += [.input(.move(pointer)), .input(.down(.left))]
                one.holding = true
            } else if mode == .trackpad, one.afterTap {
                output.append(.input(.down(.left)))
                one.holding = true
            }
        }
        guard point != one.last else { state = .one(one); return output }
        let moved = CGSize(width: point.x - one.last.x, height: point.y - one.last.y)
        switch mode {
        case .watch: output.append(.pan(moved))
        case .touch:
            pointer = map.pixel(at: point)
            output.append(.input(.move(pointer)))
        case .trackpad:
            // Slow fingers are exact, fast ones reach the far corner.
            let speed = hypot(moved.width, moved.height) / CGFloat(max(time - one.lastAt, 0.004))
            let gain = (0.8 + min(speed / 700, 1.8)) / map.scale
            pointer = map.clamped(CGPoint(x: pointer.x + moved.width * gain, y: pointer.y + moved.height * gain))
            output.append(.input(.move(pointer)))
        }
        one.last = point; one.lastAt = time
        state = .one(one)
        return output
    }

    private mutating func tap(_ one: One, _ time: Double, _ map: HubScreenMap) -> [Output] {
        guard !pressed else { return [] }
        let click: [Output] = [.input(.down(.left)), .input(.up(.left))]
        switch mode {
        case .watch: return [.tapped]
        case .trackpad:
            lastTap = (time, one.start, pointer)
            return [.input(.move(pointer))] + click
        case .touch:
            // The second tap of a double tap never lands on quite the same
            // spot, but Windows only counts it when it does.
            if let last = lastTap, one.since - last.at < Self.doubleTime,
               hypot(one.start.x - last.point.x, one.start.y - last.point.y) < Self.doubleDistance {
                pointer = last.pixel; lastTap = nil
            } else {
                pointer = map.pixel(at: one.start)
                lastTap = (time, one.start, pointer)
            }
            return [.input(.move(pointer))] + click
        }
    }

    // MARK: Two fingers

    private mutating func twoFingers(_ before: Two, _ touches: [Int: CGPoint], _ time: Double, _ map: HubScreenMap) -> [Output] {
        var two = before
        guard touches.count == 2 else {
            state = .waiting
            defer { if touches.isEmpty { _ = update([:], at: time, map: map) } }
            switch two.kind {
            case .undecided where touches.count < 2 && !pressed && mode != .watch && time - two.since < Self.twoTapTime:
                if mode == .touch { pointer = map.pixel(at: two.start) }
                return [.input(.move(pointer)), .input(.down(.right)), .input(.up(.right))]
            case .scroll(let vertical) where touches.count < 2 && time - two.at < 0.08 && abs(two.speed) > 250:
                flick = (two.speed, vertical, two.rest, time)
                return []
            default: return []
            }
        }
        let (center, spread) = Self.shape(touches)
        let moved = CGSize(width: center.x - two.center.x, height: center.y - two.center.y)
        var output: [Output] = []
        if case .undecided = two.kind {
            let whole = CGSize(width: center.x - two.start.x, height: center.y - two.start.y), opened = abs(spread - two.startSpread)
            if opened > 16, opened > hypot(whole.width, whole.height) { two.kind = .zoom; two.spread = spread }
            else if hypot(whole.width, whole.height) > Self.slop {
                two.kind = mode == .watch ? .zoom : .scroll(vertical: abs(whole.height) >= abs(whole.width))
                // The wheel turns whatever is under the pointer.
                if mode == .touch { pointer = map.pixel(at: two.start); output.append(.input(.move(pointer))) }
            } else { state = .two(two); return [] }
        }
        switch two.kind {
        case .undecided: break
        case .zoom:
            if moved != .zero { output.append(.pan(moved)) }
            if spread > 20, two.spread > 20, spread != two.spread { output.append(.zoom(spread / two.spread, around: center)) }
        case .scroll(let vertical):
            let along = vertical ? moved.height : moved.width, elapsed = CGFloat(max(time - two.at, 0.004))
            if along != 0 { two.speed = two.speed * 0.6 + along / elapsed * 0.4 }
            output += wheel(along, vertical: vertical, rest: &two.rest, map)
        }
        if moved != .zero || spread != two.spread { two.at = time }
        two.center = center; two.spread = spread
        state = .two(two)
        return output
    }

    /// The page follows the fingers. Tiny steps are kept until they count.
    private func wheel(_ distance: CGFloat, vertical: Bool, rest: inout CGFloat, _ map: HubScreenMap) -> [Output] {
        rest += distance / map.scale * Self.wheelPerPixel
        guard abs(rest) >= 12 else { return [] }
        let turn = rest.rounded(.towardZero)
        rest -= turn
        return [.input(.wheel(Int(vertical ? turn : -turn), horizontal: !vertical))]
    }

    private mutating func coast(_ time: Double, _ map: HubScreenMap) -> [Output] {
        guard case .coasting(let speed, let vertical, var rest, let at) = state else { return [] }
        let elapsed = min(max(time - at, 0), 0.1), slower = speed * CGFloat(exp(-elapsed / 0.32))
        let output = wheel(slower * CGFloat(elapsed), vertical: vertical, rest: &rest, map)
        state = abs(slower) < 30 ? .idle : .coasting(speed: slower, vertical: vertical, rest: rest, at: time)
        return output
    }

    private static func shape(_ touches: [Int: CGPoint]) -> (center: CGPoint, spread: CGFloat) {
        let points = Array(touches.values)
        return (CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2),
                hypot(points[0].x - points[1].x, points[0].y - points[1].y))
    }
}

/// The keys next to the letters: Ctrl, Alt, Shift and Win stay down for the
/// next key or tap, everything else is pressed at once.
public struct HubScreenKeys: Equatable {
    public enum Held: String, CaseIterable { case ctrl, alt, shift, win }
    public private(set) var held: Set<Held> = []
    public init() {}

    public mutating func toggle(_ key: Held) -> [HubLiveInput] {
        guard held.contains(key) else { held.insert(key); return [] }
        held.remove(key)
        // Twice on Win opens the Start menu, as the key alone does on a keyboard.
        return key == .win && held.isEmpty ? [.keys("win")] : []
    }
    public mutating func clear() { held = [] }

    /// Touches on the screen: the next press holds Ctrl, Alt and Shift too.
    public mutating func touch(_ inputs: [HubLiveInput]) -> [HubLiveInput] {
        inputs.map { input in
            guard case .down(let button) = input else { return input }
            let names = Held.allCases.filter { held.contains($0) && $0 != .win }.map(\.rawValue)
            guard !names.isEmpty else { return input }
            held = []
            return .downHolding(button, names.joined(separator: "+"))
        }
    }

    /// A named key such as "esc", "tab" or "left".
    public mutating func press(_ name: String) -> [HubLiveInput] {
        defer { held = [] }
        return [.keys((Held.allCases.filter(held.contains).map(\.rawValue) + [name]).joined(separator: "+"))]
    }

    /// Letters from the phone's keyboard, in any language.
    public mutating func type(_ text: String) -> [HubLiveInput] {
        if text == "\n" { return press("enter") }
        if text == "\t" { return press("tab") }
        if !held.isEmpty, text.count == 1, let name = Self.name(of: text) { return press(name) }
        held = []
        // Line breaks inside pasted text are typed as Enter.
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return Array(lines.map { $0.isEmpty ? [] : [HubLiveInput.text($0)] }.joined(separator: [.keys("enter")]))
    }

    private static func name(of text: String) -> String? {
        let letter = text.lowercased()
        if letter == " " { return "space" }
        if letter == "+" { return "plus" }
        guard letter.utf8.count == 1, let byte = letter.utf8.first else { return nil }
        return (97...122).contains(byte) || (48...57).contains(byte) || "-=,./;'\\[]`".utf8.contains(byte) ? letter : nil
    }
}
