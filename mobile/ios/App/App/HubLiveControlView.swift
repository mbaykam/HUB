import SwiftUI
import UIKit
import HubNative

/// The PC (or the assistant's browser) on the whole phone: watch it, and take
/// control of the PC.
@MainActor
struct HubLiveControlView: View {
    /// The chat whose browser this is about, when there is one.
    let browserSession: String?
    let close: () -> Void

    @ObservedObject private var link = HubLiveScreenLink.shared
    @ObservedObject private var live = HubLiveCall.shared
    @ObservedObject private var permission = HubLiveScreenLink.shared.permission
    @State private var connecting = false
    @AppStorage("hub.live.trackpad") private var trackpad = false
    @State private var browser: Bool
    @State private var bars = true
    @State private var typing = false
    @State private var keys = HubScreenKeys()
    @State private var hint = false
    /// The owner put the buttons away to see everything.
    @State private var clean = false
    @State private var pressed = false
    @State private var said: String?

    init(browserSession: String?, startWithBrowser: Bool, close: @escaping () -> Void) {
        self.browserSession = browserSession
        self.close = close
        _browser = State(initialValue: startWithBrowser)
    }

    private var mode: HubScreenGestures.Mode { !link.controlling ? .watch : trackpad ? .trackpad : .touch }
    /// Sideways the keyboard leaves only a strip; nothing lies over the text there.
    private var strip: Bool { typing && link.controlling && UIScreen.main.bounds.width > UIScreen.main.bounds.height }
    /// What the assistant does right now with what is watched here.
    private var step: HubLiveWork? {
        guard !link.controlling, let work = link.floating.shown, !work.ended, work.kind == (browser ? .browser : .pc) else { return nil }
        return work
    }
    private var barsShown: Bool { bars || link.controlling || link.control == .starting }

