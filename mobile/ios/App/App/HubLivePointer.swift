import UIKit
import HubNative

/// The PC's pointer on the live picture. While you only watch it looks like the
/// PC's own arrow. In control it is a ring with a dot on the exact pixel that
/// is clicked; the ring closes on the dot while a mouse button is down.
final class HubLivePointer: CALayer {
    private let shape = CAShapeLayer(), target = CALayer()
    private let halo = CAShapeLayer(), rim = CAShapeLayer(), ring = CAShapeLayer(), dot = CAShapeLayer()
    private var kind: HubLivePicture.Pointer?
    private var held = false, heldSince = 0.0, closed = false
    /// The phone is set to show less movement.
    var still = false
    /// Smaller while the PC's picture is small, so the ring covers less of it.
    var size: CGFloat = 1 {
        didSet { if abs(size - oldValue) > 0.01 { target.transform = shrunk } }
    }
    private var shrunk: CATransform3D {
        let scale = size * (closed ? 0.76 : 1)
        return CATransform3DMakeScale(scale, scale, 1)
    }
    /// A tap is down and up at once; shorter than this nobody would see it.
    private static let shortest = 0.16

    override init() {
        super.init()
        shape.fillColor = UIColor.white.cgColor
        shape.strokeColor = UIColor.black.cgColor
        shape.lineWidth = 1

        let circle = Self.circle(11)
        halo.path = Self.circle(20)
        halo.opacity = 0
        // Dark edges keep the ring in sight on a white window, white keeps it on a dark one.
        rim.path = circle
        rim.fillColor = nil
        rim.strokeColor = UIColor.black.withAlphaComponent(0.55).cgColor
        rim.lineWidth = 4.2
        ring.path = circle
        ring.fillColor = nil
        ring.lineWidth = 2.2
        dot.path = Self.circle(2.6)
        dot.strokeColor = UIColor.black.cgColor
        dot.lineWidth = 1
        for part in [halo, rim, ring] { target.addSublayer(part) }
        for part in [shape, target, dot] as [CALayer] { addSublayer(part) }
        for part in [shape, halo, rim, ring, dot] { part.contentsScale = 3 }
        show(.arrow, inControl: false)
    }
    /// Core Animation copies layers with this while they move.
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func show(_ kind: HubLivePicture.Pointer, inControl: Bool) {
        if kind != self.kind { self.kind = kind; shape.path = Self.path(kind) }
        shape.isHidden = inControl
        target.isHidden = !inControl
        dot.isHidden = !inControl
        let accent = HubWorkspacePalette.accentUIColor.cgColor
        halo.fillColor = accent
        dot.fillColor = accent
        ring.strokeColor = closed ? accent : UIColor.white.cgColor
    }

    func press() {
        held = true
        heldSince = CACurrentMediaTime()
        close(true)
    }
    func release() {
        guard held else { return }
        held = false
        let since = heldSince
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, Self.shortest - (CACurrentMediaTime() - since))) { [weak self] in
            // Another press may have come in the meantime.
            guard let self, !self.held, self.heldSince == since else { return }
            self.close(false)
        }
    }
    private func close(_ closed: Bool) {
        self.closed = closed
        CATransaction.begin()
        CATransaction.setDisableActions(still)
        CATransaction.setAnimationDuration(closed ? 0.08 : 0.2)
        target.transform = shrunk
        ring.strokeColor = closed ? HubWorkspacePalette.accentUIColor.cgColor : UIColor.white.cgColor
        halo.opacity = closed ? 0.28 : 0
        CATransaction.commit()
    }

    private static func circle(_ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
    }
    private static func path(_ kind: HubLivePicture.Pointer) -> CGPath {
        let path = UIBezierPath()
        let points: [(CGFloat, CGFloat)] = kind == .text
            ? [(-3, -8), (3, -8), (3, -6.5), (0.8, -6.5), (0.8, 6.5), (3, 6.5), (3, 8), (-3, 8), (-3, 6.5), (-0.8, 6.5), (-0.8, -6.5), (-3, -6.5)]
            : [(0, 0), (0, 16), (3.8, 12.6), (6.3, 18.3), (8.9, 17.1), (6.4, 11.6), (11.5, 11.5)]
        for (index, point) in points.enumerated() {
            let at = CGPoint(x: point.0, y: point.1)
            if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        path.close()
        return path.cgPath
    }
}
