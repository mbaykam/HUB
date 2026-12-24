import SwiftUI
import UIKit

/// The assistant in the middle of the bar. A tap opens the conversation;
/// holding it, or swiping up from it, brings up projects and earlier chats.
@MainActor
struct HubAssistantButton: View {
    let name: String
    let opening: Bool
    let open: () -> Void
    let openDrawer: () -> Void
    @GestureState private var pressing = false
    /// This press already brought up the drawer, so letting go opens nothing more.
    @State private var raised = false
    @State private var hold: Task<Void, Never>?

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
                        raise()
                    }
                } else {
                    // A press the system took away never reaches its end.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { raised = false }
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Talk to \(name)")
            .accessibilityHint("Opens your conversation. Hold and swipe up for projects and earlier chats.")
            .accessibilityAction { open() }
            .accessibilityAction(named: Text("Projects and chats")) { openDrawer() }
            .accessibilityIdentifier("hub.tab.assistant")
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, state, _ in state = true }
            .onChanged { value in
                if abs(value.translation.width) > 40 { hold?.cancel() }
                if !raised, value.translation.height < -24 { raise() }
            }
            .onEnded { value in
                hold?.cancel()
                let still = abs(value.translation.width) < 30 && abs(value.translation.height) < 30
                if !raised, still { open() }
                raised = false
            }
    }

    private func raise() {
        guard !raised else { return }
        raised = true
        hold?.cancel()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        openDrawer()
    }
}

/// A panel that rises over the tabs and the bar. Pages opened from it slide
/// over it, so Back returns to it.
struct HubDrawer<Header: View, Content: View, Actions: View>: View {
    let isOpen: Bool
    let close: () -> Void
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    /// Stays at the bottom, next to the thumb.
    @ViewBuilder var actions: () -> Actions
    @State private var pulled: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                if isOpen {
                    Color.black.opacity(0.5).ignoresSafeArea()
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    panel
                        .frame(height: geometry.size.height * 0.88)
                        .offset(y: pulled)
                        .transition(.move(edge: .bottom))
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape, close)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onChange(of: isOpen) { open in if open { pulled = 0 } }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button(action: close) {
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 38, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
        DragGesture(minimumDistance: 8)
            .onChanged { pulled = max(0, $0.translation.height) }
            .onEnded { value in
                if value.translation.height > 90 || value.predictedEndTranslation.height > 260 { close() }
                else { withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { pulled = 0 } }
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
