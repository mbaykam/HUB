import SwiftUI
import UIKit
import HubNative

/// The assistant's chosen name, as last loaded from HUB (Settings → Assistant).
enum HubAssistantName {
    static let key = "hub.assistantName"
    static var current: String {
        let name = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "HUB" : name
    }
}

/// How far the drawer is up. Its own small model, so only the panel's place
/// changes with the finger and nothing inside it is drawn again.
@MainActor
final class HubDrawerMotion: ObservableObject {
    /// 0 is closed, 1 is all the way up.
    @Published fileprivate(set) var shown: CGFloat = 0
    fileprivate var height: CGFloat = 700

    /// Exactly where the finger is.
    func follow(points: CGFloat) { shown = max(0.001, min(1, points / max(1, height))) }

    func settle(open: Bool) {
        guard open, shown == 0 else { glide(open ? 1 : 0); return }
        // The panel has to be there before it can move.
        shown = 0.001
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.glide(1) }
    }

    fileprivate func glide(_ value: CGFloat) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { shown = value }
    }
}

/// The assistant in the middle of the bar. A tap opens a quick chat. Swiping up
/// from it, or holding it first, pulls up projects and earlier chats: the panel
/// stays with the finger and goes back down with it.
@MainActor
struct HubAssistantButton: View {
    let name: String
    let opening: Bool
    let motion: HubDrawerMotion
    let open: () -> Void
    /// A finger starts to pull: the drawer shows its first page.
    let liftDrawer: () -> Void
    let openDrawer: () -> Void
    @GestureState private var pressing = false
    @State private var lifting = false
    @State private var held = false
    @State private var hold: Task<Void, Never>?
    private static let peek: CGFloat = 90

    var body: some View {
        HubAssistantMark(busy: opening)
            .scaleEffect(pressing ? 0.9 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: pressing)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
            .gesture(press)
            .onChange(of: pressing) { down in
                hold?.cancel()
                if down {
                    hold = Task {
                        do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
                        guard !lifting else { return }
                        held = true
                        begin()
                        motion.follow(points: 1)
                        do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
                        if !lifting { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { motion.follow(points: Self.peek) } }
                    }
                } else {
                    // A press the system took away never reaches its end.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        guard !pressing, lifting || held else { return }
                        lifting = false
                        held = false
                        motion.settle(open: false)
                    }
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Talk to \(name)")
            .accessibilityHint("Opens a new chat. Hold and swipe up for projects and earlier chats.")
            .accessibilityAction { open() }
            .accessibilityAction(named: Text("Projects and chats")) { openDrawer() }
            .accessibilityIdentifier("hub.tab.assistant")
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($pressing) { _, state, _ in state = true }
            .onChanged { value in
                let up = -value.translation.height
                if !held, abs(value.translation.width) > 40 { hold?.cancel() }
                if !lifting, up > 12 {
                    lifting = true
                    hold?.cancel()
                    if !held { begin() }
                }
                // The top edge catches up with the finger, then stays with it.
                if lifting { motion.follow(points: up + (held ? Self.peek : min(60, up))) }
            }
            .onEnded { value in
                hold?.cancel()
                let up = -value.translation.height, predicted = -value.predictedEndTranslation.height
                let still = abs(value.translation.width) < 30 && abs(value.translation.height) < 30
                if lifting ? HubDrawerMove.opens(up: up, predicted: predicted) : held { openDrawer() }
                else if lifting || held { motion.settle(open: false) }
                else if still { open() }
                lifting = false
                held = false
            }
    }

    private func begin() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        liftDrawer()
    }
}

/// The panel's place while it moves.
@MainActor
private struct HubDrawerLift: ViewModifier {
    @ObservedObject var motion: HubDrawerMotion
    let height: CGFloat

    func body(content: Content) -> some View { content.offset(y: height * 1.12 * (1 - motion.shown)) }
}

@MainActor
private struct HubDrawerShade: View {
    @ObservedObject var motion: HubDrawerMotion

    var body: some View { Color.black.opacity(0.5 * motion.shown).ignoresSafeArea() }
}

/// A panel that rises over the tabs and the bar. Pages opened from it slide
/// over it, so Back returns to it.
struct HubDrawer<Header: View, Content: View, Actions: View>: View {
    let isOpen: Bool
    let motion: HubDrawerMotion
    let close: () -> Void
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    /// Stays at the bottom, next to the thumb.
    @ViewBuilder var actions: () -> Actions
    /// Built when a finger starts to pull, gone once it is down again.
    @State private var mounted = false

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height * 0.88
            ZStack(alignment: .bottom) {
                if mounted {
                    HubDrawerShade(motion: motion)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                    panel
                        .frame(height: height)
                        .modifier(HubDrawerLift(motion: motion, height: height))
                        .accessibilityAddTraits(isOpen ? .isModal : [])
                        .accessibilityAction(.escape, close)
                        .accessibilityHidden(!isOpen)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(isOpen)
            .onAppear { motion.height = height }
            .onChange(of: height) { motion.height = $0 }
        }
        .onReceive(motion.$shown) { shown in
            if shown > 0 {
                if !mounted { mounted = true }
            } else if mounted {
                // Once it has gone down, unless it was pulled up again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if motion.shown == 0 { mounted = false } }
            }
        }
        .onChange(of: isOpen) { motion.settle(open: $0) }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button(action: close) {
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 38, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.hub)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("hub.drawer.close")
                header()
            }
            .contentShape(Rectangle())
            .simultaneousGesture(pull)
            content()
            actions()
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
            shape.fill(Color(uiColor: HubWorkspacePalette.background))
                .overlay(shape.fill(HubWorkspacePalette.tile))
                .overlay(shape.strokeBorder(HubWorkspacePalette.border.opacity(0.14), lineWidth: 0.8))
                // Past the bottom of the screen, so only the top corners show.
                .padding(.bottom, -80)
        }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { motion.follow(points: motion.height - max(0, $0.translation.height)) }
            .onEnded { value in
                if HubDrawerMove.closes(down: value.translation.height, predicted: value.predictedEndTranslation.height) { close() }
                else { motion.settle(open: true) }
            }
    }
}

/// One of the round-cornered choices at the bottom of the drawer.
struct HubDrawerAction: View {
    let title: LocalizedStringKey
    let icon: String

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(HubWorkspacePalette.border.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        // Four next to each other: beyond this size the words would not fit.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
