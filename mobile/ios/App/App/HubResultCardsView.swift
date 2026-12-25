import SwiftUI
import HubNative

/// Things the assistant found, to swipe through: picture, name, shop and price.
struct HubResultCardsView: View {
    let cards: [HubResultCard]
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 208

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(cards) { HubResultCardView(card: $0).frame(width: min(width, 290)) }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 16)
        }
        // To the edges of the screen, past the margins of the chat.
        .padding(.horizontal, -16)
        .accessibilityIdentifier("hub.chat.results")
    }
}

private struct HubResultCardView: View {
    let card: HubResultCard
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(card.url) } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let image = card.image { picture(image) }
                VStack(alignment: .leading, spacing: 4) {
                    if card.image == nil, let tag = card.tag { label(tag) }
                    Text(card.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(card.seller ?? card.site).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    if let note = card.note {
                        Text(note).font(.footnote).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                    }
                    if let price = card.price {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(price).font(.body.weight(.semibold))
                            if let before = card.before {
                                Text(before).font(.footnote).strikethrough().foregroundStyle(.secondary).accessibilityLabel("Before \(before)")
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2)
                    }
                    HStack(spacing: 5) {
                        Text(card.price == nil ? "Open page" : "Open shop")
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(HubWorkspacePalette.accent)
                    .padding(.top, 6)
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(HubTilePress())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
        .contextMenu {
            Button { UIPasteboard.general.url = card.url } label: { Label("Copy link", systemImage: "link") }
        }
    }

    private func picture(_ url: URL) -> some View {
        // Product pictures mostly come on white, so they stand on white here too.
        Color.white
            .frame(height: 150)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit().padding(6) }
                    else if phase.error != nil { Image(systemName: "photo").font(.title2).foregroundStyle(Color.gray) }
                    else { ProgressView().tint(.gray) }
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) { if let tag = card.tag { label(tag).padding(8) } }
            .accessibilityHidden(true)
    }

    private func label(_ tag: String) -> some View {
        Text(tag).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.black.opacity(0.72), in: Capsule())
    }
}
