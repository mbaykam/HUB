import SwiftUI

/// HUB's four places. The assistant sits in the middle of the bar.
enum HubTab: String, CaseIterable, Hashable {
    case home, pc, data, brain

    var title: LocalizedStringKey {
        switch self {
        case .home: return "Home"
        case .pc: return "PC"
        case .data: return "Data"
        case .brain: return "Brain"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .pc: return "display"
        case .data: return "square.stack.3d.up"
        case .brain: return "brain"
        }
    }
}

/// The bar at the bottom: a tap on the assistant opens a quick chat;
/// holding it and swiping up brings projects and earlier chats.
struct HubTabBar: View {
    @Binding var tab: HubTab
    let assistant: String
    let opening: Bool
    let motion: HubDrawerMotion
    let openAssistant: () -> Void
    let liftDrawer: () -> Void
    let openDrawer: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            item(.home)
            item(.pc)
            HubAssistantButton(name: assistant, opening: opening, motion: motion, open: openAssistant, liftDrawer: liftDrawer, openDrawer: openDrawer)
            item(.data)
            item(.brain)
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    private func item(_ value: HubTab) -> some View {
        let selected = tab == value
        return Button {
            guard tab != value else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            tab = value
        } label: {
            VStack(spacing: 3) {
                Image(systemName: value.icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
                Text(value.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : HubWorkspacePalette.muted)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityIdentifier("hub.tab.\(value.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The assistant's mark: the one button in colour.
struct HubAssistantMark: View {
    var busy = false
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            Circle().fill(HubWorkspacePalette.accent)
            if busy { ProgressView().tint(HubWorkspacePalette.onAccent) }
            else { Image(systemName: "waveform").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(HubWorkspacePalette.onAccent) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
