import SwiftUI
import UIKit

/// The quiet colours of the main tabs: one soft hue per kind of thing.
enum HubTint {
    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { HubThemeSettings.rgb($0.userInterfaceStyle == .dark ? dark : light) })
    }
    static let warm = color(0xA85A2E, 0xFFD3B0)
    static let lilac = color(0x6B4FC4, 0xCBB2FF)
    static let blue = color(0x2F62B8, 0xA9C8FF)
    static let teal = color(0x13757F, 0x9FE3E0)
    static let up = color(0x1B7F50, 0xA9F5D3)
    static let down = color(0xB53F2A, 0xFFB3A0)
}

/// The soft light behind the main tabs. It drifts very slowly and changes hue
/// with the tab; it stands still with Reduce Motion or while covered.
struct HubAurora: View {
    let tab: HubTab
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var drift = false

    private struct Spot { let x, y, radius, strength, dx, dy: CGFloat }
    private static let spots = [
        Spot(x: 0.14, y: 0.12, radius: 330, strength: 0.30, dx: 34, dy: 22),
        Spot(x: 0.86, y: 0.30, radius: 290, strength: 0.24, dx: -30, dy: 34),
        Spot(x: 0.10, y: 0.58, radius: 270, strength: 0.16, dx: 26, dy: -36),
        Spot(x: 0.90, y: 0.80, radius: 250, strength: 0.12, dx: -28, dy: -22),
    ]

    private var hues: [Color] {
        let violet = Color(red: 0.38, green: 0.29, blue: 0.73), blue = Color(red: 0.19, green: 0.35, blue: 0.73)
        let teal = Color(red: 0.11, green: 0.50, blue: 0.56), copper = Color(red: 0.70, green: 0.42, blue: 0.29)
        switch tab {
        case .home: return [violet, blue, teal, copper]
        case .notes: return [blue, teal, violet, violet]
        case .apps: return [copper, violet, blue, teal]
        case .brain: return [violet, teal, blue, violet]
        }
    }

    private var moves: Bool {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests wait for the screen to settle.
        if ProcessInfo.processInfo.arguments.contains("--hub-native-home-fixture") { return false }
        #endif
        return moving && !reduceMotion
    }

    var body: some View {
        let hues = hues, strength: CGFloat = scheme == .dark ? 1 : 0.55
        GeometryReader { geometry in
            ZStack {
                ForEach(Self.spots.indices, id: \.self) { index in
                    let spot = Self.spots[index]
                    RadialGradient(colors: [hues[index].opacity(Double(spot.strength * strength)), hues[index].opacity(0)],
                                   center: .center, startRadius: 0, endRadius: spot.radius)
                        .frame(width: spot.radius * 2, height: spot.radius * 2)
                        .offset(x: drift ? spot.dx : -spot.dx, y: drift ? spot.dy : -spot.dy)
                        .position(x: geometry.size.width * spot.x, y: geometry.size.height * spot.y)
                }
            }
        }
        .animation(moves ? .easeInOut(duration: 18).repeatForever(autoreverses: true) : .easeOut(duration: 0.6), value: drift)
        .animation(.easeInOut(duration: 0.7), value: tab)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { drift = moves }
        .onChange(of: moves) { drift = $0 }
    }
}

extension View {
    /// Clear glass for a tile: the light behind shows through, with a hairline
    /// edge lit from above. It is drawn, not blurred, so scrolling stays smooth.
    func hubTile(_ tint: Color = .clear, padding: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: HubTheme.tileRadius, style: .continuous)
        return self
            .padding(padding)
            .background(shape.fill(tint.opacity(0.07)))
            .background(shape.fill(HubWorkspacePalette.tile))
            .overlay(shape.strokeBorder(LinearGradient(colors: [HubWorkspacePalette.border.opacity(0.2), HubWorkspacePalette.border.opacity(0.05)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
            .contentShape(shape)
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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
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
    let icon: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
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

/// A round glass button's face, 44 points to the touch.
struct HubRoundIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName).font(.body.weight(.semibold))
            // The circle keeps its size, so its symbol may not outgrow it.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: 44, height: 44)
            .hubGlassCircle()
            .contentShape(Circle())
    }
}
