import SwiftUI

/// Connects this iPhone to the program on the PC that shows Windows' own
/// screens: the code from here is typed into the window there.
@MainActor
struct HubPermissionConnectView: View {
    @ObservedObject var screens: HubPermissionScreens
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Text("Type this code on the PC").font(.title2.weight(.semibold))
            Group {
                if let code = screens.code {
                    Text(verbatim: code).font(.system(.title, design: .monospaced).weight(.semibold)).minimumScaleFactor(0.5).lineLimit(1)
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                        .accessibilityIdentifier("hub.permission.code")
                } else { ProgressView() }
            }
            .frame(minHeight: 48)
            Text("Type it into the black window that is waiting there. It proves that the PC is talking to this iPhone and to nothing else.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { screens.confirm(); dismiss() } label: { Text("The PC says it is right").font(.headline).frame(maxWidth: .infinity, minHeight: 50) }
                .buttonStyle(.hub)
                .foregroundStyle(HubWorkspacePalette.onAccent)
                .hubGlass(Capsule(), tint: HubWorkspacePalette.accent)
                .disabled(screens.code == nil)
                .accessibilityIdentifier("hub.permission.confirm")
            Button("Not now") { dismiss() }.frame(minHeight: 44)
        }
        .padding(24)
        .onAppear { screens.connect() }
        .onDisappear { screens.cancel() }
    }
}
