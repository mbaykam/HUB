import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

enum HubWorkspacePalette {
    /// A plain modern charcoal in dark mode, a cool off-white in light mode.
    static let background = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        return HubThemeSettings.background(dark: dark, base: dark ? 0x07080F : 0xF2F3F8)
    }
    /// Solid surfaces: list rows, sheets, chips.
    static let panel = Color(uiColor: dynamic(light: 0xFFFFFF, dark: 0x16181D))
    /// Glass tiles on the main tabs: the soft light behind shows through.
    static let tile = Color(uiColor: dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.72, darkAlpha: 0.07))
    /// Home cards: one step lighter than the background.
    static let card = Color(uiColor: dynamic(light: 0xFFFFFF, dark: 0x14161B, lightAlpha: 0.9, darkAlpha: 0.96))
    /// The accent from the Theme page (indigo unless the user picked another).
    static let accentUIColor = UIColor { traits in HubThemeSettings.accent(dark: traits.userInterfaceStyle == .dark) }
    static let accent = Color(uiColor: accentUIColor)
    static let onAccent = Color(uiColor: UIColor { traits in HubThemeSettings.onAccent(dark: traits.userInterfaceStyle == .dark) })
    static let muted = Color(uiColor: dynamic(light: 0x5A6275, dark: 0x8D94A7))
    static let border = Color(uiColor: dynamic(light: 0x172233, dark: 0xFFFFFF))

    private static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        }
    }
}

/// System forms and lists drawn in the HUB workspace colors, so settings and
/// editors match Home instead of the neutral system gray.
struct HubForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { Group(content: content).listRowBackground(HubWorkspacePalette.panel) }
            .hubGroupedBackground()
    }
}

struct HubList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        List { Group(content: content).listRowBackground(HubWorkspacePalette.panel) }
            .hubGroupedBackground()
    }
}

/// "needs-approval" from HUB reads as "Needs approval".
func hubTaskStatusLabel(_ status: String) -> String {
    let words = status.replacingOccurrences(of: "-", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
}

/// A small status color: working, waiting on the owner, failed, finished.
func hubTaskStatusColor(_ status: String) -> Color {
    switch status {
    case "working", "running", "checking": return HubWorkspacePalette.accent
    case "needs-approval", "waiting-credit", "blocked": return HubTint.warm
    case "failed", "error": return .red
    case "completed", "done": return .green
    default: return HubWorkspacePalette.muted
    }
}

/// A form field with its name shown above the value, so a filled field
/// still says what it is.
struct HubLabeledField<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            content()
        }
    }
}

extension View {
    @ViewBuilder func hubGroupedBackground() -> some View {
        if #available(iOS 16.0, *) {
            scrollContentBackground(.hidden)
                .hubBackdrop()
        } else {
            self
        }
    }

    /// The app's one search field: quiet, filled, with a cross to clear it.
    /// The system bordered style turns pure black in the dark workspace.
    func hubSearchField(clearing text: Binding<String>? = nil) -> some View {
        let filled = text?.wrappedValue.isEmpty == false
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            textFieldStyle(.plain)
            if let text, filled {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, filled ? 0 : 14)
        .frame(minHeight: 44)
        .background(HubWorkspacePalette.border.opacity(0.08), in: Capsule())
    }

    /// The same field above a list, where it stays while the list scrolls.
    func hubSearchBar(_ prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            TextField(prompt, text: text)
                .submitLabel(.search)
                .disableAutocorrection(true)
                .hubSearchField(clearing: text)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(uiColor: HubWorkspacePalette.background).opacity(0.94))
        }
    }
}

extension View {
    /// The composer is a UIKit text view outside the scroll view, which the
    /// system's scroll dismissal does not always reach, so a drag on the page
    /// also clears its focus directly.
    @ViewBuilder func hubDismissesKeyboardOnScroll(_ hide: @escaping () -> Void) -> some View {
        let drag = DragGesture(minimumDistance: 12).onChanged { value in
            if abs(value.translation.height) > abs(value.translation.width) { hide() }
        }
        if #available(iOS 16.0, *) {
            scrollDismissesKeyboard(.immediately).simultaneousGesture(drag)
        } else {
            simultaneousGesture(drag)
        }
    }
}

