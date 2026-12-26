import SwiftUI
import UIKit

/// Colours that say something: good, bad, needs a look. The named hues are
/// for tiles the assistant makes and for telling projects apart.
enum HubTint {
    private static func color(_ hex: UInt32) -> Color { Color(uiColor: HubThemeSettings.rgb(hex)) }
    static let warm = color(0xFFB454)
    static let lilac = color(0xC09CFF)
    static let blue = color(0x7FB2FF)
    static let teal = color(0x5ED6CC)
    static let up = color(0xD6F35C)
    static let down = color(0xFF6B60)
}

/// The thin line between two things.
struct HubHairline: View {
    var body: some View { Rectangle().fill(HubWorkspacePalette.line).frame(height: 1).accessibilityHidden(true) }
}

extension View {
    /// A tile: no box, only a thin line above it.
    func hubTile(padding: CGFloat = 16) -> some View {
        self
            .padding(.vertical, padding)
            .overlay(alignment: .top) { HubHairline() }
            .contentShape(Rectangle())
    }

    /// A field or a card that needs an edge of its own.
    func hubField(padding: CGFloat = 14) -> some View {
        self.padding(padding).background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// A panel that comes up from a tile: half the screen, or all of it.
    @ViewBuilder func hubPanelSize() -> some View {
        if #available(iOS 16.0, *) {
            presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        } else { self }
    }
}

/// Keeps the clock readable while a tab scrolls under it: the background's own
/// colour, fading out just below the status bar.
struct HubStatusBarShade: View {
    var body: some View {
        let base = Color(uiColor: HubWorkspacePalette.background)
        Color.clear.frame(height: 6)
            .background(LinearGradient(colors: [base.opacity(0.8), base.opacity(0.5), base.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A tile gives a little under the finger.
struct HubTilePress: ButtonStyle {
    /// When the finger came down on a tile.
    @MainActor private static var down: Date?

    /// A hold asks for the options. It never opens the tile as well, also when
    /// the options did not come.
    @MainActor static func tapped(_ action: () -> Void) {
        let held = down.map { Date().timeIntervalSince($0) > 0.8 } ?? false
        down = nil
        if !held { action() }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed in
                if pressed { Self.down = Date(); return }
                // The tap comes right after the finger leaves; later it no longer counts.
                let mark = Self.down
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    if Self.down == mark { Self.down = nil }
                }
            }
    }
}

/// What a finger may hit: all of the button, and at least 44 by 44 points.
struct HubTouchArea: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2)))
    }
}

/// HUB's own plain button. The system's plain style only reacts to what is
/// drawn, so a tap next to the symbol went to whatever lay behind it. This one
/// takes the whole area and shows at once that it was touched.
struct HubPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .contentShape(HubTouchArea())
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.5 : 1)
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.18), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == HubPress {
    static var hub: HubPress { HubPress() }
}

/// "Delete" or "Remove" in a press-and-hold menu: words and icon in one red.
struct HubDeleteAction: View {
    let title: LocalizedStringKey
    var icon = "trash"
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) { Label(title, systemImage: icon) }.tint(.red)
    }
}

/// The small line at the top of a tile that says what it is.
struct HubTileLabel: View {
    let title: LocalizedStringKey
    var icon: String?

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
            Text(title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// The title at the top of a main tab, with its actions on the right.
struct HubTabTitle<Trailing: View>: View {
    let title: Text
    var subtitle: Text?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.largeTitle.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                if let subtitle { subtitle.font(.body).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.top, 8)
    }
}

/// A plain symbol button's face, 44 points to the touch.
struct HubRoundIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName).font(.body.weight(.semibold))
            // The circle keeps its size, so its symbol may not outgrow it.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
