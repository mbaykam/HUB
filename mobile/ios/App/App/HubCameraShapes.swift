import SwiftUI
import HubNative

/// How the assistant draws in the live camera: the accent with a dark rim, so
/// it reads on a white wall and in a dark cupboard, and white words on black.
enum HubCameraInk {
    static let tint = HubWorkspacePalette.accent
    static let rim = Color.black.opacity(0.55)
    static let paper = Color.black.opacity(0.74)
}

private extension Shape {
    func hubInk(_ width: CGFloat = 3.5, dash: [CGFloat] = []) -> some View {
        ZStack {
            stroke(HubCameraInk.rim, style: StrokeStyle(lineWidth: width + 3, lineCap: .round, lineJoin: .round, dash: dash))
            stroke(HubCameraInk.tint, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }
}

struct HubCameraOverlayLayer: View {
    let items: [HubProjectedOverlay]

    struct PlacedLabel { let id: String; let text: String; let center: CGPoint; var from: CGPoint? }

    /// Each label's usual spot, beside its own mark; when that would cover a
    /// mark, another label or an edge pointer, the nearest free spot nearby.
    static func labels(_ items: [HubProjectedOverlay], size: CGSize) -> [PlacedLabel] {
        var taken: [CGRect] = items.filter { !$0.visible }.map {
            CGRect(x: $0.edgePoint.x - 30, y: $0.edgePoint.y - 26, width: 60, height: 76)
        } + items.filter { $0.visible && $0.style == .text }.map { HubCameraCard.frame($0, in: size) }
        let drawn: [CGRect] = items.filter { $0.visible }.flatMap { Self.marks($0, size: size) }
        var placed: [PlacedLabel] = []
        for item in items where item.visible && item.style != .text {
            guard let text = item.label else { continue }
            let preferred = preferredCenter(item, size: size)
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 60)
            let free = nearby.lazy.map { CGPoint(x: preferred.x + $0.width, y: preferred.y + $0.height) }.filter { center in
                let box = frame(text, center)
                return bounds.contains(box) && !taken.contains { $0.insetBy(dx: -4, dy: -4).intersects(box) }
            }
            let clear = free.first { center in
                let box = frame(text, center)
                return !drawn.contains { $0.intersects(box) }
            }
            let choice = clear ?? free.first ?? preferred
            let moved = hypot(choice.x - preferred.x, choice.y - preferred.y) > 30
            taken.append(frame(text, choice))
            placed.append(PlacedLabel(id: item.id, text: text, center: choice, from: item.style == .label || moved ? anchor(item, toward: choice) : nil))
        }
        return placed
    }

    /// Steps away from the usual spot, the closest first.
    private static let nearby: [CGSize] = {
        var all: [CGSize] = []
        for x in -4...4 { for y in -5...5 { all.append(CGSize(width: CGFloat(x) * 36, height: CGFloat(y) * 24)) } }
        return all.sorted { hypot($0.width, $0.height) < hypot($1.width, $1.height) }
    }()

    /// Where the line to a name starts: at the edge of its mark, not in it.
    private static func anchor(_ item: HubProjectedOverlay, toward name: CGPoint) -> CGPoint? {
        let reach: CGFloat
        switch item.style {
        case .label, .text: return item.point
        // The end of a way, a frame and an outline say it by being next to the name.
        case .path, .area, .arrow: return nil
        case .box:
            if let rect = item.rect, HubOverlayGlyph.frames(rect) { return nil }
            reach = item.radius
        case .circle: reach = item.radius
        case .cross: reach = min(item.radius, 26)
        case .step: reach = 20
        }
        let across = name.x - item.point.x, down = name.y - item.point.y, length = hypot(across, down)
        guard length > reach + 17 else { return nil }
        return CGPoint(x: item.point.x + across / length * (reach + 2), y: item.point.y + down / length * (reach + 2))
    }

    /// The room the drawing itself takes, in small pieces along a line.
    static func marks(_ item: HubProjectedOverlay, size: CGSize) -> [CGRect] {
        func around(_ point: CGPoint, _ reach: CGFloat) -> CGRect { CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2) }
        func along(_ from: CGPoint, _ to: CGPoint) -> [CGRect] {
            let steps = max(1, Int(hypot(to.x - from.x, to.y - from.y) / 14))
            return (0...steps).map { step in
                let share = CGFloat(step) / CGFloat(steps)
                return around(CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share), 7)
            }
        }
        switch item.style {
        case .circle: return [around(item.point, item.radius + 4)]
        case .cross: return [around(item.point, min(item.radius, 26) + 4)]
        case .step: return [around(item.point, 23)]
        case .label, .text: return [around(item.point, 10)]
        case .box:
            guard let rect = item.rect, HubOverlayGlyph.frames(rect) else { return [around(item.point, item.radius + 4)] }
            let inner = rect.insetBy(dx: 11, dy: 11)
            return [around(CGPoint(x: inner.minX, y: inner.minY), 16), around(CGPoint(x: inner.maxX, y: inner.minY), 16),
                    around(CGPoint(x: inner.minX, y: inner.maxY), 16), around(CGPoint(x: inner.maxX, y: inner.maxY), 16)]
        case .path:
            let way = zip(item.line, item.line.dropFirst()).flatMap { along($0, $1) }
            guard let end = item.line.last, let before = item.line.dropLast().last else { return way }
            // Also the thing it leads to, just past the arrowhead.
            let length = max(1, hypot(end.x - before.x, end.y - before.y))
            let thing = CGPoint(x: end.x + (end.x - before.x) / length * 30, y: end.y + (end.y - before.y) / length * 30)
            return way + [around(thing, 28)]
        case .area: return zip(item.line, item.line.dropFirst() + item.line.prefix(1)).flatMap { along($0, $1) }
        case .arrow:
            let bend = HubOverlayArrow.bend(target: item.point, size: size)
            let across: CGFloat = bend.start.x + bend.control.x * 2 + bend.end.x
            let down: CGFloat = bend.start.y + bend.control.y * 2 + bend.end.y
            let middle = CGPoint(x: across / 4, y: down / 4)
            return along(bend.start, middle) + along(middle, bend.end) + [around(item.point, 12)]
        }
    }

    /// The room a label takes on screen.
    static func frame(_ text: String, _ center: CGPoint) -> CGRect {
        let width = CGFloat(text.count) * 8.6 + 26
        return CGRect(x: center.x - width / 2, y: center.y - 17, width: width, height: 34)
    }

    /// Where each style puts its label when nothing is in the way.
    static func preferredCenter(_ item: HubProjectedOverlay, size: CGSize) -> CGPoint {
        let p = item.point
        switch item.style {
        case .circle, .cross: return CGPoint(x: p.x, y: p.y + item.radius + 26)
        case .step:
            let onRight = p.x < size.width * 0.62
            return CGPoint(x: p.x + (onRight ? 90 : -90), y: p.y)
        case .box:
            if let rect = item.rect, HubOverlayGlyph.frames(rect) {
                return CGPoint(x: min(max(rect.minX + 60, 70), size.width - 70), y: max(rect.minY - 24, 70))
            }
            return CGPoint(x: p.x, y: p.y + item.radius + 26)
        case .area:
            let top = item.line.map(\.y).min() ?? p.y
            return CGPoint(x: p.x, y: max(top - 24, 70))
        case .path:
            // On the side the way comes from, so the thing it leads to stays free.
            guard let end = item.line.last, let before = item.line.dropLast().last else { return p }
            return CGPoint(x: end.x + (before.x < end.x ? 40 : -40), y: end.y + (before.y > end.y ? 32 : -32))
        case .label, .text: return CGPoint(x: p.x, y: p.y - 56)
        case .arrow:
            let geometry = HubOverlayArrow.geometry(target: p, size: size)
            return CGPoint(x: geometry.start.x, y: geometry.start.y + (geometry.below ? 24 : -24))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(items) { item in
                    Group {
                        if item.visible { HubOverlayGlyph(item: item, size: geometry.size) }
                        else { HubOffscreenPointer(item: item) }
                    }
                    .transition(.opacity)
                }
                let labels = Self.labels(items, size: geometry.size)
                ForEach(labels, id: \.id) { label in
                    if let from = label.from { HubLeader(from: from, to: label.center).hubInk(2).transition(.opacity) }
                }
                ForEach(labels, id: \.id) { label in
                    HubOverlayTag(text: label.text).position(label.center).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: items.map(\.id))
            .animation(.easeInOut(duration: 0.2), value: items.map(\.visible))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(items.isEmpty ? "" : "Pointing at: " + items.compactMap { $0.text ?? $0.label ?? $0.step.map { "step \($0)" } }.joined(separator: ", "))
    }
}

