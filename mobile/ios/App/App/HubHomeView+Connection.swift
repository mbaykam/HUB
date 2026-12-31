import SwiftUI
import HubNative

// Whether HUB can be reached, and what a page is missing.
extension HubHomeView {
    /// For pages that load their own data: only the connection.
    var connectionRow: some View { connectionRow(for: nil) }

    /// `need` is what the page shows; it says so only when that did not load,
    /// after a few quiet tries.
    @ViewBuilder func connectionRow(for need: HubHomeData?) -> some View {
        switch model.connection {
        case .connected:
            if let need, model.missing.contains(need) { missingRow(need) }
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Connecting")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            .accessibilityIdentifier("hub.home.connecting")
        case .needsSetup, .signInRequired, .unavailable:
            let title = model.connection == .needsSetup ? "Connect to HUB"
                : model.connection == .signInRequired ? "Sign in to HUB" : "Reconnect"
            Button(action: connect) { Label(title, systemImage: "arrow.clockwise") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hub.home.connection")
        }
    }

    private func missingRow(_ need: HubHomeData) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(missingText(need)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: connect) { Text("Try again").fontWeight(.semibold).frame(minHeight: 44) }
        }
        .font(.subheadline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.home.missing")
    }

    /// An older copy that is still on the page is called that.
    private func missingText(_ need: HubHomeData) -> LocalizedStringKey {
        switch need {
        case .graph: return model.knowledge == nil ? "Your notes and their connections did not load." : "This is an older copy of your graph. The new one did not load."
        case .planner: return model.planner == nil ? "Your calendar and to-dos did not load." : "Your calendar and to-dos may be out of date. They did not load just now."
        case .chats: return model.conversations == nil ? "Your chats did not load." : "The newest chats are missing. The list did not load just now."
        }
    }
}
