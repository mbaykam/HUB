import CoreGraphics

/// Finds a free place for the names in a graph: next to their dot, never over
/// another name, and not over another dot when there is room anywhere around it.
public struct HubLabelPlacer {
    public enum Spot: Int, CaseIterable { case below, above, right, left }

    private struct Cell: Hashable { let x, y: Int }
    private struct Dot { let point: CGPoint; let radius: CGFloat }

    private let bounds: CGRect
    private let cell: CGFloat = 32
    private var dots: [Cell: [Dot]] = [:]
    private var names: [CGRect] = []

    public init(bounds: CGRect) { self.bounds = bounds }

    public mutating func add(dot point: CGPoint, radius: CGFloat) {
        dots[Cell(x: Int((point.x / cell).rounded(.down)), y: Int((point.y / cell).rounded(.down))), default: []]
            .append(Dot(point: point, radius: radius))
    }

    /// `last` is the place it had a moment ago: a name stays there while it can,
    /// so nothing jumps while the graph moves. A `needed` name may lie over a
    /// dot when every side is full, but never over another name.
    public mutating func place(_ size: CGSize, at point: CGPoint, gap: CGFloat, last: Spot?, needed: Bool) -> (box: CGRect, spot: Spot)? {
        var fallback: (box: CGRect, spot: Spot)?
        let order = (last.map { [$0] } ?? []) + Spot.allCases.filter { $0 != last }
        for spot in order {
            let box = frame(size, at: point, gap: gap, spot: spot)
            if names.contains(where: { $0.insetBy(dx: -2, dy: -1).intersects(box) }) { continue }
            // Moved in from the edge, it can end up on its own dot.
            if Self.distance(point, box) < gap - 1 || covers(box, except: point) {
                if fallback == nil { fallback = (box, spot) }
                continue
            }
            names.append(box)
            return (box, spot)
        }
        guard needed, let fallback else { return nil }
        names.append(fallback.box)
        return fallback
    }

    private func frame(_ size: CGSize, at point: CGPoint, gap: CGFloat, spot: Spot) -> CGRect {
        var origin: CGPoint
        switch spot {
        case .below: origin = CGPoint(x: point.x - size.width / 2, y: point.y + gap)
        case .above: origin = CGPoint(x: point.x - size.width / 2, y: point.y - gap - size.height)
        case .right: origin = CGPoint(x: point.x + gap, y: point.y - size.height / 2)
        case .left: origin = CGPoint(x: point.x - gap - size.width, y: point.y - size.height / 2)
        }
        // A name near the edge moves in, so it is never cut off.
        origin.x = max(bounds.minX + 6, min(origin.x, bounds.maxX - size.width - 6))
        return CGRect(origin: origin, size: size)
    }

    private static func distance(_ point: CGPoint, _ box: CGRect) -> CGFloat {
        let across = max(box.minX - point.x, 0, point.x - box.maxX), down = max(box.minY - point.y, 0, point.y - box.maxY)
        return (across * across + down * down).squareRoot()
    }

    private func covers(_ box: CGRect, except own: CGPoint) -> Bool {
        let near = box.insetBy(dx: -cell / 2, dy: -cell / 2)
        for x in Int((near.minX / cell).rounded(.down))...Int((near.maxX / cell).rounded(.down)) {
            for y in Int((near.minY / cell).rounded(.down))...Int((near.maxY / cell).rounded(.down)) {
                for dot in dots[Cell(x: x, y: y)] ?? [] where dot.point != own {
                    if box.insetBy(dx: -dot.radius, dy: -dot.radius).contains(dot.point) { return true }
                }
            }
        }
        return false
    }
}