/// A short name on black.
struct HubOverlayTag: View {
    let text: String

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(HubCameraInk.paper))
            .fixedSize()
    }
}

/// A few lines right on the thing they are about.
struct HubCameraCard: View {
    let item: HubProjectedOverlay
    let size: CGSize

    static let width: CGFloat = 230

    /// Above its thing when there is room, else below, and always on screen.
    static func frame(_ item: HubProjectedOverlay, in size: CGSize) -> CGRect {
        let lines = max(1, ((item.text ?? "").count + 25) / 26) + (item.label == nil ? 0 : 1)
        let height = CGFloat(lines) * 21 + 26
        let above = item.point.y - 30 - height > 120
        let y = above ? item.point.y - 30 - height : min(item.point.y + 30, size.height - 200 - height)
        return CGRect(x: min(max(item.point.x - width / 2, 12), size.width - width - 12), y: y, width: width, height: height)
    }

    var body: some View {
        let frame = Self.frame(item, in: size)
        let above = frame.midY < item.point.y
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: min(max(item.point.x, frame.minX + 20), frame.maxX - 20), y: above ? frame.maxY : frame.minY))
                path.addLine(to: item.point)
            }
            .hubInk(2)
            HubPinDot().position(item.point)
            VStack(alignment: .leading, spacing: 3) {
                if let label = item.label { Text(label).font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
                Text(item.text ?? "").font(.subheadline.weight(.medium)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(width: frame.width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HubCameraInk.paper))
            // It grows away from its thing, however many lines it really takes.
            .frame(width: frame.width, height: frame.height, alignment: above ? .bottomLeading : .topLeading)
            .position(x: frame.midX, y: frame.midY)
        }
    }
}

