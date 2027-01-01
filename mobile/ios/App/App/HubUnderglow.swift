import SwiftUI
import UIKit
import HubNative

/// The faint light that rises from the bottom edge of the screen.
struct HubGlow: Equatable {
    /// The light passes from one to the next and back to the first.
    var colours: [UInt32]
    /// 1 is the designed brightness.
    var strength: Double
    var moves: Bool
}

/// What moves the glow besides its own slow drift: how loud a call is right
/// now, from silent (0) to loud (1), and whether HUB works on an answer in the
/// open chat. No view is drawn again for either.
@MainActor
final class HubGlowLevel {
    static let shared = HubGlowLevel()
    /// How much faster the light passes while HUB works.
    private static let workSpeed = 3.2

    private(set) var level: CGFloat = 0
    /// HUB works: the light is a little brighter, faster, and breathes.
    private(set) var isWorking = false
    private(set) var clock = HubGlowClock()
    private let views = NSHashTable<HubUnderglowView>.weakObjects()
    private var chats: Set<String> = []
    private var change: Task<Void, Never>?

    fileprivate func add(_ view: HubUnderglowView) { views.add(view) }

    func set(_ value: CGFloat) {
        let next = max(0, min(1, value))
        guard abs(next - level) > 0.01 || (next == 0 && level != 0) else { return }
        level = next
        views.allObjects.forEach { $0.follow() }
    }

    /// Said by a chat, when HUB starts working in it and when it is done.
    func work(in chat: String, _ on: Bool) {
        let before = !chats.isEmpty
        if on { chats.insert(chat) } else { chats.remove(chat) }
        guard before == chats.isEmpty else { return }
        change?.cancel()
        change = Task { await turn(working: on) }
    }

    /// Up in about a second and down in two. A short gap between two steps
    /// does not make it calm down.
    private func turn(working: Bool) async {
        if !working {
            do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
        }
        isWorking = working
        views.allObjects.forEach { $0.showWork() }
        for speed in HubGlowClock.steps(from: clock.speed, to: working ? Self.workSpeed : 1, count: 14) {
            clock.run(at: speed, from: CACurrentMediaTime())
            views.allObjects.forEach { $0.keepTime() }
            do { try await Task.sleep(nanoseconds: working ? 70_000_000 : 140_000_000) } catch { return }
        }
    }
}

/// Tells the glow that HUB works in this chat, as long as the chat is open.
struct HubWorkGlow: ViewModifier {
    let chat: String
    let working: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { HubGlowLevel.shared.work(in: chat, working) }
            .onChange(of: working) { HubGlowLevel.shared.work(in: chat, $0) }
            .onDisappear { HubGlowLevel.shared.work(in: chat, false) }
    }
}

struct HubUnderglow: UIViewRepresentable {
    let glow: HubGlow

    func makeUIView(context: Context) -> HubUnderglowView { HubUnderglowView(glow: glow) }
    func updateUIView(_ view: HubUnderglowView, context: Context) { view.show(glow) }
}

/// Three soft lights along the bottom edge. Core Animation moves and colours
/// them on the graphics side, so the app itself does nothing per frame. They
/// follow the clock, so every page shows the same light at the same moment.
/// Still with Reduce Motion and in Low Power Mode.
final class HubUnderglowView: UIView {
    /// How much brighter and taller the light gets at the loudest.
    private static let loud = 2.1, rise: CGFloat = 0.55
    /// While HUB works the light stands as if a call were this loud, and
    /// breathes this much taller.
    private static let workLevel: CGFloat = 0.34, breath: CGFloat = 0.16, breathSeconds = 2.8
    private static let secondsPerColour = 4.0, swaySeconds = 24.0, samples = 48
    private static let places: [(x: Double, sway: Double, height: Double)] = [(0.12, 0.10, 0.25), (0.50, 0.13, 0.30), (0.88, 0.10, 0.25)]
    /// Where each light fades out, in units of its own size.
    private static let reach = 2.4
    private static let stops = (0...8).map { Double($0) / 8 }

