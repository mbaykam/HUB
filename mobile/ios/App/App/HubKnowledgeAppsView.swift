import SwiftUI
import HubNative

/// Every web app Knowledge has saved (any HTML file, from any note), as a
/// launcher. New ones appear here as soon as Knowledge AI saves them.
enum HubKnowledgeApps {
    static func apps(in assets: [HubKnowledgeAsset]) -> [HubKnowledgeAsset] {
        assets.filter { HubKnowledgeFilePreview.isHTML(name: $0.name, mediaType: $0.mediaType) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// "snake_game (0531b1c5).html" reads as "Snake game".
    static func title(_ asset: HubKnowledgeAsset) -> String {
        var name = (asset.name as NSString).deletingPathExtension
        name = name.replacingOccurrences(of: #"\s*\([0-9a-f]{6,64}\)$"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard let first = name.first else { return asset.name }
        return first.uppercased() + name.dropFirst()
    }

    static func icon(_ asset: HubKnowledgeAsset) -> String {
        let name = asset.name.lowercased()
        let table: [(String, String)] = [("snake", "gamecontroller.fill"), ("game", "gamecontroller.fill"), ("tetris", "gamecontroller.fill"),
                                         ("calc", "function"), ("chart", "chart.bar.fill"), ("graph", "chart.xyaxis.line"),
                                         ("timer", "timer"), ("clock", "clock.fill"), ("todo", "checklist"), ("note", "note.text"),
                                         ("map", "map.fill"), ("music", "music.note"), ("draw", "paintbrush.pointed.fill"),
                                         ("quiz", "questionmark.circle.fill"), ("weather", "cloud.sun.fill")]
        return table.first { name.contains($0.0) }?.1 ?? "app.fill"
    }

    static func tint(_ asset: HubKnowledgeAsset) -> Color {
        Color(hue: HubBrainSimulation.unit(asset.id), saturation: 0.55, brightness: 0.9)
    }
}

/// A rounded, softly lit app icon.
struct HubKnowledgeAppIcon: View {
    let asset: HubKnowledgeAsset
    var size: CGFloat = 52

    var body: some View {
        let tint = HubKnowledgeApps.tint(asset)
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
            .overlay(Image(systemName: HubKnowledgeApps.icon(asset))
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white))
            .frame(width: size, height: size)
            .shadow(color: tint.opacity(0.35), radius: 8, y: 3)
            .accessibilityHidden(true)
    }
}

// MARK: - Apps page

/// An app opened from the Apps page, running in the sealed web view.
struct HubAppRun: Identifiable {
    let id = UUID()
    let title: String
    let html: String
    /// Already wrapped by HUB in its sealed frame (Knowledge apps).
    var contained = false
}

extension HubConversationAPI {
    /// A Knowledge app ready to run, in HUB's sealed frame.
    func runnableKnowledgeApp(_ asset: HubKnowledgeAsset) async throws -> HubAppRun {
        HubAppRun(title: HubKnowledgeApps.title(asset), html: try await knowledgeAppDocument(asset), contained: true)
    }
}

struct HubAppRunner: View {
    let run: HubAppRun
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            HubContainedDocumentView(document: run.contained ? run.html : HubContainedDocumentView.normalized(run.html))
                .ignoresSafeArea(edges: .bottom)
                .background(Color(uiColor: HubWorkspacePalette.background).ignoresSafeArea())
                .navigationTitle(run.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
    }
}

/// A rounded app icon in the app's own color.
struct HubAppTile: View {
    let app: HubApp
    var size: CGFloat = 64

    var body: some View {
        let tint = Color(hex: app.color) ?? HubWorkspacePalette.muted
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
            .overlay(Text(app.icon).font(.system(size: size * 0.44, weight: .heavy, design: .rounded)).foregroundStyle(.white))
            .frame(width: size, height: size)
            .shadow(color: tint.opacity(0.35), radius: 8, y: 3)
            .overlay(alignment: .topTrailing) {
                if !app.shares.isEmpty {
                    Image(systemName: "link").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 20, height: 20).background(Circle().fill(HubWorkspacePalette.accent))
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 1))
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Shared")
                }
            }
            .accessibilityHidden(app.shares.isEmpty)
    }
}

