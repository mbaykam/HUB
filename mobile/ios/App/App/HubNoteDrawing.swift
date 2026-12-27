import CryptoKit
import PencilKit
import UIKit
import HubNative

/// Drawing right in the note, on black or on one of its pictures.
@MainActor
final class HubNoteSketch: NSObject {
    /// Strokes have their own undo; the note's text has none to lend.
    private final class Canvas: PKCanvasView {
        let steps = UndoManager()
        override var undoManager: UndoManager? { steps }
        override var canBecomeFirstResponder: Bool { true }
    }

    let view = UIView()
    let photo: UIImage?
    /// How tall the page to draw on is.
    var grown: ((CGFloat) -> Void)?
    private let canvas = Canvas()
    private let picker = PKToolPicker()
    private let grip = UIView()
    private var startHeight: CGFloat = 0

    init(drawing: PKDrawing, photo: UIImage?) {
        self.photo = photo
        super.init()
        view.backgroundColor = .black
        view.overrideUserInterfaceStyle = .dark
        view.clipsToBounds = true
        view.layer.cornerRadius = 12
        view.layer.borderWidth = 1
        view.layer.borderColor = UIColor(HubWorkspacePalette.line).cgColor
        if let photo {
            let under = UIImageView(image: photo)
            under.frame = view.bounds
            under.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(under)
        }
        canvas.drawing = drawing
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = String(localized: "Drawing")
        canvas.accessibilityIdentifier = "hub.note.canvas"
        view.addSubview(canvas)
        guard photo == nil else { return }
        // A line at the bottom edge to pull for more room.
        let line = UIView(frame: CGRect(x: -20, y: 19, width: 40, height: 4))
        line.backgroundColor = UIColor(HubWorkspacePalette.muted)
        line.layer.cornerRadius = 2
        line.isUserInteractionEnabled = false
        grip.addSubview(line)
        grip.isAccessibilityElement = true
        grip.accessibilityLabel = String(localized: "More room to draw")
        grip.accessibilityIdentifier = "hub.note.canvas.grip"
        let pull = UILongPressGestureRecognizer(target: self, action: #selector(pulled(_:)))
        pull.minimumPressDuration = 0
        pull.allowableMovement = .greatestFiniteMagnitude
        grip.addGestureRecognizer(pull)
        view.addSubview(grip)
    }

    var drawing: PKDrawing { canvas.drawing }
    func undo() { canvas.steps.undo() }
    func redo() { canvas.steps.redo() }

    func place(_ frame: CGRect) {
        view.frame = frame
        grip.frame = CGRect(x: frame.width / 2 - 40, y: frame.height - 30, width: 80, height: 30)
        grip.subviews.first?.frame.origin = CGPoint(x: 20, y: 19)
    }

    func begin() {
        picker.overrideUserInterfaceStyle = .dark
        picker.colorUserInterfaceStyle = .dark
        picker.addObserver(canvas)
        picker.setVisible(true, forFirstResponder: canvas)
        canvas.becomeFirstResponder()
    }

    func end() {
        picker.setVisible(false, forFirstResponder: canvas)
        picker.removeObserver(canvas)
        canvas.resignFirstResponder()
        view.removeFromSuperview()
    }

    @objc private func pulled(_ gesture: UILongPressGestureRecognizer) {
        let y = gesture.location(in: view.superview).y
        switch gesture.state {
        case .began: startHeight = view.frame.maxY - y
        case .changed: grown?(min(1_200, max(160, y + startHeight - view.frame.minY)))
        default: break
        }
    }

    /// What it looks like, as sharp as the photo under it or the screen.
    func picture() -> UIImage {
        let size = view.bounds.size, area = CGRect(origin: .zero, size: size), strokes = canvas.drawing
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = photo.map { min(6, max(1, $0.size.width * $0.scale / max(1, size.width))) } ?? UIScreen.main.scale
        var image = UIImage()
        // Black ink is white on a dark page, also in the saved picture.
        UITraitCollection(userInterfaceStyle: .dark).performAsCurrent {
            let ink = strokes.image(from: area, scale: format.scale)
            image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.black.setFill()
                context.fill(area)
                photo?.draw(in: area)
                ink.draw(in: area)
            }
        }
        return image
    }
}

extension HubNoteEditorCoordinator {
    /// A new page to draw on, where the caret is.
    func startDrawing() {
        guard let textView, sketch == nil else { return }
        choose(nil)
        let before = serialize(), caret = textView.selectedRange.location
        applying = true
        let page = NSMutableAttributedString(attributedString: objectString(""))
        var at = min(textView.selectedRange.location, storage.length)
        let text = storage.string as NSString
        let insert = NSMutableAttributedString()
        // On a line of its own, never inside a list item's words.
        if text.length > 0 {
            let line = text.paragraphRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(line)
            if at == 0 || text.character(at: at - 1) != 10 { insert.append(NSAttributedString(string: "\n", attributes: typing(for: .body, indent: 0, checked: false))) }
        }
        insert.append(page)
        insert.append(NSAttributedString(string: "\n", attributes: typing(for: .body, indent: 0, checked: false)))
        storage.insert(insert, at: at)
        normalize(NSRange(location: at, length: insert.length))
        applying = false
        guard let attachment = page.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment else { return }
        attachment.bounds = CGRect(x: 0, y: 0, width: containerWidth, height: 300)
        draw(on: attachment, drawing: PKDrawing(), photo: nil, was: nil, before: before, caret: caret)
    }

