import SwiftUI
import HubNative

/// What the assistant does or did, as one quiet grey line without a box. A tap
/// opens the steps below it.
struct HubWorkLine<Details: View>: View {
    let words: String
    var running = false
    var failed = false
    var name = "hub.chat.work"
    @State var open = false
    @ViewBuilder let details: () -> Details

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                // Opened, the step of the moment is in the list already.
                HubWorkWords(words: running && open ? String(localized: "Working") : words, running: running, failed: failed, symbol: "chevron.right", turned: open)
            }
            .buttonStyle(.hub)
            .accessibilityLabel(running ? "Working: " + words : words)
            .accessibilityHint(open ? "Hides the steps." : "Shows the steps.")
            .accessibilityIdentifier(name)
            if open { details().transition(.opacity) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The words of such a line. They breathe slowly while the work goes on.
struct HubWorkWords: View {
    let words: String
    var running = false
    var failed = false
    var symbol: String?
    var turned = false
    @State private var faint = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 6) {
            Text(words).lineLimit(1).truncationMode(.tail)
            if let symbol {
                Image(systemName: symbol).font(.caption2.weight(.semibold)).rotationEffect(.degrees(turned ? 90 : 0))
            }
        }
        .font(.subheadline)
        .foregroundStyle(failed ? HubTint.warm : HubWorkspacePalette.muted)
        .opacity(faint ? 0.8 : 1)
        .frame(minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: running && !still) {
            // With a rest after every breath, instead of an animation without an end.
            while running, !still, !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.7)) { faint.toggle() }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            faint = false
        }
    }
}

extension HubMarkdownBlocks {
    /// Addresses the assistant wrote as plain words become links too. One that
    /// is written out in full reads as its site name, like a source.
    static func linking(_ part: AttributedString) -> AttributedString {
        let words = String(part.characters)
        var result = part
        for found in HubLinks.find(in: words).reversed() {
            let from = result.index(result.startIndex, offsetByCharacters: words.distance(from: words.startIndex, to: found.range.lowerBound))
            let to = result.index(from, offsetByCharacters: words.distance(from: found.range.lowerBound, to: found.range.upperBound))
            if found.full, let host = found.url.host {
                var site = AttributedString(host.replacingOccurrences(of: "www.", with: "") + " ↗")
                site.link = found.url
                site.foregroundColor = HubWorkspacePalette.accent
                result.replaceSubrange(from..<to, with: site)
            } else {
                result[from..<to].link = found.url
                result[from..<to].foregroundColor = HubWorkspacePalette.accent
            }
        }
        return result
    }
}

/// Plain words in a chat, with every address in them ready to tap.
struct HubLinkedText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(HubLinks.linked(text)).tint(HubWorkspacePalette.accent) }
}
