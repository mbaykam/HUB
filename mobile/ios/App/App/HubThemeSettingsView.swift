import SwiftUI
import UIKit
import HubNative

/// Theme: everything about how HUB looks, changed in one place and shown live.
/// The light at the bottom of this page is the preview of the glow.
@MainActor
struct HubThemeSettingsView: View {
    let api: HubConversationAPI?
    let changed: (HubChatPreferences) -> Void
    @ObservedObject private var store = HubThemeStore.shared
    @State private var preferences: HubChatPreferences?
    @State private var busy = false
    @State private var error: String?

    private var choice: HubThemeChoice { store.choice }

    var body: some View {
        HubForm {
            Section { preview } footer: { Text("Changes show at once and are kept on this iPhone.").foregroundStyle(.secondary) }
            colour
            glow
            Section("Background") {
                Picker("Background", selection: binding(\.background)) {
                    Text("Black").tag(HubThemeChoice.Background.black)
                    Text("Dark grey").tag(HubThemeChoice.Background.grey)
                }
                .pickerStyle(.segmented)
            }
            chats
            Section("Font") {
                Picker("Font", selection: binding(\.font)) {
                    Text("Default").tag(HubThemeChoice.FontStyle.standard)
                    Text("Rounded").tag(HubThemeChoice.FontStyle.rounded)
                    Text("Serif").tag(HubThemeChoice.FontStyle.serif)
                }
                .pickerStyle(.segmented)
            }
            if let error { Section { Text(error).font(.footnote).foregroundStyle(.secondary) } }
            Section {
                Button("Back to the original look", role: .destructive) { store.reset() }
                    .disabled(choice == HubThemeChoice())
                    .accessibilityIdentifier("hub.theme.reset")
            }
        }
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func binding<Value>(_ path: WritableKeyPath<HubThemeChoice, Value>) -> Binding<Value> {
        Binding(get: { store.choice[keyPath: path] }, set: { value in store.update { $0[keyPath: path] = value } })
    }

    // MARK: - Colour

    private var colour: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                ForEach(HubThemeChoice.Accent.allCases.filter { $0 != .custom }, id: \.self) { accent in
                    dot(HubThemeChoice.hex(accent, custom: choice.customAccent), on: choice.accent == accent, name: accent.rawValue) {
                        store.update { $0.accent = accent }
                    }
                }
            }
            .padding(.vertical, 6)
            ColorPicker("Your own colour", selection: Binding(get: { Color(uiColor: HubThemeSettings.rgb(choice.customAccent)) }, set: { color in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
                let hex = [r, g, b].reduce(UInt32(0)) { $0 << 8 | UInt32((max(0, min(1, $1)) * 255).rounded()) }
                store.update { $0.accent = .custom; $0.customAccent = hex }
            }), supportsOpacity: false)
        } header: { Text("Colour") } footer: { Text("The main button, the cursor and what matters most.").foregroundStyle(.secondary) }
    }

    // MARK: - Glow

    private var glow: some View {
        Section {
            Picker("Glow", selection: binding(\.glow)) {
                Text("Changing").tag(HubThemeChoice.Glow.changing)
                Text("One colour").tag(HubThemeChoice.Glow.single)
                Text("Off").tag(HubThemeChoice.Glow.off)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("hub.theme.glow")
            if choice.glow == .changing {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                    ForEach(HubThemeChoice.GlowColour.allCases, id: \.self) { colour in
                        let on = choice.glowColours.contains(colour)
                        dot(colour.hex, on: on, name: colour.rawValue) {
                            // One colour always stays.
                            if on, choice.glowColours.count == 1 { return }
                            store.update { value in
                                value.glowColours = HubThemeChoice.GlowColour.allCases.filter { $0 == colour ? !on : value.glowColours.contains($0) }
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            if choice.glow != .off {
                HStack(spacing: 12) {
                    Image(systemName: "sun.min").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(value: binding(\.glowStrength), in: 0.1...1).accessibilityLabel("Brightness of the glow")
                    Image(systemName: "sun.max").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Toggle("Moves", isOn: binding(\.glowMoves))
            }
        } header: { Text("Glow at the bottom") } footer: {
            if choice.glow == .changing { Text("It passes through the colours you leave on. It stands still in Low Power Mode.").foregroundStyle(.secondary) }
            else if choice.glow == .single { Text("It uses the colour chosen above.").foregroundStyle(.secondary) }
        }
    }

    // MARK: - Chats

    private var chats: some View {
        Section("Chats") {
            Picker("Your messages", selection: binding(\.bubble)) {
                Text("Grey").tag(HubThemeChoice.Bubble.grey)
                Text("In your colour").tag(HubThemeChoice.Bubble.accent)
            }
            if let preferences {
                Stepper("Text size · \(preferences.fontSize)", value: Binding(get: { preferences.fontSize }, set: { update(.fontSize($0)) }), in: 12...17)
                    .disabled(busy || !preferences.writable)
            }
        }
    }

    /// A small chat drawn with the current choices.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer(minLength: 40)
                Text("Can you plan my week?").foregroundStyle(HubChatPalette.userText).padding(.horizontal, 14).padding(.vertical, 10)
                    .background(HubChatPalette.userBubble, in: HubBubbleShape())
            }
            HubReplyBubble(source: "Sure. Monday is free in the morning.")
            HStack(spacing: 12) {
                Image(systemName: "plus").foregroundStyle(.secondary)
                Text("Message").foregroundStyle(HubWorkspacePalette.muted)
                Spacer()
                HubRoundFace(systemName: "waveform")
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(minHeight: 50)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .font(.subheadline)
        .padding(.vertical, 8)
        .hubThemeFont(choice.font)
        .id(choice)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
    }

    private func dot(_ hex: UInt32, on: Bool, name: String, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Circle().fill(Color(uiColor: HubThemeSettings.rgb(hex))).frame(width: 34, height: 34)
                .overlay { if on { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color(uiColor: HubThemeSettings.readable(on: HubThemeSettings.rgb(hex)))) } }
                .opacity(on ? 1 : 0.55)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.hub)
        .accessibilityLabel(name.capitalized)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do { let value = try await api.chatPreferences(); preferences = value; changed(value); error = nil }
        catch { if !Task.isCancelled { self.error = "The text size can change when HUB is connected." } }
    }

    private func update(_ change: HubChatPreferences.Change) {
        guard let api, !busy, let preferences, preferences.writable else { return }
        busy = true
        Task {
            defer { busy = false }
            do { let value = try await api.updateChatPreferences(change, from: preferences); self.preferences = value; changed(value); error = nil }
            catch { self.error = "Could not save this on HUB. Try again." }
        }
    }
}
