import SwiftUI
import UIKit
import HubNative

/// The live picture by itself, for the small window and the chat.
struct HubLivePreview: UIViewRepresentable {
    func makeUIView(context: Context) -> HubLivePreviewView { HubLivePreviewView() }
    func updateUIView(_ view: HubLivePreviewView, context: Context) {}
}

final class HubLivePreviewView: UIView {
    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspect
        layer.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        let store = HubLiveScreenLink.shared.store
        guard window != nil else { store.stop(self); return }
        store.listen(self) { [weak self] in self?.layer.contents = store.image }
    }
}

/// The picture at full size, with zoom, fingers and the phone's keyboard.
struct HubLiveCanvas: UIViewRepresentable {
    let mode: HubScreenGestures.Mode
    /// What the bars and the keyboard cover.
    let covered: UIEdgeInsets
    let typing: Bool
    /// A mouse button beside the trackpad is held.
    let pressed: Bool
    let tapped: () -> Void
    /// Adds the held Ctrl, Alt or Shift to a press.
    let touched: ([HubLiveInput]) -> [HubLiveInput]
    let typed: (String) -> Void
    let deleted: () -> Void
    let typingEnded: () -> Void

    func makeUIView(context: Context) -> HubLiveCanvasView { HubLiveCanvasView() }
    func updateUIView(_ view: HubLiveCanvasView, context: Context) {
        view.tapped = tapped; view.touched = touched; view.typed = typed; view.deleted = deleted; view.typingEnded = typingEnded
        view.setMode(mode)
        view.setPressed(pressed)
        view.zoomForTyping(typing)
        view.covered = covered
        view.setTyping(typing)
    }
    static func dismantleUIView(_ view: HubLiveCanvasView, coordinator: ()) { view.finish() }
}

final class HubLiveCanvasView: UIView, UIKeyInput {
    var tapped: () -> Void = {}
    var touched: ([HubLiveInput]) -> [HubLiveInput] = { $0 }
    var typed: (String) -> Void = { _ in }
    var deleted: () -> Void = {}
    var typingEnded: () -> Void = {}
    var covered = UIEdgeInsets.zero { didSet { if covered != oldValue { setNeedsLayout() } } }

    private let link = HubLiveScreenLink.shared
    private let picture = CALayer(), pointer = HubLivePointer()
    private var map = HubScreenMap(area: .zero, screen: .zero)
    private var gestures = HubScreenGestures()
    private var fingers: [ObjectIdentifier: (number: Int, point: CGPoint)] = [:]
    private var nextFinger = 0
    private var frames: CADisplayLink?
    /// How the picture lay before the keyboard came, and the size to type at.
    private var beforeTyping: HubScreenMap?, typingSize: CGFloat = 0
    /// After a move of ours the PC's own word on the pointer is briefly old.
    private var movedAt = 0.0
    private let feel = UIImpactFeedbackGenerator(style: .medium)

    init() {
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .black
        clipsToBounds = true
        picture.contentsGravity = .resize
        pointer.isHidden = true
        layer.addSublayer(picture)
        layer.addSublayer(pointer)
        isAccessibilityElement = true
        accessibilityLabel = "PC screen"
        accessibilityIdentifier = "hub.live.canvas"
        accessibilityTraits = [.image, .allowsDirectInteraction]
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { finish(); return }
        link.store.listen(self) { [weak self] in self?.pictureChanged() }
    }
    func finish() {
        perform(gestures.cancel())
        frames?.invalidate(); frames = nil
        fingers = [:]
        link.store.stop(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: covered)
        guard area != map.area else { place(); return }
        map.area = area
        if beforeTyping != nil { map.focus(on: gestures.pointer, points: typingSize) }
        place(gently: beforeTyping != nil)
    }

    /// The keyboard takes much of the phone. Instead of shrinking the whole
    /// screen into the rest, show the text that was clicked, large enough to read.
    func zoomForTyping(_ typing: Bool) {
        guard typing != (beforeTyping != nil), link.store.image != nil else { return }
        if typing {
            beforeTyping = map
            typingSize = max(map.scale, HubScreenMap.readable)
            map.focus(on: gestures.pointer, points: typingSize)
        } else if var old = beforeTyping {
            beforeTyping = nil
            if old.screen == map.screen { old.area = map.area; map = old }
        }
        place(gently: true)
    }

