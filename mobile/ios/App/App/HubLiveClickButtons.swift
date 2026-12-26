import SwiftUI
import UIKit
import HubNative

/// The two mouse buttons next to the trackpad: see-through, and held like real
/// ones, so one thumb holds Left while another finger drags.
struct HubLiveClickButtons: View {
    let press: (HubLiveInput.Button, _ down: Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            HubLiveClickButton(title: String(localized: "Left"), label: String(localized: "Left click"), id: "hub.live.click.left") { press(.left, $0) }
                .frame(width: 68, height: 68)
            HubLiveClickButton(title: String(localized: "Right"), label: String(localized: "Right click"), id: "hub.live.click.right") { press(.right, $0) }
                .frame(width: 68, height: 68)
        }
    }
}

/// UIKit says when a finger is taken away by the system; a SwiftUI gesture does
/// not, and the PC's mouse button would stay down.
private struct HubLiveClickButton: UIViewRepresentable {
    let title: String, label: String, id: String
    let press: (Bool) -> Void

    func makeUIView(context: Context) -> HubLiveClickControl { HubLiveClickControl(title: title, label: label, id: id) }
    func updateUIView(_ view: HubLiveClickControl, context: Context) { view.press = press }
    static func dismantleUIView(_ view: HubLiveClickControl, coordinator: ()) { view.letGo() }
}

private final class HubLiveClickControl: UIControl {
    var press: (Bool) -> Void = { _ in }
    private var down = false
    private let words = UILabel()
    private let feel = UIImpactFeedbackGenerator(style: .light)

    init(title: String, label: String, id: String) {
        super.init(frame: .zero)
        words.text = title
        words.font = .systemFont(ofSize: 13, weight: .semibold)
        words.textColor = UIColor.white
        words.textAlignment = .center
        words.layer.shadowOpacity = 0.8
        words.layer.shadowRadius = 2
        words.layer.shadowOffset = .zero
        addSubview(words)
        layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
        layer.borderWidth = 1.5
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityIdentifier = id
        accessibilityTraits = .button
        addTarget(self, action: #selector(pressed), for: .touchDown)
        addTarget(self, action: #selector(letGo), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        paint()
    }
    required init?(coder: NSCoder) { fatalError("Use init(title:label:id:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        words.frame = bounds
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
    }
    /// A little around the circle counts too.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -6, dy: -6).contains(point) }
    override func accessibilityActivate() -> Bool { pressed(); letGo(); return true }

    @objc private func pressed() {
        guard !down else { return }
        down = true; paint(); feel.impactOccurred()
        press(true)
    }
    @objc func letGo() {
        guard down else { return }
        down = false; paint()
        press(false)
    }
    /// Dark glass: its white words can be read on a white page as well as on the black edges.
    private func paint() { backgroundColor = UIColor(white: down ? 0.45 : 0.1, alpha: down ? 0.75 : 0.65) }
}