struct HubPinDot: View {
    var body: some View {
        Circle().fill(HubCameraInk.tint).frame(width: 11, height: 11)
            .overlay(Circle().strokeBorder(HubCameraInk.rim, lineWidth: 1.5).padding(-1.5))
    }
}

/// A ring that opens twice when something is pointed out, so the eye finds it,
/// and then leaves the picture alone.
struct HubPulseRing: View {
    let radius: CGFloat
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(HubCameraInk.tint, lineWidth: 2)
            .frame(width: radius * 2, height: radius * 2)
            .scaleEffect(expanded ? 1.8 : 1)
            .opacity(expanded ? 0 : 0.8)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.1).repeatCount(2, autoreverses: false)) { expanded = true }
            }
    }
}

struct HubOverlayGlyph: View {
    let item: HubProjectedOverlay
    let size: CGSize

    /// Only something that is clearly an area gets a frame; small or thin ones
    /// (a line of text, a button) read better as a ring.
    static func frames(_ rect: CGRect) -> Bool { rect.width > 60 && rect.height > 60 && rect.width / rect.height < 6 }

    var body: some View {
        switch item.style {
        case .circle: ring
        case .step: stepBadge
        case .arrow: HubOverlayArrow(item: item, size: size)
        case .box: if let rect = item.rect, Self.frames(rect) { HubCornerBrackets(rect: rect).hubInk() } else { ring }
        case .label: pin
        case .text: HubCameraCard(item: item, size: size)
        case .path: way
        case .area: area
        case .cross: cross
        }
    }

    private var ring: some View {
        ZStack {
            HubPulseRing(radius: item.radius)
            Circle().hubInk().frame(width: item.radius * 2, height: item.radius * 2)
        }
        .position(item.point)
    }

    private var stepBadge: some View {
        ZStack {
            HubPulseRing(radius: 20)
            Circle().fill(HubCameraInk.tint).frame(width: 38, height: 38)
                .overlay(Circle().strokeBorder(HubCameraInk.rim, lineWidth: 1.5).padding(-1.5))
            Text("\(item.step ?? 1)").font(.system(size: 19, weight: .bold)).foregroundStyle(HubWorkspacePalette.onAccent)
        }
        .position(item.point)
    }

    /// A dot; the line to its name comes with the name.
    private var pin: some View { HubPinDot().position(item.point) }

    private var way: some View {
        HubWayShape(points: item.line).hubInk(4)
    }

    private var area: some View {
        let shape = HubEdgeShape(points: item.line)
        return ZStack {
            shape.fill(HubCameraInk.tint.opacity(0.16))
            shape.hubInk(2.5)
        }
    }

    private var cross: some View {
        let r = min(item.radius, 26)
        return Path { path in
            path.move(to: CGPoint(x: item.point.x - r, y: item.point.y - r)); path.addLine(to: CGPoint(x: item.point.x + r, y: item.point.y + r))
            path.move(to: CGPoint(x: item.point.x + r, y: item.point.y - r)); path.addLine(to: CGPoint(x: item.point.x - r, y: item.point.y + r))
        }
        .hubInk(4.5)
    }
}

