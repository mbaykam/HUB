import SwiftUI
import UIKit
import HubNative

/// Things made in a project, side by side. A tap opens one.
@MainActor
struct HubMadeStrip: View {
    let api: HubConversationAPI
    let projectID: String
    let made: [HubProjectWork.Made]
    @State private var opened: HubProjectWork.Made?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(made.prefix(12)) { item in
                    Button { opened = item } label: { card(item) }
                        .buttonStyle(HubTilePress())
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("hub.made.\(item.id)")
                }
            }
            // Starts below the heading and runs on to the edge of the screen.
            .padding(.horizontal, 16)
        }
        .padding(.trailing, -16)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $opened) { HubMadePage(api: api, projectID: projectID, item: $0) }
    }

    private func card(_ item: HubProjectWork.Made) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HubMadeThumb(api: api, projectID: projectID, item: item).frame(width: 150, height: 96)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(HubMadeWords.detail(item)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(width: 150, alignment: .leading)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

enum HubMadeWords {
    static func detail(_ item: HubProjectWork.Made) -> String {
        let kind: String
        switch item.kind {
        case .app: kind = String(localized: "App")
        case .model: kind = String(localized: "3D model")
        case .file: kind = item.isPicture ? String(localized: "Picture") : String(localized: "File")
        }
        return item.at > 0 ? "\(kind) · \(HubThreadWords.time(item.at))" : kind
    }
}

/// The model or picture itself, or a sign for what it is.
@MainActor
struct HubMadeThumb: View {
    let api: HubConversationAPI
    let projectID: String
    let item: HubProjectWork.Made
    @State private var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()

    private var tint: Color {
        switch item.kind {
        case .app: return item.color.flatMap { Color(hex: $0) } ?? HubTint.blue
        case .model: return HubTint.teal
        case .file: return HubTint.lilac
        }
    }

    var body: some View {
        ZStack {
            tint.opacity(0.14)
            if let image {
                if item.kind == .model { Image(uiImage: image).resizable().scaledToFit().padding(6) }
                else { Image(uiImage: image).resizable().scaledToFill() }
            } else if item.kind == .app, let letter = item.icon, !letter.isEmpty {
                Text(letter).font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(tint)
            } else {
                Image(systemName: item.kind == .model ? "cube.transparent" : item.isPicture ? "photo" : item.kind == .app ? "square.grid.2x2" : "doc.text")
                    .font(.system(size: 28)).foregroundStyle(tint.opacity(0.9))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .task(id: "\(item.id)/\(item.at)") { await load() }
    }

    private func load() async {
        let key = "\(projectID)/\(item.id)/\(item.at)" as NSString
        if let kept = Self.cache.object(forKey: key) { image = kept; return }
        var loaded: UIImage?
        if item.kind == .model, let version = item.version, version > 0,
           let data = try? await api.buildFile(item.id, name: "thumb.png", version: version), let drawn = UIImage(data: data) {
            loaded = await Task.detached(priority: .utility) { HubBuildThumb.onDark(drawn) }.value
        } else if item.isPicture, let path = item.path, (item.bytes ?? .max) <= 6_000_000,
                  let data = try? await api.channelFile(projectID, path: path).content {
            loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let full = UIImage(data: data), full.size.width > 0, full.size.height > 0 else { return nil }
                let scale = min(1, 480 / min(full.size.width, full.size.height))
                return full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale))
            }.value
        }
        guard let loaded, !Task.isCancelled else { return }
        Self.cache.setObject(loaded, forKey: key)
        image = loaded
    }
}

/// Opens an app, a 3D model or a file of a project.
@MainActor
struct HubMadePage: View {
    let api: HubConversationAPI
    let projectID: String
    let item: HubProjectWork.Made
    @State private var app: HubAppRun?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch item.kind {
        case .model: HubBuildView(api: api, id: item.id, title: item.title)
        case .file:
            HubNavigation {
                HubChannelFilePage(api: api, channelID: projectID,
                                   file: HubChannelFile(path: item.path ?? item.title, name: item.title, bytes: item.bytes ?? 0, modifiedAt: item.at, channelId: projectID))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            }
        case .app:
            if let app { HubAppRunner(run: app) } else {
                HubNavigation {
                    Group {
                        if failed {
                            VStack(spacing: 12) {
                                Text("This app could not be opened.").foregroundStyle(.secondary)
                                HubActionButton("Try again") { Task { await run() } }.frame(minHeight: 44)
                            }
                        } else { ProgressView().accessibilityLabel("Opening \(item.title)") }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .hubBackdrop()
                    .navigationTitle(item.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
                }
                .task { await run() }
            }
        }
    }

    private func run() async {
        failed = false
        do {
            guard let saved = try await api.apps().apps.first(where: { $0.id == item.id }) else { throw URLError(.fileDoesNotExist) }
            app = HubAppRun(title: saved.title, html: try await api.appHTML(saved))
        } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Everything made in the project, or everything found for it.
@MainActor
struct HubProjectAllPage: View {
    enum Kind { case made, found }
    let api: HubConversationAPI
    let projectID: String
    let kind: Kind
    @ObservedObject private var model = HubProjectWorkModel.shared
    @State private var opened: HubProjectWork.Made?

    var body: some View {
        HubList {
            if kind == .made {
                ForEach(model.work[projectID]?.made ?? []) { item in
                    Button { opened = item } label: {
                        HStack(spacing: 12) {
                            HubMadeThumb(api: api, projectID: projectID, item: item).frame(width: 56, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).lineLimit(1).truncationMode(.middle)
                                Text(HubMadeWords.detail(item)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.hub)
                }
            } else {
                ForEach(model.work[projectID]?.found ?? []) { HubFoundRow(found: $0) }
            }
        }
        .navigationTitle(kind == .made ? "Made here" : "Found online")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load(api, projectID) }
        .sheet(item: $opened) { HubMadePage(api: api, projectID: projectID, item: $0) }
    }
}

/// A page the assistant read or put on a card.
struct HubFoundRow: View {
    let found: HubProjectWork.Found
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(found.url) } label: {
            HStack(spacing: 12) {
                AsyncImage(url: found.image) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else {
                        Text(String(found.site.prefix(1)).uppercased()).font(.subheadline.weight(.bold)).foregroundStyle(HubWorkspacePalette.accent)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(HubWorkspacePalette.accent.opacity(0.14))
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(found.title).lineLimit(1)
                    Text([found.price, found.site].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                .hubLineStartsHere()
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }
}