    var body: some View {
        GeometryReader { room in
            let sideways = room.size.width > room.size.height
            ZStack {
                HubLiveCanvas(mode: mode, covered: covered(room.safeAreaInsets, sideways: sideways), typing: typing && link.controlling,
                              pressed: pressed,
                              tapped: { withAnimation(.easeOut(duration: 0.15)) { bars.toggle() } },
                              touched: { keys.held.isEmpty ? $0 : keys.touch($0) },
                              typed: { link.send(keys.type($0)) }, deleted: { link.send(keys.press("backspace")) },
                              typingEnded: { typing = false })
                    .ignoresSafeArea()
                VStack(spacing: 8) {
                    // Always there: a tap that missed Close used to hide it.
                    topBar.overlay { if sideways, browserSession == nil, let step { HubLiveStepLine(work: step) } }.modifier(HubLiveAway(away: strip))
                    notes
                    if link.behind, !strip { behindButton }
                    if permission.offer != nil, !browser, !strip { connectButton }
                    if let step, !sideways || browserSession != nil { HubLiveStepLine(work: step) }
                    Spacer(minLength: 0)
                    if !link.controlling { HubLiveCallWords() }
                    // The camera sits in the middle of a side, where these are above a keyboard.
                    if barsShown { bottomBar.padding(.leading, sideways && typing ? room.safeAreaInsets.leading : 0).padding(.trailing, sideways && typing ? room.safeAreaInsets.trailing : 0) }
                }
                .padding(.vertical, sideways ? 12 : 4)
                // Sideways the buttons use the black edges beside the picture.
                .ignoresSafeArea(.container, edges: sideways ? [.horizontal, .bottom] : [])
                if link.controlling, !strip {
                    HubLiveScrollRail { link.send([.wheel($0, horizontal: false)]) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(HubWorkspacePalette.accent)
        .sheet(isPresented: $connecting) { HubPermissionConnectView(screens: permission) }
        .onAppear { live.trouble = nil; watch() }
        .onChange(of: live.trouble) { if let text = $0 { say(text); live.trouble = nil } }
        .onDisappear {
            if link.control != .off { link.releaseControl() }
            link.want(nil, for: .fullScreen)
        }
        .onChange(of: browser) { _ in
            if link.control != .off { link.releaseControl() }
            watch()
        }
        .onChange(of: link.controlling) { on in
            keys.clear()
            pressed = false
            if !on { typing = false; bars = true; clean = false }
            showHint(on)
        }
        .onChange(of: trackpad) { _ in pressed = false; showHint(link.controlling) }
    }

    private func watch() { link.want(HubLiveScreenLink.Want(source: browser ? .browser(sessionID: browserSession) : .pc, full: true), for: .fullScreen) }
    /// The picture gets the whole phone except the camera; the buttons lie over it.
    private func covered(_ safe: EdgeInsets, sideways: Bool) -> UIEdgeInsets {
        let keyboard = typing && link.controlling ? safe.bottom + 52 : 0
        return UIEdgeInsets(top: sideways ? 0 : safe.top, left: safe.leading, bottom: keyboard, right: safe.trailing)
    }
    private func say(_ text: String) {
        withAnimation { said = text; hint = false }
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if said == text { withAnimation { said = nil } }
        }
    }
    private func click(_ button: HubLiveInput.Button, _ down: Bool) {
        pressed = down
        let input = HubLiveInput.down(button)
        link.send(down ? (keys.held.isEmpty ? [input] : keys.touch([input])) : [.up(button)])
    }
    private func showHint(_ on: Bool) {
        withAnimation { hint = on }
        guard on else { return }
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            withAnimation { hint = false }
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44) }
                .hubGlassCircle()
                .accessibilityLabel("Close")
                .accessibilityIdentifier("hub.live.close")
                .modifier(HubLiveAway(away: clean))
            if link.controlling {
                Button {
                    typing = false
                    withAnimation(.easeOut(duration: 0.15)) { clean.toggle() }
                } label: {
                    HubLiveFaintIcon(symbol: clean ? "eye" : "eye.slash", faint: clean)
                }
                    .accessibilityLabel(clean ? "Show the buttons" : "Hide the buttons")
                    .accessibilityIdentifier("hub.live.clean")
            }
            Spacer()
            if browserSession != nil, !link.controlling {
                Picker("What to watch", selection: $browser) {
                    Text("Browser").tag(true)
                    Text("PC").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 180)
                Spacer()
            }
            if link.controlling {
                HStack(spacing: 8) {
                    HubLiveClipboardButtons(link: link) { say($0) }
                    Button("Done") { link.releaseControl() }
                        .font(.headline).padding(.horizontal, 16).frame(minHeight: 44)
                        .hubGlass(Capsule())
                        .accessibilityHint("Gives the PC back to the assistant")
                        .accessibilityIdentifier("hub.live.done")
                }
                .modifier(HubLiveAway(away: clean))
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.hub)
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var bottomBar: some View {
        if link.controlling {
            VStack(spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    if trackpad, !strip { HubLiveClickButtons(press: click).padding(.bottom, typing ? 0 : 28) }
                    Spacer(minLength: 0)
                    if !typing {
                        VStack(spacing: 8) {
                            // Stays when the other buttons are away: typing is what they are put away for.
                            Button { typing = true } label: { HubLiveFaintIcon(symbol: "keyboard", faint: clean) }
                                .buttonStyle(.hub)
                                .accessibilityLabel("Show keyboard")
                                .accessibilityIdentifier("hub.live.keyboard")
                            round(trackpad ? "hand.tap" : "rectangle.and.hand.point.up.left", trackpad ? "Tap directly on the screen" : "Use the phone as a trackpad") { trackpad.toggle() }
                                .modifier(HubLiveAway(away: clean))
                        }
                    }
                }
                if typing {
                    HStack(spacing: 8) {
                        round("keyboard.chevron.compact.down", "Hide keyboard") { typing = false }
                        keyRow
                    }
                }
            }
            .padding(.horizontal, 12)
        } else {
            HStack(spacing: 10) {
                HubLiveCallControls()
                if !browser { controlButton }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private var controlButton: some View {
        Button { link.takeControl() } label: {
            Group {
                // A call needs the room for its own buttons.
                if live.call != nil {
                    if link.control == .starting { ProgressView() } else { Image(systemName: "cursorarrow.rays").font(.headline) }
                } else {
                    HStack(spacing: 8) {
                        if link.control == .starting { ProgressView() }
                        Text(link.control == .starting ? "Getting the PC ready" : "Take control").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 20)
                }
            }
            .foregroundStyle(HubWorkspacePalette.onAccent)
            .frame(minWidth: 48, minHeight: 48)
        }
        .buttonStyle(.hub)
        .hubGlass(Capsule(), tint: HubWorkspacePalette.accent)
        .disabled(link.control == .starting || !link.connected || link.trouble != nil && !permission.canShow)
        .accessibilityLabel(link.control == .starting ? "Getting the PC ready" : "Take control")
        .accessibilityHint("The assistant waits while you have control")
        .accessibilityIdentifier("hub.live.control")
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.headline).frame(width: 44, height: 44) }
            .buttonStyle(.hub)
            .hubGlassCircle()
            .accessibilityLabel(label)
    }

    private var keyRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyButton("Esc") { link.send(keys.press("esc")) }
                keyButton("Tab") { link.send(keys.press("tab")) }
                held("Ctrl", .ctrl)
                held("Alt", .alt)
                held("Win", .win)
                held("Shift", .shift)
                arrow("arrow.left", "left", "Left")
                arrow("arrow.up", "up", "Up")
                arrow("arrow.down", "down", "Down")
                arrow("arrow.right", "right", "Right")
                keyButton("Del") { link.send(keys.press("delete")) }
            }
            .padding(.trailing, 12)
        }
        .frame(height: 44)
        .padding(.trailing, -12)
    }
    private func held(_ title: String, _ key: HubScreenKeys.Held) -> some View {
        keyButton(title, on: keys.held.contains(key)) { link.send(keys.toggle(key)) }
            .accessibilityAddTraits(keys.held.contains(key) ? .isSelected : [])
            .accessibilityHint("Held for the next key or tap")
    }
    private func arrow(_ symbol: String, _ key: String, _ label: LocalizedStringKey) -> some View {
        Button { link.send(keys.press(key)) } label: { Image(systemName: symbol).frame(width: 44, height: 44) }
            .buttonStyle(HubLiveKeyStyle(on: false))
            .accessibilityLabel(label)
    }
    private func keyButton(_ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: title).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44) }
            .buttonStyle(HubLiveKeyStyle(on: on))
    }

    // MARK: What the owner should know

    private var notes: some View {
        TimelineView(.periodic(from: .now, by: 1)) { moment in
            let age = link.store.at.map { max(0, moment.date.timeIntervalSince($0)) }
            let old = HubLiveHealth.note(connected: link.connected, pictureAge: age)
            VStack(spacing: 6) {
                if let text = link.trouble ?? old { note(text, busy: !link.connected) }
                if let text = link.controlNote { note(text) }
                if let said { note(said) }
                if hint, link.controlNote == nil {
                    note(trackpad ? "Move with one finger, tap to click, two fingers to scroll. Hold Left while you move to drag. The assistant waits." : "Tap to click, hold for a right click, two fingers to scroll. The assistant waits.")
                }
            }
        }
        .allowsHitTesting(false)
    }
    /// Only while the installer on the PC is waiting for it.
    private var connectButton: some View {
        Button { connecting = true } label: { Text("Connect this iPhone").font(.headline).padding(.horizontal, 18).frame(minHeight: 44) }
            .buttonStyle(.hub)
            .hubGlass(Capsule())
            .accessibilityHint("For Windows permission and sign-in screens")
            .accessibilityIdentifier("hub.live.connect")
    }
    private var behindButton: some View {
        Button { link.showDesktop() } label: { Text("Show the desktop").font(.headline).padding(.horizontal, 18).frame(minHeight: 44) }
            .buttonStyle(.hub)
            .hubGlass(Capsule())
            .accessibilityIdentifier("hub.live.desktop")
    }
    private func note(_ text: String, busy: Bool = false) -> some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small) }
            Text(text).font(.subheadline).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 24)
    }
}

