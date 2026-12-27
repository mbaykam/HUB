import UIKit
import SwiftUI
import HubNative

/// The frame around a chosen picture, with a corner to drag.
final class HubNotePictureFrame: UIView {
    var began: (() -> Void)?
    var dragged: ((CGPoint) -> Void)?
    var ended: (() -> Void)?
    var stepped: ((CGFloat) -> Void)?

    private let outline = CAShapeLayer()
    private let corner = HubNoteCorner()
    private var start = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        outline.fillColor = nil
        outline.lineWidth = 2
        outline.strokeColor = HubWorkspacePalette.accentUIColor.resolvedColor(with: traitCollection).cgColor
        layer.addSublayer(outline)
        // Taken hold of at once, so the page does not scroll instead.
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0
        hold.allowableMovement = .greatestFiniteMagnitude
        corner.addGestureRecognizer(hold)
        corner.stepped = { [weak self] in self?.stepped?($0) }
        addSubview(corner)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        outline.path = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        corner.bounds = CGRect(x: 0, y: 0, width: 52, height: 52)
        corner.center = CGPoint(x: bounds.maxX - 3, y: bounds.maxY - 3)
    }

    /// Only the corner takes touches; the picture itself stays the note's.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { corner.frame.contains(point) }

    /// Whether a point of the note lies on the corner.
    func holds(_ point: CGPoint) -> Bool { superview.map { corner.frame.contains(convert(point, from: $0)) } ?? false }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        // From the note, because this frame changes under the finger.
        let point = gesture.location(in: superview)
        switch gesture.state {
        case .began: start = point; began?()
        case .changed: dragged?(CGPoint(x: point.x - start.x, y: point.y - start.y))
        case .ended, .cancelled, .failed: ended?()
        default: break
        }
    }
}

private final class HubNoteCorner: UIView {
    var stepped: ((CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Size of the picture")
        accessibilityHint = String(localized: "Drag to make it bigger or smaller.")
        accessibilityTraits = .adjustable
        accessibilityIdentifier = "hub.note.resize"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityIncrement() { stepped?(40) }
    override func accessibilityDecrement() { stepped?(-40) }

    override func draw(_ rect: CGRect) {
        let dot = UIBezierPath(ovalIn: CGRect(x: rect.midX - 9, y: rect.midY - 9, width: 18, height: 18))
        HubWorkspacePalette.accentUIColor.setFill(); dot.fill()
        UIColor.black.setStroke(); dot.lineWidth = 3; dot.stroke()
    }
}

// Choosing a picture, making it bigger or smaller, opening and removing it.
extension HubNoteEditorCoordinator {
    static let smallest: CGFloat = 80

    func range(of attachment: NSTextAttachment) -> NSRange? {
        var found: NSRange?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if (value as? NSTextAttachment) === attachment { found = NSRange(location: range.location, length: 1); stop.pointee = true }
        }
        return found
    }

    func layOut(_ attachment: NSTextAttachment) {
        guard let textView, let range = range(of: attachment) else { return }
        textView.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        textView.layoutManager.invalidateDisplay(forCharacterRange: range)
        if attachment === chosen { frameChosen() }
    }

    /// Where a picture is on the page.
    func rect(of attachment: NSTextAttachment) -> CGRect? {
        guard let textView, let range = range(of: attachment) else { return nil }
        let layout = textView.layoutManager
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
        let glyph = layout.glyphIndexForCharacter(at: range.location)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil), place = layout.location(forGlyphAt: glyph)
        let size = attachment.bounds.size
        return CGRect(x: textView.textContainerInset.left + line.minX + place.x, y: textView.textContainerInset.top + line.minY + place.y - size.height,
                      width: size.width, height: size.height)
    }

    var chosenPicture: HubNotePicture? {
        guard let chosen, let range = range(of: chosen) else { return nil }
        return (storage.attribute(.hubObject, at: range.location, effectiveRange: nil) as? String).flatMap(HubNotePicture.init)
    }

    func choose(_ attachment: NSTextAttachment?) {
        guard attachment !== chosen || attachment == nil else { return }
        frameView?.removeFromSuperview()
        frameView = nil
        chosen = attachment
        guard let attachment, let textView, chosenPicture != nil else { chosen = nil; showPicture(); return }
        UISelectionFeedbackGenerator().selectionChanged()
        let frame = HubNotePictureFrame()
        var start: CGFloat = 0
        frame.began = { start = attachment.bounds.width }
        frame.dragged = { [weak self] by in
            // Right or down makes it bigger, whichever the finger does more.
            let ratio = attachment.bounds.width / max(1, attachment.bounds.height)
            let more = abs(by.x) > abs(by.y * ratio) ? by.x : by.y * ratio
            self?.resize(attachment, to: start + more)
        }
        frame.ended = { [weak self] in self?.keepSize(attachment) }
        frame.stepped = { [weak self] by in self?.resize(attachment, to: attachment.bounds.width + by); self?.keepSize(attachment) }
        textView.addSubview(frame)
        frameView = frame
        frameChosen()
        showPicture()
    }

