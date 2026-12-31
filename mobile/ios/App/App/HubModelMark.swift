import SwiftUI
import HubNative

/// Says above a reply that another model wrote it, and why.
struct HubModelMark: View {
    let change: HubModelSwitch

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(HubTint.warm).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(change.to) answers this").fontWeight(.medium).foregroundStyle(Color.primary)
                Text(change.reason()).foregroundStyle(HubWorkspacePalette.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.chat.modelSwitch")
    }
}

extension HubLiveChatView {
    /// Shown for a turn that went on with the second model of its mode.
    @ViewBuilder func modelMark(_ entries: [HubChatActivity]?) -> some View {
        if let change = HubModelSwitch.last(in: entries ?? []) { HubModelMark(change: change) }
    }
}