/// Not glass: faded glass that changes under the finger loses touches.
private struct HubLiveFaintIcon: View {
    let symbol: String
    let faint: Bool
    var body: some View {
        Image(systemName: symbol).font(.headline)
            .foregroundColor(.white.opacity(faint ? 0.6 : 1))
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color.black.opacity(faint ? 0.25 : 0.65)))
            .overlay(Circle().strokeBorder(Color.white.opacity(faint ? 0.2 : 0.12)))
            .contentShape(Circle())
    }
}

/// A thin handle at the edge: pull it up or down and the PC scrolls, faster
/// the faster it is pulled. It springs back, so there is always more to pull.
private struct HubLiveScrollRail: View {
    let turn: (Int) -> Void
    @State private var pulled: CGFloat = 0
    @State private var last: DragGesture.Value?
    @State private var rest: CGFloat = 0

    var body: some View {
        Capsule().fill(Color.white.opacity(last == nil ? 0.4 : 0.85))
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5))
            .frame(width: last == nil ? 4 : 6, height: 56)
            .offset(y: max(-60, min(60, pulled)))
            .frame(width: 30, height: 150)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged(pull).onEnded { _ in
                withAnimation(.easeOut(duration: 0.2)) { pulled = 0; last = nil }
                rest = 0
            })
            .accessibilityElement()
            .accessibilityLabel("Scroll the PC")
            .accessibilityAdjustableAction { turn($0 == .increment ? -360 : 360) }
            .accessibilityIdentifier("hub.live.scroll")
    }
    private func pull(_ now: DragGesture.Value) {
        let from = last?.translation.height ?? 0, step = now.translation.height - from
        let time = max(now.time.timeIntervalSince(last?.time ?? now.time), 0.008)
        // Like the handle beside a page: down shows what is further down.
        rest -= step * (4 + min(abs(step) / CGFloat(time) / 60, 14))
        last = now; pulled = now.translation.height
        guard abs(rest) >= 12 else { return }
        let whole = rest.rounded(.towardZero)
        rest -= whole
        turn(Int(max(-2_400, min(2_400, whole))))
    }
}