/// From a mark to its name, which covers the end of the line.
struct HubLeader: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in _: CGRect) -> Path {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
    }
}

/// Four viewfinder corners around a box.
struct HubCornerBrackets: Shape {
    let rect: CGRect

    func path(in _: CGRect) -> Path {
        let length = min(26, rect.width / 3, rect.height / 3)
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1), (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1), (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
        ]
        for (corner, dx, dy) in corners {
            path.move(to: CGPoint(x: corner.x, y: corner.y + dy * length))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x + dx * length, y: corner.y))
        }
        return path
    }
}

/// A smooth way through its points with an arrowhead at the end.
struct HubWayShape: Shape {
    let points: [CGPoint]

    func path(in _: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, let end = points.last, points.count > 1 else { return path }
        path.move(to: first)
        for index in 1..<points.count {
            // Catmull-Rom: through every point, without corners.
            let a = points[max(0, index - 2)], b = points[index - 1], c = points[index], d = points[min(points.count - 1, index + 1)]
            path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                          control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
        }
        let before = points[points.count - 2], angle = atan2(end.y - before.y, end.x - before.x)
        for side: CGFloat in [-1, 1] {
            let wing = angle + .pi + side * 0.55
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + cos(wing) * 18, y: end.y + sin(wing) * 18))
        }
        return path
    }
}

struct HubEdgeShape: Shape {
    let points: [CGPoint]
    func path(in _: CGRect) -> Path { Path { path in path.addLines(points); path.closeSubpath() } }
}

/// A curved arrow that comes in from the roomier side.
struct HubOverlayArrow: View {
    let item: HubProjectedOverlay
    let size: CGSize

    /// From below for things high on screen, so the arrow never runs under the
    /// top bar or the words at the bottom.
    static func geometry(target: CGPoint, size: CGSize) -> (start: CGPoint, fromLeft: Bool, below: Bool) {
        let fromLeft = target.x > size.width / 2
        let below = target.y < size.height * 0.45
        let start = CGPoint(x: min(max(target.x + (fromLeft ? -110 : 110), 50), size.width - 50),
                            y: min(max(target.y + (below ? 150 : -150), 150), size.height - 260))
        return (start, fromLeft, below)
    }

    /// The line itself: it ends just before its target.
    static func bend(target: CGPoint, size: CGSize) -> (start: CGPoint, control: CGPoint, end: CGPoint) {
        let (start, fromLeft, _) = geometry(target: target, size: size)
        let dx = target.x - start.x, dy = target.y - start.y, length = max(1, hypot(dx, dy))
        let end = CGPoint(x: target.x - dx / length * 14, y: target.y - dy / length * 14)
        let side: CGFloat = fromLeft ? -45 : 45
        return (start, CGPoint(x: (start.x + end.x) / 2 + side, y: (start.y + end.y) / 2), end)
    }

    var body: some View {
        let target = item.point, bend = Self.bend(target: target, size: size)
        return ZStack(alignment: .topLeading) {
            HubArrowShape(start: bend.start, control: bend.control, end: bend.end).hubInk(4)
            HubPulseRing(radius: 14).position(target)
            HubPinDot().position(target)
        }
    }
}

struct HubArrowShape: Shape {
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint

    func path(in _: CGRect) -> Path {
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        let angle = atan2(end.y - control.y, end.x - control.x)
        for side: CGFloat in [-1, 1] {
            let wing = angle + .pi + side * 0.5
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + cos(wing) * 16, y: end.y + sin(wing) * 16))
        }
        return path
    }
}

/// When the target is out of view: an arrow on the edge pointing at it.
struct HubOffscreenPointer: View {
    let item: HubProjectedOverlay

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "arrow.right")
                .font(.headline.weight(.bold))
                .foregroundStyle(HubCameraInk.tint)
                .rotationEffect(.radians(item.edgeAngle))
                .frame(width: 44, height: 44)
                .background(Circle().fill(HubCameraInk.paper))
            if let text = item.label ?? item.step.map({ "Step \($0)" }) {
                Text(text).font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(HubCameraInk.paper)).fixedSize()
            }
        }
        .position(item.edgePoint)
    }
}

/// Where the user tapped to say "this one".
struct HubTapRing: View {
    var body: some View {
        ZStack {
            Circle().stroke(HubCameraInk.rim, lineWidth: 5)
            Circle().stroke(.white, lineWidth: 2.5)
            Circle().fill(.white).frame(width: 5, height: 5)
        }
        .frame(width: 46, height: 46)
    }
}