extension Color {
    /// "#54DEFF" as a color.
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

private struct HubShareLinkSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

extension HubHomeView {
    /// Apps, a part of Data. "New app" opens a chat with the request started.
    func appsPage(visible: Bool) -> some View {
        HubAppsView(api: connectedAPI == nil ? nil : chatAPI(), kept: chatAPI(), visible: visible,
                    signedOut: model.connection == .needsSetup || model.connection == .signInRequired,
                    webPage: attachments()?.server.origin.appendingPathComponent("apps"), connection: AnyView(connectionRow)) {
            newChat(draft: String(localized: "Build me an app that "))
        }
    }
}

/// Every app the assistant made, plus web files saved in Knowledge.
@MainActor
struct HubAppsView: View {
    /// Nil until HUB is connected; apps already shown stay on screen.
    let api: HubConversationAPI?
    /// Known before HUB answers: the apps shown last time come from it.
    let kept: HubConversationAPI?
    let visible: Bool
    let signedOut: Bool
    let webPage: URL?
    let connection: AnyView
    let build: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var snapshot: HubAppsSnapshot?
    @State private var knowledge: [HubKnowledgeAsset] = []
    @State private var failed = false
    @State private var busy: String?
    @State private var notice: String?
    @State private var running: HubAppRun?
    @State private var sharing: URL?
    @State private var renaming: HubApp?
    /// What was deleted last, while it can be undone here.
    @State private var deleted: Deleted?
    @State private var title = ""
    @State private var keyOpen = false
    @State private var key = ""

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 14, alignment: .top)]
    private static let durations: [(hours: Int, label: LocalizedStringKey)] = [(1, "1 hour"), (24, "1 day"), (168, "1 week"), (720, "30 days")]

    private enum Deleted { case app(HubApp), file(HubKnowledgeAsset) }
    private struct Load: Equatable { let api: ObjectIdentifier?; let visible: Bool }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                HubTabTitle(title: Text("Apps")) {
                    HStack(spacing: 8) {
                        Menu {
                            if let webPage { Button { openURL(webPage) } label: { Label("Open in browser", systemImage: "safari") } }
                            Button { key = ""; keyOpen = true } label: { Label("here.now account key", systemImage: "key") }
                        } label: { HubRoundIcon(systemName: "ellipsis") }
                            .accessibilityLabel("Apps options")
                        Button(action: build) { HubRoundIcon(systemName: "plus") }
                            .buttonStyle(.hub)
                            .accessibilityLabel("New app")
                            .accessibilityHint("Opens a chat where you say what to build.")
                            .accessibilityIdentifier("hub.apps.new")
                    }
                    .disabled(api == nil)
                }
                connection
                if let notice {
                    HStack {
                        Label(notice, systemImage: deleted == nil ? "info.circle" : "trash").font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let deleted {
                            Button("Undo") { Task { await undo(deleted) } }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                                .frame(minWidth: 44, minHeight: 44)
                                .buttonStyle(.hub)
                                .accessibilityIdentifier("hub.apps.undo")
                        }
                    }
                        .hubTile()
                        .transition(.opacity)
                }
                if let snapshot {
                    if snapshot.apps.isEmpty && knowledge.isEmpty { empty }
                    if !snapshot.apps.isEmpty {
                        section("Your apps") {
                            ForEach(snapshot.apps) { app in appTile(app) }
                        }
                    }
                    if !knowledge.isEmpty {
                        section("From Knowledge") {
                            ForEach(knowledge) { asset in knowledgeTile(asset) }
                        }
                    }
                } else if failed {
                    Button("Retry loading apps") { Task { await load() } }.hubGlassButton()
                } else if api != nil {
                    ProgressView().accessibilityLabel("Loading apps").frame(maxWidth: .infinity).padding(.vertical, 48)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .animation(.easeInOut(duration: 0.2), value: notice)
            .erased()
        }
        .refreshable { await load() }
        .task(id: Load(api: api.map { ObjectIdentifier($0) }, visible: visible)) {
            guard visible else { return }
            if snapshot == nil, !signedOut { snapshot = kept?.saved(.apps) }
            await load()
        }
        .onChange(of: visible) { shown in if !shown { notice = nil } }
        .onChange(of: notice) { words in if words == nil || !(words ?? "").hasPrefix(Self.gone) { deleted = nil } }
        .onChange(of: signedOut) { out in
            guard out else { return }
            snapshot = nil
            knowledge = []
            notice = nil
        }
        .fullScreenCover(item: $running) { HubAppRunner(run: $0) }
        .sheet(item: Binding(get: { sharing.map { IdentifiedURL(url: $0) } }, set: { sharing = $0?.url })) { HubShareLinkSheet(url: $0.url) }
        .alert("Rename app", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { app in
            TextField("Name", text: $title)
            Button("Rename") { Task { await change(app, .rename(title)) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("here.now account key", isPresented: $keyOpen) {
            SecureField("API key", text: $key)
            Button("Save") { Task { await change(nil, .accountKey(key.trimmingCharacters(in: .whitespacesAndNewlines))) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("With your key, shared links last as long as you choose and can be taken down early. The key stays on your HUB. Leave it empty to remove it.") }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No apps yet").font(.headline)
            Text("Ask for a tracker, a calculator or a game. It appears here, ready to open or share.")
                .font(.body).foregroundStyle(.secondary)
            Button("Build an app", action: build).hubGlassButton().disabled(api == nil).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubTile()
    }

    private struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 20, content: content)
        }
    }

    private func appTile(_ app: HubApp) -> some View {
        Button { Task { await run(app) } } label: {
            VStack(spacing: 8) {
                ZStack {
                    HubAppTile(app: app)
                    if busy == app.id { ProgressView().tint(.white) }
                }
                Text(app.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.hub)
        .disabled(busy != nil)
        .contextMenu {
            Button { Task { await run(app) } } label: { Label("Open", systemImage: "play.fill") }
            Menu {
                ForEach(Self.durations, id: \.hours) { duration in
                    Button(duration.label) { Task { await share(app, hours: duration.hours) } }
                }
            } label: { Label("Share link", systemImage: "square.and.arrow.up") }
            if let link = app.shares.last, let url = URL(string: link.url) {
                Button { UIPasteboard.general.url = url; notice = "Link copied." } label: { Label("Copy link", systemImage: "link") }
                Button(role: .destructive) { Task { await change(app, .unshare) } } label: { Label("Stop sharing", systemImage: "link.badge.plus") }
            }
            Button { title = app.title; renaming = app } label: { Label("Rename", systemImage: "pencil") }
            HubDeleteAction(title: "Delete") { Task { await delete(.app(app)) } }
        }
        .accessibilityLabel("Open \(app.title)")
        .accessibilityHint("Touch and hold to share, rename or delete.")
        .accessibilityIdentifier("hub.apps.app.\(app.id)")
    }

    private func knowledgeTile(_ asset: HubKnowledgeAsset) -> some View {
        Button { Task { await runFile(asset) } } label: {
            VStack(spacing: 8) {
                ZStack {
                    HubKnowledgeAppIcon(asset: asset, size: 64)
                    if busy == asset.id { ProgressView().tint(.white) }
                }
                Text(HubKnowledgeApps.title(asset)).font(.subheadline).lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.hub)
        .disabled(busy != nil)
        .contextMenu {
            Button { Task { await runFile(asset) } } label: { Label("Open", systemImage: "play.fill") }
            Button { UIPasteboard.general.string = HubKnowledgeApps.title(asset) } label: { Label("Copy name", systemImage: "doc.on.doc") }
            HubDeleteAction(title: "Delete") { Task { await delete(.file(asset)) } }
        }
        .accessibilityLabel("Open \(HubKnowledgeApps.title(asset))")
        .accessibilityHint("Touch and hold to delete.")
        .accessibilityIdentifier("hub.apps.file.\(HubKnowledgeApps.title(asset))")
    }

    private func load() async {
        guard let api else { return }
        failed = false
        do {
            async let apps = api.apps()
            async let files = api.knowledgeAssets()
            let latest = try await apps, saved = try? await files
            guard !Task.isCancelled else { return }
            snapshot = latest
            if let saved { knowledge = HubKnowledgeApps.apps(in: saved) }
        } catch { if !Task.isCancelled, snapshot == nil { failed = true } }
    }

    private static let gone = String(localized: "Deleted ")

    /// Both kinds of app wait 30 days on the PC, so a slip costs nothing.
    private func delete(_ item: Deleted) async {
        guard busy == nil, let api else { return }
        defer { busy = nil }
        do {
            switch item {
            case .app(let app):
                busy = app.id
                snapshot = try await api.change(app, .remove)
                notice = Self.gone + app.title
            case .file(let asset):
                busy = asset.id
                try await api.removeSavedFiles([asset.id])
                knowledge.removeAll { $0.id == asset.id }
                notice = Self.gone + HubKnowledgeApps.title(asset)
            }
            deleted = item
        } catch { deleted = nil; notice = String(localized: "That was not deleted. Check that HUB is online and try again.") }
    }

    private func undo(_ item: Deleted) async {
        guard busy == nil, let api else { return }
        busy = "undo"
        defer { busy = nil }
        do {
            switch item {
            case .app(let app): snapshot = try await api.change(app, .restore)
            case .file(let asset):
                try await api.restoreSavedFiles([asset.id])
                knowledge = HubKnowledgeApps.apps(in: knowledge + [asset])
            }
            deleted = nil
            notice = nil
        } catch { notice = Self.gone + String(localized: "· Undo did not work. Try again.") ; deleted = item }
    }

    private func run(_ app: HubApp) async {
        guard busy == nil, let api else { return }
        busy = app.id
        defer { busy = nil }
        do { running = HubAppRun(title: app.title, html: try await api.appHTML(app)) }
        catch { notice = "Could not open \(app.title). Try again." }
    }

    private func runFile(_ asset: HubKnowledgeAsset) async {
        guard busy == nil, let api else { return }
        busy = asset.id
        defer { busy = nil }
        do { running = try await api.runnableKnowledgeApp(asset) }
        catch { notice = "Could not open \(HubKnowledgeApps.title(asset)). Check that HUB is online and try again." }
    }

    private func share(_ app: HubApp, hours: Int) async {
        guard let api else { return }
        busy = app.id
        defer { busy = nil }
        do {
            let value = try await api.change(app, .share(hours: hours))
            snapshot = value
            if let link = value.apps.first(where: { $0.id == app.id })?.shares.last, let url = URL(string: link.url) {
                UIPasteboard.general.url = url
                notice = value.result?.note ?? "Link copied. Anyone with it can open \(app.title) until it expires."
                sharing = url
            }
        } catch { notice = "Could not share \(app.title). Check that HUB is online and try again." }
    }

    private func change(_ app: HubApp?, _ action: HubConversationAPI.AppAction) async {
        guard let api else { return }
        busy = app?.id ?? "settings"
        defer { busy = nil }
        do {
            let value = try await api.change(app, action)
            snapshot = value
            switch action {
            case .unshare: notice = value.result?.note ?? "Sharing stopped."
            case .accountKey: notice = value.sharing.accountKey ? "Key saved. Links can now last longer." : "Key removed."
            default: notice = nil
            }
        } catch { notice = "That didn't work. Try again." }
    }
}