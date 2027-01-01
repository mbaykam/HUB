import SwiftUI
import UIKit

/// HUB's look: a black screen, white words, hairlines instead of boxes and one
/// colour for what matters most. A faint light rises from the bottom edge.
extension View {
    /// The dark, slightly see-through surface of a bar or a control that floats
    /// over something else; `tint` fills it with a colour.
    func hubGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        background {
            ZStack {
                shape.fill(Color(uiColor: HubThemeSettings.rgb(0x18181A, alpha: 0.86)))
                if let tint { shape.fill(tint) }
            }
        }
        .overlay(shape.stroke(Color.white.opacity(0.11), lineWidth: 0.8).allowsHitTesting(false))
    }

    /// A round control over a picture or the PC's screen.
    func hubGlassCircle() -> some View {
        hubGlass(Circle()).contentShape(HubTouchArea())
    }

    func hubGlassButton(prominent: Bool = false) -> some View { buttonStyle(HubCapsuleButtonStyle(prominent: prominent)) }

    /// Strikes through finished items (iOS 16+; earlier systems just dim them).
    @ViewBuilder func hubStrikethrough(_ active: Bool) -> some View {
        if #available(iOS 16.0, *) { strikethrough(active) } else { opacity(active ? 0.6 : 1) }
    }

    /// Ends a long modifier chain's nested type here. SwiftUI resolves such a
    /// type in one deep recursion on the main thread, which has only 1 MB on an
    /// iPhone; very long chains overflow it at launch.
    func erased() -> AnyView { AnyView(self) }

    /// The line under a row of a list starts below this, not below the letter
    /// in the icon before it.
    @ViewBuilder func hubLineStartsHere() -> some View {
        if #available(iOS 16.0, *) { alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } } else { self }
    }

    @ViewBuilder func hubLineEndsHere() -> some View {
        if #available(iOS 16.0, *) { alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] } } else { self }
    }

    /// The deep backdrop every HUB screen sits on.
    func hubBackdrop() -> some View {
        background(HubBackdrop().ignoresSafeArea())
    }
}

struct HubCapsuleButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent) }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(prominent ? HubWorkspacePalette.onAccent : Color.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .hubGlass(Capsule(), tint: prominent ? HubWorkspacePalette.accent : nil)
                .contentShape(Capsule())
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.18), value: configuration.isPressed)
        }
    }
}

/// The backdrop behind every screen, as chosen on the Theme page.
struct HubBackdrop: View {
    @ObservedObject private var theme = HubThemeStore.shared

