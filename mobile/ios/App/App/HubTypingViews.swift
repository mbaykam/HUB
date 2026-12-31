import SwiftUI
import UIKit
import HubNative

/// The assistant is typing: three dots in a bubble on its side of the chat,
/// until its first words are there.
struct HubTypingBubble: View {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HubTypingDots(still: still)
            .frame(width: HubTypingDotsView.size.width, height: HubTypingDotsView.size.height)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(Color(uiColor: HubThemeSettings.rgb(0x1D1D1F)), in: HubBubbleShape().scale(x: -1, y: 1))
            .scaleEffect(shown || still ? 1 : 0.7, anchor: .bottomLeading)
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(still ? .easeOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.72)) { shown = true } }
            .accessibilityElement()
            .accessibilityLabel("\(HubAssistantName.current) is typing")
            .accessibilityIdentifier("hub.chat.typing")
    }
}

private struct HubTypingDots: UIViewRepresentable {
    let still: Bool

    func makeUIView(context: Context) -> HubTypingDotsView { HubTypingDotsView(still: still) }
    func updateUIView(_ view: HubTypingDotsView, context: Context) { view.show(still: still) }
}

/// Core Animation moves the dots, so the app does nothing per frame and they
/// keep going while a long answer is taken in.
final class HubTypingDotsView: UIView {
    private static let dot: CGFloat = 7, gap: CGFloat = 5, hop: CGFloat = 3
    private static let seconds = 1.3, delay = 0.17
    static let size = CGSize(width: dot * 3 + gap * 2, height: dot + hop * 2)

    private let dots = [CALayer(), CALayer(), CALayer()]
    private var still: Bool
    private var observer: NSObjectProtocol?

    init(still: Bool) {
        self.still = still
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        isUserInteractionEnabled = false
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(index) * (Self.dot + Self.gap), y: Self.hop, width: Self.dot, height: Self.dot)
            dot.cornerRadius = Self.dot / 2
            dot.backgroundColor = HubThemeSettings.rgb(0xBDBDC2).cgColor
            layer.addSublayer(dot)
        }
        // iOS drops running animations while the app is away.
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.move() }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(still:)") }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override var intrinsicContentSize: CGSize { Self.size }

    func show(still next: Bool) {
        guard next != still else { return }
        still = next
        move()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { move() }
    }

    private var moves: Bool {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests wait for the screen to settle.
        if ProcessInfo.processInfo.arguments.contains("--hub-native-home-fixture") { return false }
        #endif
        return !still
    }

    /// One after the other, each dot hops and lights up, then all rest a moment.
    private func move() {
        for (index, dot) in dots.enumerated() {
            dot.removeAllAnimations()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dot.opacity = moves ? 0.4 : 0.75
            CATransaction.commit()
            guard moves else { continue }
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, -Self.hop, 0, 0]
            let light = CAKeyframeAnimation(keyPath: "opacity")
            light.values = [0.4, 1, 0.4, 0.4]
            for animation in [hop, light] {
                animation.keyTimes = [0, 0.18, 0.42, 1]
                animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .linear)]
            }
            let turn = CAAnimationGroup()
            turn.animations = [hop, light]
            turn.duration = Self.seconds
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            turn.beginTime = dot.convertTime(CACurrentMediaTime(), from: nil) + Double(index) * Self.delay
            dot.add(turn, forKey: "typing")
        }
    }
}

/// A reply while it is being written, laid out as it will be when it is done.
struct HubStreamingReply: View {
    let text: HubStreamingMarkdown

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A part keeps its place when the next one begins, so nothing moves.
            ForEach(text.blocks.indices, id: \.self) { index in
                HubMarkdownText(source: text.blocks[index]).equatable()
            }
            if text.drawing { HubWorkWords(words: String(localized: "Drawing"), running: true) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.chat.writing")
    }
}