/// Out of sight and out of reach, while its place stays free.
private struct HubLiveAway: ViewModifier {
    let away: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if away { content.hidden() } else { content }
    }
}

private struct HubLiveKeyStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(on ? HubWorkspacePalette.onAccent : Color.primary)
            .background(on ? HubWorkspacePalette.accent : HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Opens the full view over whatever is on the screen.
@MainActor
enum HubLiveScreen {
    /// The floating window hides behind these.
    private(set) static weak var open: UIViewController?

    static func watchPC() { show(browserSession: nil, browser: false) }
    static func show(_ work: HubLiveWork) {
        switch work.kind {
        case .pc: show(browserSession: nil, browser: false)
        case .browser: show(browserSession: work.sessionId, browser: true)
        }
    }
    private static func show(browserSession: String?, browser: Bool) {
        guard open == nil, let top else { return }
        let page = HubLiveControlController(rootView: HubLiveControlView(browserSession: browserSession, startWithBrowser: browser) { open?.presentingViewController?.dismiss(animated: true) })
        page.modalPresentationStyle = .fullScreen
        page.view.backgroundColor = .black
        open = page
        top.present(page, animated: true)
    }
    private static var top: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var found = (windows.first { $0.isKeyWindow } ?? windows.first { $0.windowLevel == .normal })?.rootViewController
        while let next = found?.presentedViewController, !next.isBeingDismissed { found = next }
        return found
    }
}

/// A drag at the edge belongs to the PC first, not to iOS.
private final class HubLiveControlController: UIHostingController<HubLiveControlView> {
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var prefersHomeIndicatorAutoHidden: Bool { false }
}