    /// More strokes on a drawing, or the first ones on a photo.
    func drawOnChosen() {
        guard let chosen, let picture = chosenPicture, sketch == nil else { return }
        let before = serialize(), caret = textView?.selectedRange.location ?? 0
        Task { [weak self] in
            guard let self else { return }
            var drawing = PKDrawing()
            if let path = picture.strokes, let data = await self.library?.attachment(path, api: self.api()), let old = try? PKDrawing(data: data) {
                let area = old.bounds.insetBy(dx: -24, dy: -24)
                // Older drawings were cut to their strokes; newer ones know their page.
                drawing = picture.page.map { old.transformed(using: CGAffineTransform(scaleX: self.containerWidth / CGFloat($0), y: self.containerWidth / CGFloat($0))) }
                    ?? old.transformed(using: CGAffineTransform(translationX: -area.minX, y: -area.minY)
                        .concatenating(CGAffineTransform(scaleX: min(1, self.containerWidth / area.width), y: min(1, self.containerWidth / area.width))))
            }
            var photo: UIImage?
            if picture.strokes == nil { photo = self.images[picture.path] }
            else if let path = picture.photo { photo = await self.library?.attachment(path, api: self.api()).flatMap { UIImage(data: $0) } }
            guard self.sketch == nil, self.chosen === chosen, picture.strokes != nil || photo != nil else { return }
            self.choose(nil)
            // The whole width while drawing, whatever size it has in the note.
            let shape = photo?.size ?? self.images[picture.path]?.size ?? CGSize(width: 1, height: 1)
            chosen.bounds = CGRect(x: 0, y: 0, width: self.containerWidth, height: max(120, self.containerWidth * shape.height / max(1, shape.width)))
            self.draw(on: chosen, drawing: drawing, photo: photo, was: picture, before: before, caret: caret)
        }
    }

    private func draw(on attachment: NSTextAttachment, drawing: PKDrawing, photo: UIImage?, was: HubNotePicture?, before: String, caret: Int) {
        guard let textView else { return }
        // From here on the blank page is not yet part of the note.
        sketched = (attachment, was, before, caret)
        textView.resignFirstResponder()
        textView.isSelectable = false
        attachment.image = UIImage()
        layOut(attachment)
        guard let rect = rect(of: attachment) else { sketched = nil; textView.isSelectable = true; fill(before); return }
        let sketch = HubNoteSketch(drawing: drawing, photo: photo)
        sketch.place(rect)
        sketch.grown = { [weak self, weak sketch] height in
            guard let self, let sketch else { return }
            attachment.bounds.size.height = height
            self.layOut(attachment)
            if let rect = self.rect(of: attachment) { sketch.place(rect) }
        }
        textView.addSubview(sketch.view)
        self.sketch = sketch
        // One finger draws, two move the page.
        textView.panGestureRecognizer.minimumNumberOfTouches = 2
        textView.contentInset.bottom = 260
        tools?.drawing = true
        textView.layoutIfNeeded()
        let top = max(-textView.adjustedContentInset.top, rect.minY - textView.adjustedContentInset.top - 40)
        if rect.maxY > textView.contentOffset.y + textView.bounds.height - 300 || rect.minY < textView.contentOffset.y + textView.adjustedContentInset.top {
            textView.setContentOffset(CGPoint(x: 0, y: top), animated: true)
        }
        sketch.begin()
    }

    /// Puts the drawing in the note; an empty page goes away again.
    func finishDrawing() {
        guard let sketch, let work = sketched, let textView else { return }
        self.sketch = nil
        sketched = nil
        let drawing = sketch.drawing, page = sketch.view.bounds.width
        let image = drawing.strokes.isEmpty ? nil : sketch.picture()
        sketch.end()
        textView.panGestureRecognizer.minimumNumberOfTouches = 1
        textView.contentInset.bottom = 0
        textView.isSelectable = true
        tools?.drawing = false
        let photoPath = work.was?.photo ?? (work.was?.strokes == nil ? work.was?.path : nil)
        let place = range(of: work.attachment)
        guard let image, let place,
              let data = sketch.photo == nil ? image.pngData() : image.jpegData(compressionQuality: 0.9) else {
            // Nothing drawn: the note as it was. All strokes rubbed off a photo: the plain photo.
            if work.was?.strokes != nil, let photoPath, let place {
                insertObject(HubNotePicture(name: String(localized: "Photo"), path: photoPath, width: work.was?.width).markdown, image: sketch.photo, replacing: place)
            } else {
                fill(work.before)
                textView.selectedRange = NSRange(location: min(work.caret, storage.length), length: 0)
            }
            return
        }
        let strokes = drawing.dataRepresentation()
        let hex = { (bytes: Data) in SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
        let strokesPath = HubNotesLibrary.attachmentPath(sha256: hex(strokes), fileExtension: "drawing")
        let path = HubNotesLibrary.attachmentPath(sha256: hex(data), fileExtension: sketch.photo == nil ? "png" : "jpg")
        Task { [library] in
            await library?.keepAttachment(strokes, path: strokesPath)
            await library?.keepAttachment(data, path: path)
        }
        insertObject(HubNotePicture(name: work.was?.name ?? String(localized: "Drawing"), path: path, width: work.was?.width, strokes: strokesPath,
                                    photo: sketch.photo == nil ? nil : photoPath, page: Double(page)).markdown,
                     image: image, replacing: place)
        HubNotesModel.shared.sync(after: 1)
    }
}
