import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// The app's colours. It is dark only.
enum HubWorkspacePalette {
    static let background = UIColor { _ in HubThemeSettings.background }
    /// Solid surfaces that need one: cards in a chat, fields, chips.
    static let panel = Color(uiColor: HubThemeSettings.rgb(0x151517))
    static let tile = Color.white.opacity(0.05)
    /// The thin lines between things.
    static let line = Color(uiColor: HubThemeSettings.rgb(0x242426))
    /// The accent from the Theme page.
    static let accentUIColor = UIColor { _ in HubThemeSettings.accent }
    static let accent = Color(uiColor: accentUIColor)
    static let onAccent = Color(uiColor: UIColor { _ in HubThemeSettings.readable(on: HubThemeSettings.accent) })
    static let muted = Color(uiColor: HubThemeSettings.rgb(0x85858A))
    /// Symbols in rows and bars.
    static let icon = Color(uiColor: HubThemeSettings.rgb(0xBDBDC2))
    static let border = Color.white
}

/// System forms and lists without boxes: rows on the backdrop with thin lines
/// between them, like Home.
struct HubForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { Group(content: content).listRowBackground(Color.clear).listRowSeparatorTint(HubWorkspacePalette.line) }
            .hubGroupedBackground()
    }
}

struct HubList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        List { Group(content: content).listRowBackground(Color.clear).listRowSeparatorTint(HubWorkspacePalette.line) }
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
                .hubFadesAtTop()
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
                .buttonStyle(.hub)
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
            TextField(prompt, text: text, prompt: Text.hint(prompt))
                .submitLabel(.search)
                .disableAutocorrection(true)
                .hubSearchField(clearing: text)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(uiColor: HubWorkspacePalette.background))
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

    /// Only the system's own way, for a page that is also swiped sideways: a
    /// drag gesture of ours would keep the swipe from the pages.
    @ViewBuilder func hubScrollHidesKeyboard() -> some View {
        if #available(iOS 16.0, *) { scrollDismissesKeyboard(.immediately) } else { self }
    }
}

/// A button in a list or a form that is only words. The accent tells it from
/// the text around it.
struct HubActionButton: View {
    let title: LocalizedStringKey
    let action: @MainActor () -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ title: LocalizedStringKey, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button { action() } label: { Text(title).foregroundStyle(enabled ? HubWorkspacePalette.accent : HubWorkspacePalette.muted) }
    }
}

extension Text {
    /// What an empty field asks for. The system's own grey is too dark on black.
    static func hint(_ words: LocalizedStringKey) -> Text { Text(words).foregroundColor(HubWorkspacePalette.muted) }
}

extension View {
    /// Shows where to write: words while it is empty, a line below, and text
    /// that starts under its heading.
    func hubWritingArea(_ hint: LocalizedStringKey, empty: Bool, line: Bool = true) -> some View {
        overlay(alignment: .topLeading) {
            if empty { Text.hint(hint).padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .padding(.leading, -5)
        .overlay(alignment: .bottom) {
            if line { Rectangle().fill(HubWorkspacePalette.line).frame(height: 1).allowsHitTesting(false) }
        }
    }
}