    private var glow: HubGlow
    /// The stage rises with a voice, the chest breathes while HUB works, and
    /// the flow holds the lights and their time.
    private let stage = CALayer(), chest = CALayer(), flow = CALayer()
    private let lights = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private var drawnSize = CGSize.zero
    private var observers: [NSObjectProtocol] = []

    init(glow: HubGlow) {
        self.glow = glow
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        for part in [stage, chest, flow] { part.anchorPoint = CGPoint(x: 0.5, y: 1) }
        layer.addSublayer(stage)
        stage.addSublayer(chest)
        chest.addSublayer(flow)
        for light in lights {
            light.type = .radial
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.locations = Self.stops.map { NSNumber(value: $0) }
            flow.addSublayer(light)
        }
        // iOS drops running animations while the app is away.
        let names = [UIApplication.willEnterForegroundNotification, UIAccessibility.reduceMotionStatusDidChangeNotification, .NSProcessInfoPowerStateDidChange]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.redraw() }
            }
        }
        HubGlowLevel.shared.add(self)
    }

    required init?(coder: NSCoder) { fatalError("Use init(glow:)") }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

    func show(_ next: HubGlow) {
        guard next != glow else { return }
        glow = next
        redraw()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { redraw() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != drawnSize { draw() }
    }

    private func redraw() {
        drawnSize = .zero
        setNeedsLayout()
    }

    private var moving: Bool {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests wait for the screen to settle.
        if ProcessInfo.processInfo.arguments.contains("--hub-native-home-fixture") { return false }
        #endif
        return glow.moves && !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func draw() {
        let size = bounds.size
        guard window != nil, size.width > 0, size.height > 0, !glow.colours.isEmpty else { return }
        drawnSize = size
        let moving = self.moving, count = Double(glow.colours.count), width = Double(size.width), height = Double(size.height)
        let now = HubGlowLevel.shared.clock.phase(at: CACurrentMediaTime())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for part in [stage, chest, flow] {
            part.bounds = CGRect(origin: .zero, size: size)
            part.position = CGPoint(x: size.width / 2, y: size.height)
        }
        keepTime()
        for (index, light) in lights.enumerated() {
            let place = Self.places[index], k = Double(index)
            light.removeAllAnimations()
            light.bounds = CGRect(x: 0, y: 0, width: width * 0.36 * 2 * Self.reach,
                                  height: height * place.height * 0.62 * 2 * Self.reach)
            let x: (Double) -> Double = { t in width * (place.x + place.sway * sin(2 * .pi * t * Double(1 + index % 2) + k * 2.1)) }
            let tall: (Double) -> Double = { t in 1 + 0.13 * sin(2 * .pi * t * 3 + k * 1.7) }
            // Neighbours in the order of colours, so they melt into each other.
            let colours: (Double) -> [CGColor] = { t in self.stopColours(count * t + (k - 1) * 0.55) }
            // Standing still, the middle light shows the second colour.
            light.position = CGPoint(x: x(0), y: height * 1.02)
            light.colors = colours(1 / count)
            guard moving else { continue }
            let steps = (0...Self.samples).map { Double($0) / Double(Self.samples) }
            light.add(cycle("position.x", steps.map(x), seconds: Self.swaySeconds, now: now), forKey: "sway")
            light.add(cycle("transform.scale.y", steps.map(tall), seconds: Self.swaySeconds, now: now), forKey: "breathe")
            if count > 1 { light.add(cycle("colors", steps.map(colours), seconds: Self.secondsPerColour * count, now: now), forKey: "colours") }
        }
        CATransaction.commit()
        follow(animated: false)
        chest.removeAllAnimations()
        breathe()
    }

    private func cycle(_ path: String, _ values: [Any], seconds: Double, now: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = now.truncatingRemainder(dividingBy: seconds)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        return animation
    }

    /// The light rises quickly with a voice and falls back a little slower.
    fileprivate func follow(animated: Bool = true, seconds: Double? = nil) {
        let glow = HubGlowLevel.shared, level = max(glow.level, glow.isWorking && moving ? Self.workLevel : 0)
        let rest = 1 / Self.loud, opacity = Float(rest + (1 - rest) * Double(level)), rising = opacity > stage.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(seconds ?? (rising ? 0.16 : 0.32))
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        stage.opacity = opacity
        stage.transform = CATransform3DMakeScale(1, 1 + Self.rise * level, 1)
        CATransaction.commit()
    }

    // MARK: While HUB works

    /// HUB began to work, or is done.
    fileprivate func showWork() {
        guard window != nil else { return }
        follow(seconds: HubGlowLevel.shared.isWorking ? 0.8 : 1.8)
        breathe()
    }

    /// The lights go on from where they are at the speed of the moment.
    fileprivate func keepTime() {
        let now = CACurrentMediaTime(), here = flow.convertTime(now, from: nil), outside = chest.convertTime(now, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flow.speed = Float(HubGlowLevel.shared.clock.speed)
        flow.timeOffset = here
        flow.beginTime = outside
        CATransaction.commit()
    }

    private func breathe() {
        let path = "transform.scale.y"
        if HubGlowLevel.shared.isWorking && moving {
            guard chest.animation(forKey: "breath") == nil else { return }
            let height = (chest.presentation()?.value(forKeyPath: path) as? CGFloat) ?? 1
            let breath = CAKeyframeAnimation(keyPath: path)
            breath.values = [1, 1 + Self.breath, 1]
            breath.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            breath.duration = Self.breathSeconds
            breath.repeatCount = .infinity
            breath.isRemovedOnCompletion = false
            // Taken up again while it settles, it goes on from that height.
            breath.timeOffset = Double(max(0, min(1, (height - 1) / Self.breath))) * Self.breathSeconds / 2
            chest.removeAnimation(forKey: "settle")
            chest.add(breath, forKey: "breath")
        } else if chest.animation(forKey: "breath") != nil {
            let settle = CABasicAnimation(keyPath: path)
            settle.fromValue = chest.presentation()?.value(forKeyPath: path) ?? 1
            settle.toValue = 1
            settle.duration = 1.4
            settle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            chest.removeAnimation(forKey: "breath")
            chest.add(settle, forKey: "settle")
        }
    }

    // MARK: Colour

    /// One light at a point in the colour cycle, from its middle outwards.
    private func stopColours(_ position: Double) -> [CGColor] {
        let count = glow.colours.count
        let place = position - (position / Double(count)).rounded(.down) * Double(count)
        let first = min(count - 1, Int(place)), part = place - Double(first), ease = part * part * (3 - 2 * part)
        let a = Self.light(glow.colours[first]), b = Self.light(glow.colours[(first + 1) % count])
        let mixed = zip(a, b).map { ($0 * (1 - ease) + $1 * ease) * glow.strength * Self.loud }
        let peak = max(mixed.max() ?? 0, 0.001), alpha = min(1, peak)
        return Self.stops.map { stop in
            let fade = stop == 1 ? 0 : exp(-pow(stop * Self.reach, 2))
            return CGColor(red: mixed[0] / peak, green: mixed[1] / peak, blue: mixed[2] / peak, alpha: alpha * fade)
        }
    }

    /// A colour as light at the designed brightness; evened out, so yellow
    /// does not outshine blue.
    private static func light(_ hex: UInt32) -> [Double] {
        let parts = [Double((hex >> 16) & 255), Double((hex >> 8) & 255), Double(hex & 255)]
        let bright = max(1, 0.30 * parts[0] + 0.59 * parts[1] + 0.11 * parts[2])
        return parts.map { $0 / pow(bright, 0.55) * 2.7 / 255 }
    }
}