    func setMode(_ mode: HubScreenGestures.Mode) {
        guard gestures.mode != mode else { return }
        pointer.still = UIAccessibility.isReduceMotionEnabled
        perform(gestures.cancel())
        gestures.mode = mode
        gestures.pointerSeen(at: link.store.pointerAt)
        place()
    }

    func setPressed(_ pressed: Bool) {
        guard gestures.pressed != pressed else { return }
        gestures.pressed = pressed
        if pressed { pointer.press() } else { pointer.release() }
    }

    // MARK: Picture

    private func pictureChanged() {
        let store = link.store
        if store.screen != .zero { map.screen = store.screen }
        if CACurrentMediaTime() - movedAt > 0.4 { gestures.pointerSeen(at: store.pointerAt) }
        place()
    }
    private func place(gently: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(!gently)
        CATransaction.setAnimationDuration(0.25)
        picture.contents = link.store.image
        picture.frame = map.frame
        let kind = link.store.pointer
        pointer.show(kind, inControl: gestures.mode != .watch)
        if map.screen.width > 0 { pointer.size = min(1, max(0.66, 0.5 + 0.8 * map.frame.width / map.screen.width)) }
        // In control the pointer follows the finger at once, not after the way to the PC and back.
        let at = gestures.mode == .watch ? link.store.pointerAt : gestures.pointer
        pointer.position = map.point(of: at)
        pointer.isHidden = link.store.image == nil || (kind == .none && gestures.mode != .trackpad)
        CATransaction.commit()
    }

    // MARK: Fingers

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            fingers[ObjectIdentifier(touch)] = (nextFinger, touch.location(in: self))
            nextFinger += 1
        }
        step()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { fingers[ObjectIdentifier(touch)]?.point = touch.location(in: self) }
        step()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { fingers[ObjectIdentifier(touch)] = nil }
        step()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingers = [:]
        perform(gestures.cancel())
    }

    private func step() {
        let points = Dictionary(uniqueKeysWithValues: fingers.values.map { ($0.number, $0.point) })
        perform(gestures.update(points, at: CACurrentMediaTime(), map: map))
        guard gestures.needsTime, window != nil else { frames?.isPaused = true; return }
        if frames == nil {
            frames = CADisplayLink(target: HubLiveFrameTarget { [weak self] in self?.step() }, selector: #selector(HubLiveFrameTarget.tick))
            frames?.add(to: .main, forMode: .common)
        }
        frames?.isPaused = false
    }
    private func perform(_ output: [HubScreenGestures.Output]) {
        guard !output.isEmpty else { return }
        var inputs: [HubLiveInput] = []
        for one in output {
            switch one {
            case .input(let input):
                inputs.append(input)
                switch input {
                case .move: movedAt = CACurrentMediaTime()
                case .down, .downHolding: pointer.press()
                case .up: pointer.release()
                default: break
                }
            case .zoom(let factor, let point):
                map.zoom(by: factor, around: point)
                // Another size chosen by hand while typing stays.
                if beforeTyping != nil { typingSize = map.scale }
            case .pan(let distance): map.pan(by: distance)
            case .feel: feel.impactOccurred()
            case .tapped: tapped()
            }
        }
        if !inputs.isEmpty {
            link.send(touched(inputs))
            if gestures.mode == .trackpad { map.keepInSight(gestures.pointer) }
        }
        place()
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { gestures.mode != .watch }
    func setTyping(_ typing: Bool) {
        guard typing != isFirstResponder else { return }
        // Not during a SwiftUI update.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            if typing { self.becomeFirstResponder() } else { self.resignFirstResponder() }
        }
    }
    @discardableResult
    override func resignFirstResponder() -> Bool {
        let done = super.resignFirstResponder()
        if done { DispatchQueue.main.async { [weak self] in self?.typingEnded() } }
        return done
    }
    var hasText: Bool { true }
    func insertText(_ text: String) { typed(text) }
    func deleteBackward() { deleted() }
    // The PC gets exactly what is typed; nothing here is a sentence to improve or remember.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark
}

/// Keeps the display link from holding on to the view.
private final class HubLiveFrameTarget: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func tick() { run() }
}