    var body: some View {
        ZStack {
            Color(uiColor: HubWorkspacePalette.background)
            if let glow = theme.choice.look { HubUnderglow(glow: glow) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The user's theme

/// Everything the Theme page sets, kept on the phone.
struct HubThemeChoice: Codable, Hashable {
    enum Accent: String, Codable, CaseIterable { case lime, white, blue, teal, green, orange, pink, purple, red, custom }
    enum Background: String, Codable, CaseIterable { case black, grey }
    enum Glow: String, Codable, CaseIterable { case changing, single, off }
    enum Bubble: String, Codable, CaseIterable { case grey, accent }
    enum FontStyle: String, Codable, CaseIterable { case standard, rounded, serif }

    /// In the order the light passes through them.
    enum GlowColour: String, Codable, CaseIterable {
        case purple, blue, teal, green, orange, red

        var hex: UInt32 {
            switch self {
            case .purple: return 0x9646FF
            case .blue: return 0x284EEB
            case .teal: return 0x00C8BE
            case .green: return 0x32CD5F
            case .orange: return 0xFF7A14
            case .red: return 0xF52D37
            }
        }
    }

    var accent: Accent = .lime
    var customAccent: UInt32 = 0xD6F35C
    var background: Background = .black
    var glow: Glow = .changing
    var glowColours = GlowColour.allCases
    /// Half is the designed brightness.
    var glowStrength = 0.5
    var glowMoves = true
    var bubble: Bubble = .accent
    /// Grey was only the usual colour before there were bubbles on both sides;
    /// a theme kept since then does not say that it was chosen.
    var bubbleChosen = true
    var font: FontStyle = .standard

    init() {}
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self), usual = HubThemeChoice()
        accent = (try? v.decode(Accent.self, forKey: .accent)) ?? usual.accent
        customAccent = (try? v.decode(UInt32.self, forKey: .customAccent)) ?? usual.customAccent
        background = (try? v.decode(Background.self, forKey: .background)) ?? usual.background
        glow = (try? v.decode(Glow.self, forKey: .glow)) ?? usual.glow
        let colours = (try? v.decode([GlowColour].self, forKey: .glowColours)) ?? []
        glowColours = colours.isEmpty ? usual.glowColours : colours
        glowStrength = min(1, max(0.1, (try? v.decode(Double.self, forKey: .glowStrength)) ?? usual.glowStrength))
        glowMoves = (try? v.decode(Bool.self, forKey: .glowMoves)) ?? usual.glowMoves
        bubble = (try? v.decode(Bool.self, forKey: .bubbleChosen)) == true ? (try? v.decode(Bubble.self, forKey: .bubble)) ?? usual.bubble : usual.bubble
        font = (try? v.decode(FontStyle.self, forKey: .font)) ?? usual.font
    }

    static func hex(_ accent: Accent, custom: UInt32) -> UInt32 {
        switch accent {
        case .lime: return 0xD6F35C
        case .white: return 0xF2F2F4
        case .blue: return 0x6AAEFF
        case .teal: return 0x5ED6CC
        case .green: return 0x6EDBA4
        case .orange: return 0xFFB05C
        case .pink: return 0xFF94B8
        case .purple: return 0xC09CFF
        case .red: return 0xFF8585
        case .custom: return custom
        }
    }

    /// The light at the bottom of the screen; nil when it is off.
    var look: HubGlow? {
        guard glow != .off else { return nil }
        return HubGlow(colours: glow == .single ? [Self.hex(accent, custom: customAccent)] : glowColours.map(\.hex), strength: glowStrength * 2, moves: glowMoves)
    }
}

/// The current theme for colors resolved anywhere (also by dynamic UIColors).
enum HubThemeSettings {
    private static let key = "hub.theme.look"
    private(set) static var current: HubThemeChoice = {
        let kept = UserDefaults.standard
        if let data = kept.data(forKey: key), let value = try? JSONDecoder().decode(HubThemeChoice.self, from: data) { return value }
        // Colours chosen for the look before this one do not fit it; the font does.
        var value = HubThemeChoice()
        if let data = kept.data(forKey: "hub.theme.choice"), let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let font = (old["font"] as? String).flatMap(HubThemeChoice.FontStyle.init(rawValue:)) { value.font = font }
        return value
    }()

    static func set(_ value: HubThemeChoice) {
        current = value
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static var accent: UIColor { rgb(HubThemeChoice.hex(current.accent, custom: current.customAccent)) }
    static var background: UIColor { rgb(current.background == .black ? 0x000000 : 0x101012) }

    /// Near-black or white, whichever reads better on the colour.
    static func readable(on color: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.55 ? rgb(0x111600) : .white
    }

    /// A fresh tint so UIKit windows pick up a changed accent.
    static func windowTint() -> UIColor { UIColor { _ in accent } }
}

/// Publishes theme changes so screens redraw at once.
@MainActor
final class HubThemeStore: ObservableObject {
    static let shared = HubThemeStore()
    @Published private(set) var choice = HubThemeSettings.current

    func update(_ change: (inout HubThemeChoice) -> Void) {
        var value = choice
        change(&value)
        guard value != choice else { return }
        HubThemeSettings.set(value)
        choice = value
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows { window.tintColor = HubThemeSettings.windowTint() }
        }
    }

    func reset() { update { $0 = HubThemeChoice() } }
}

extension View {
    /// The chosen font style for the whole app (iOS 16.1+).
    @ViewBuilder func hubThemeFont(_ style: HubThemeChoice.FontStyle) -> some View {
        if #available(iOS 16.1, *) {
            fontDesign(style == .rounded ? .rounded : style == .serif ? .serif : .default)
        } else { self }
    }
}


// MARK: - Pages

/// Every page in HUB opens the same way: it slides in from the right with a
/// back button and an edge swipe back (iOS 16 and later). A page shown as a
/// sheet elsewhere still gets its own navigation bar.
struct HubNavigation<Content: View>: View {
    var pushed = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        if pushed {
            content()
        } else if #available(iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }.navigationViewStyle(.stack)
        }
    }
}

/// The navigation stack under Home and every chat; its own bar stays hidden.
struct HubNavigationRoot<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content().toolbar(.hidden, for: .navigationBar) }
        } else {
            content()
        }
    }
}

private struct HubItemPage<Item: Identifiable, Page: View>: ViewModifier {
    @Binding var item: Item?
    let page: (Item, Bool) -> Page
    /// Kept while the page slides away after `item` is cleared.
    @State private var shown: Item?

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .navigationDestination(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } })) {
                    if let value = item ?? shown { page(value, true) }
                }
                .onAppear { if item != nil { shown = item } }
                .onChange(of: item?.id) { _ in if let item { shown = item } }
        } else {
            content.sheet(item: $item) { page($0, false) }
        }
    }
}

extension View {
    /// Opens `page` as a page that slides in from the right. `pushed` tells the
    /// page whether it is inside the navigation stack (so it needs no bar or
    /// Done button of its own).
    @ViewBuilder
    func hubPage<Page: View>(isPresented: Binding<Bool>, @ViewBuilder page: @escaping (_ pushed: Bool) -> Page) -> some View {
        if #available(iOS 16.0, *) {
            navigationDestination(isPresented: isPresented) { page(true) }
        } else {
            sheet(isPresented: isPresented) { page(false) }
        }
    }

    func hubPage<Item: Identifiable, Page: View>(item: Binding<Item?>, @ViewBuilder page: @escaping (_ item: Item, _ pushed: Bool) -> Page) -> some View {
        modifier(HubItemPage(item: item, page: page))
    }
}