    private func frameChosen() {
        guard let chosen, let frameView, let rect = rect(of: chosen) else { return }
        frameView.frame = rect.insetBy(dx: -1, dy: -1)
    }

    /// While a finger moves only the size changes; the picture is drawn sharp after.
    func resize(_ attachment: NSTextAttachment, to wanted: CGFloat) {
        let ratio = attachment.bounds.height / max(1, attachment.bounds.width), full = containerWidth
        var width = min(full, max(Self.smallest, wanted))
        if width > full - 12 { width = full }
        guard abs(width - attachment.bounds.width) > 0.5 else { return }
        if width == full { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        attachment.bounds = CGRect(x: 0, y: 0, width: width, height: width * ratio)
        layOut(attachment)
    }

    func keepSize(_ attachment: NSTextAttachment) {
        guard let range = range(of: attachment), let object = storage.attribute(.hubObject, at: range.location, effectiveRange: nil) as? String,
              var picture = HubNotePicture(object) else { return }
        let width = attachment.bounds.width, own = images[picture.path]?.size.width ?? .greatestFiniteMagnitude
        picture.width = abs(width - min(containerWidth, own)) < 2 ? nil : Double(width.rounded())
        guard picture.markdown != object else { return }
        applying = true
        storage.addAttribute(.hubObject, value: picture.markdown, range: range)
        applying = false
        if let image = images[picture.path] { place(image, width: width, in: attachment) }
        notify()
        showPicture()
    }

    /// A part of the page's width: 1 for all of it.
    func sizeChosen(_ part: CGFloat) {
        guard let chosen else { return }
        resize(chosen, to: containerWidth * part)
        keepSize(chosen)
    }

    @objc func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard let textView, sketch == nil else { return }
        if gesture.state == .began {
            pinchStart = 0
            let point = gesture.location(in: textView)
            var under: NSTextAttachment?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                guard let attachment = value as? NSTextAttachment, storage.attribute(.hubObject, at: range.location, effectiveRange: nil) != nil,
                      rect(of: attachment)?.insetBy(dx: -30, dy: -30).contains(point) == true else { return }
                under = attachment; stop.pointee = true
            }
            guard let under else { return }
            if under !== chosen { choose(under) }
            if chosen != nil { pinchStart = under.bounds.width; textView.panGestureRecognizer.isEnabled = false }
        }
        guard pinchStart > 0, let chosen else { return }
        switch gesture.state {
        case .changed: resize(chosen, to: pinchStart * gesture.scale)
        case .ended, .cancelled, .failed:
            textView.panGestureRecognizer.isEnabled = true
            pinchStart = 0
            keepSize(chosen)
        default: break
        }
    }

    func openChosen() {
        guard let picture = chosenPicture, let image = images[picture.path] else { return }
        let viewer = UIHostingController(rootView: HubNoteImageViewer(image: image))
        viewer.modalPresentationStyle = .fullScreen
        HubNotePresenter.top()?.present(viewer, animated: true)
    }

    func removeChosen() {
        guard let chosen, var range = range(of: chosen) else { return }
        choose(nil)
        // Its line goes with it.
        if NSMaxRange(range) < storage.length, (storage.string as NSString).character(at: NSMaxRange(range)) == 10 { range.length += 1 }
        applying = true
        storage.deleteCharacters(in: range)
        normalize(NSRange(location: min(range.location, storage.length), length: 0))
        applying = false
        notify()
    }

    // MARK: What the bar shows

    func showPicture() {
        let picture = chosenPicture
        let part = chosen.map { $0.bounds.width / max(1, containerWidth) } ?? 1
        tools?.show(picture: picture.map { HubNoteTools.Picture(drawn: $0.strokes != nil, part: part) })
    }

    func showStyle() {
        guard let textView else { return }
        let line = paragraphKind(at: textView.selectedRange.location)
        var marks = textView.typingAttributes
        if textView.selectedRange.length > 0, textView.selectedRange.location < storage.length {
            marks = storage.attributes(at: textView.selectedRange.location, effectiveRange: nil)
        }
        tools?.show(style: .init(kind: line.range.length == 0 ? HubNoteLineKind(rawValue: marks[.hubLine] as? String ?? "") ?? .body : line.kind,
                                 bold: marks[.hubBold] as? Bool == true, italic: marks[.hubItalic] as? Bool == true, strike: marks[.hubStrike] as? Bool == true))
    }
}
