import SwiftUI

/// HUB's four places. The assistant sits in the middle of the bar.
enum HubTab: String, CaseIterable, Hashable {
    case home, projects, apps, brain

    var title: LocalizedStringKey {
        switch self {
        case .home: return "Home"
        case .projects: return "Projects"
        case .apps: return "Apps"
        case .brain: return "Brain"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .projects: return "square.stack"
        case .apps: return "square.grid.2x2"
        case .brain: return "brain"
        }
    }
}

/// The bar at the bottom: a tap on the assistant opens the conversation, a
/// long press offers talking, the camera and a new chat.
struct HubTabBar<Options: View>: View {
    @Binding var tab: HubTab
    let assistant: String
    let opening: Bool
    let openAssistant: () -> Void
    @ViewBuilder var options: () -> Options
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 0) {
            item(.home)
            item(.projects)
            Button(action: openAssistant) {
                HubAssistantMark(busy: opening)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HubTilePress())
            .contextMenu { options() }
            .accessibilityLabel("Talk to \(assistant)")
            .accessibilityHint("Opens your conversation. Touch and hold for voice, camera and a new chat.")
            .accessibilityIdentifier("hub.tab.assistant")
            item(.apps)
            item(.brain)
        }
        .padding(5)
        .hubGlass(Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(
            // Content fades out under the bar instead of running into it.
            LinearGradient(colors: [Color(uiColor: HubWorkspacePalette.background).opacity(0),
                                    Color(uiColor: HubWorkspacePalette.background).opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }

    private func item(_ value: HubTab) -> some View {
        let selected = tab == value
        return Button {
            guard tab != value else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { tab = value }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: value.icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
                Text(value.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background {
                if selected {
                    Capsule().fill(HubWorkspacePalette.border.opacity(0.13)).matchedGeometryEffect(id: "tab", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.tab.\(value.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The assistant's mark: a small glass bead that holds the app's muted hues.
struct HubAssistantMark: View {
    var busy = false
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [Color(red: 0.80, green: 0.55, blue: 0.42), Color(red: 0.62, green: 0.38, blue: 0.62),
                                                   Color(red: 0.42, green: 0.35, blue: 0.80), Color(red: 0.24, green: 0.48, blue: 0.80),
                                                   Color(red: 0.26, green: 0.62, blue: 0.62), Color(red: 0.80, green: 0.55, blue: 0.42)],
                                          center: .center))
            Circle().fill(RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0.12), .clear],
                                         center: UnitPoint(x: 0.34, y: 0.26), startRadius: 0, endRadius: size * 0.55))
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.8)
            if busy { ProgressView().tint(.white) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
