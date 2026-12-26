import SwiftUI
import HubNative

/// The mode of this chat, at the top: one tap lists all of the user's modes.
@MainActor
struct HubChatModeButton: View {
    let api: HubConversationAPI
    let picker: HubChatCharacterPicker
    /// The mode cannot change now; the list still opens.
    let locked: Bool
    /// It is locked because a reply is being written.
    let replying: Bool
    let choose: (HubMode) -> Void
    /// The modes were edited, so the list here is old.
    let reload: () -> Void
    @State private var editing = false

    var body: some View {
        let current = picker.current
        let warm = current?.unrestricted == true
        Menu {
            Picker("Mode", selection: Binding(get: { current?.id ?? "" }, set: { id in
                if let mode = picker.choices.first(where: { $0.id == id }) { choose(mode) }
            })) {
                ForEach(picker.choices) { Label($0.title, systemImage: $0.icon).tag($0.id) }
            }
            .pickerStyle(.inline)
            .disabled(locked)
            if replying { Text("You can switch when the reply is finished.") }
            Button { editing = true } label: { Label("Edit modes", systemImage: "slider.horizontal.3") }
        } label: {
            Image(systemName: current?.icon ?? "sparkles")
                .font(.body.weight(.semibold))
                .foregroundColor(warm ? HubTint.warm : nil)
                .frame(width: 40, height: 40)
                .hubGlass(Circle(), interactive: true, tint: warm ? HubTint.warm.opacity(0.2) : nil)
                .contentShape(HubTouchArea())
        }
        .accessibilityLabel("Mode: \(current?.title ?? "")")
        .accessibilityHint("Choose one of your modes for this chat.")
        .accessibilityIdentifier("hub.chat.mode")
        .hubPage(isPresented: $editing) { pushed in
            HubNavigation(pushed: pushed) {
                HubModesView(api: api)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { editing = false } } }
                    }
            }
        }
        .onChange(of: editing) { open in if !open { reload() } }
    }
}
