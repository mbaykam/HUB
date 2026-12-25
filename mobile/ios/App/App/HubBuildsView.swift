import SwiftUI
import HubNative

/// The way into 3D builds from the Apps tab.
struct HubBuildsEntry: View {
    let api: HubConversationAPI?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "cube.transparent").font(.title2.weight(.medium)).foregroundStyle(HubWorkspacePalette.accent)
                    .frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("3D builds").font(.headline)
                    Text("Describe an object, then turn it, change it and print it.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .hubTile()
        }
        .buttonStyle(HubTilePress())
        .disabled(api == nil)
        .accessibilityIdentifier("hub.apps.builds")
        .hubPage(isPresented: $open) { pushed in
            if let api { HubBuildsView(api: api, pushed: pushed) }
        }
    }
}

/// All builds, newest first.
@MainActor
struct HubBuildsView: View {
    let api: HubConversationAPI
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var list: HubBuildList?
    @State private var problem: String?
    @State private var creating = false
    @State private var opened: Opened?
    @State private var renaming: HubBuildSummary?
    @State private var removing: HubBuildSummary?
    @State private var name = ""

    struct Opened: Identifiable, Equatable { let id: String; let title: String }

    var body: some View {
        HubNavigation(pushed: pushed) {
            content
                .navigationTitle("3D builds")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { creating = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New build")
                            .accessibilityIdentifier("hub.builds.new")
                            .disabled(list?.installed != true)
                    }
                    ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() } } }
                }
                .hubPage(item: $opened) { build, pushed in HubBuildView(api: api, id: build.id, title: build.title, pushed: pushed) }
        }
        .sheet(isPresented: $creating) {
            HubNewBuildView(api: api) { build in
                creating = false
                opened = Opened(id: build.id, title: build.title)
            }
        }
        .alert("Rename build", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { build in
            TextField("Name", text: $name)
            Button("Rename") { change { _ = try await api.renameBuild(build.id, title: name) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete build?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { build in
            Button("Delete", role: .destructive) { change { try await api.deleteBuild(build.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { build in Text("\(build.title) and all its versions will be deleted. This cannot be undone.") }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading).hubTile()
                }
                if let list {
                    if !list.installed {
                        Label("Your PC does not have the 3D tools yet. Ask your assistant to set them up.", systemImage: "wrench.and.screwdriver")
                            .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).hubTile()
                    } else if list.builds.isEmpty {
                        empty
                    }
                    ForEach(list.builds) { build in row(build) }
                } else if problem == nil {
                    ProgressView().accessibilityLabel("Loading builds").frame(maxWidth: .infinity).padding(.vertical, 60)
                }
            }
            .padding(16)
        }
        .hubBackdrop()
        .refreshable { await load() }
        .task {
            // Rows of builds in work follow along while the page is open.
            while !Task.isCancelled {
                if opened == nil, !creating { await load() }
                let working = list?.builds.contains { $0.status.state == .working } == true
                try? await Task.sleep(nanoseconds: working ? 3_000_000_000 : 12_000_000_000)
            }
        }
        .onChange(of: opened) { page in if page == nil { Task { await load() } } }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No builds yet").font(.headline)
            Text("Say what you need, with the sizes that matter. A photo or a sketch with one known size works too.")
                .foregroundStyle(.secondary)
            Button("Build something") { creating = true }.hubGlassButton(prominent: true).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubTile()
    }

    private func row(_ build: HubBuildSummary) -> some View {
        Button { opened = Opened(id: build.id, title: build.title) } label: {
            HStack(spacing: 14) {
                HubBuildThumb(api: api, build: build)
                VStack(alignment: .leading, spacing: 4) {
                    Text(build.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Text(line(build)).font(.subheadline).foregroundStyle(build.status.state == .waiting ? HubTint.warm : Color.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if build.status.state == .working { ProgressView() }
            }
            .hubTile(padding: 12)
        }
        .buttonStyle(HubTilePress())
        .contextMenu {
            Button { name = build.title; renaming = build } label: { Label("Rename", systemImage: "pencil") }
            HubDeleteAction(title: "Delete") { removing = build }
        }
        .accessibilityHint("Touch and hold to rename or delete.")
    }

    private func line(_ build: HubBuildSummary) -> String {
        switch build.status.state {
        case .working: return build.status.text
        case .waiting: return String(localized: "Has a question for you")
        case .empty: return String(localized: "Not finished")
        case .ready: return HubBuildText.size(build.size) + (build.parts > 1 ? String(localized: ", \(build.parts) parts") : "")
        }
    }

    private func load() async {
        do {
            let latest = try await api.builds()
            guard !Task.isCancelled else { return }
            list = latest
            problem = nil
        } catch {
            if !Task.isCancelled, list == nil { problem = Self.words(error) }
        }
    }

    private func change(_ run: @escaping () async throws -> Void) {
        Task {
            do { try await run(); await load() } catch { problem = Self.words(error) }
        }
    }

    static func words(_ error: Error) -> String {
        if let failure = error as? HubBuildFailure { return failure.message }
        if case HubAttachmentError.signInRequired = error { return String(localized: "Sign in to HUB again.") }
        return String(localized: "HUB did not answer. Check that your PC is on and try again.")
    }
}

/// The small picture of a build, kept for the next visit.
private struct HubBuildThumb: View {
    let api: HubConversationAPI
    let build: HubBuildSummary
    @State private var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(4)
            } else {
                Image(systemName: "cube.transparent").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
        .task(id: "\(build.id)/\(build.current)") {
            guard build.current > 0 else { image = nil; return }
            let key = "\(build.id)/\(build.current)" as NSString
            if let kept = Self.cache.object(forKey: key) { image = kept; return }
            guard let data = try? await api.buildFile(build.id, name: "thumb.png", version: build.current), let drawn = UIImage(data: data) else { return }
            let loaded = await Task.detached(priority: .utility) { Self.onDark(drawn) }.value
            Self.cache.setObject(loaded, forKey: key)
            image = loaded
        }
    }

    /// The PC draws a build on white. The darker a dot, the more of it stays,
    /// so the white around the build is clear and its shape keeps its colours.
    nonisolated private static func onDark(_ image: UIImage) -> UIImage {
        guard let source = image.cgImage else { return image }
        let side = 216, fit = min(CGFloat(side) / CGFloat(max(1, source.width)), CGFloat(side) / CGFloat(max(1, source.height)))
        let width = max(1, Int(CGFloat(source.width) * fit)), height = max(1, Int(CGFloat(source.height) * fit))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let dots = context.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        for at in stride(from: 0, to: width * height * 4, by: 4) {
            // Only close to white it fades, so light faces of the build stay.
            let least = Int(min(dots[at], dots[at + 1], dots[at + 2]))
            guard least > 232 else { continue }
            let keep = (255 - least) * 255 / 23
            for part in 0..<4 { dots[at + part] = UInt8(Int(dots[at + part]) * keep / 255) }
        }
        return context.makeImage().map { UIImage(cgImage: $0) } ?? image
    }
}

/// What to build: words, and pictures with one known size.
@MainActor
struct HubNewBuildView: View {
    let api: HubConversationAPI
    let done: (HubBuild) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var known = ""
    @State private var photos: [Photo] = []
    @State private var picking = false
    @State private var sending = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    struct Photo: Identifiable { let id = UUID(); let data: Data; let image: UIImage }

    private var ready: Bool { !sending && (!words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !photos.isEmpty) }

    var body: some View {
        HubNavigation {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack(alignment: .topLeading) {
                        if words.isEmpty {
                            Text("A box with a lid for a board of 85 × 56 mm, with a slot for the cable").foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
                        }
                        TextEditor(text: $words).frame(minHeight: 130).focused($typing)
                            .hubClearEditor()
                            .accessibilityLabel("What to build")
                            .accessibilityIdentifier("hub.builds.words")
                    }
                    .hubTile(padding: 12)
                    pictures
                    if !photos.isEmpty {
                        TextField("One size you know, such as: 80 mm wide", text: $known).hubTile(padding: 14)
                    }
                    Text("Give the sizes that must fit, and say how it will be used.").font(.subheadline).foregroundStyle(.secondary)
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline) }
                }
                .padding(16)
            }
            .hubBackdrop()
            .navigationTitle("New build")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button { send() } label: { Text("Build").foregroundColor(ready ? HubWorkspacePalette.accent : Color.secondary.opacity(0.5)) }
                            .disabled(!ready).accessibilityIdentifier("hub.builds.send")
                    }
                }
            }
        }
        .interactiveDismissDisabled(sending || !words.isEmpty || !photos.isEmpty)
        .sheet(isPresented: $picking) { HubChatPhotoPicker { add($0) } }
        .task {
            typing = true
            await api.prepareBuilds()
        }
    }

    private var pictures: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(photos) { photo in
                    Image(uiImage: photo.image).resizable().scaledToFill().frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button { photos.removeAll { $0.id == photo.id } } label: {
                                Image(systemName: "xmark.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                                    .frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove picture")
                        }
                }
                if photos.count < 4 {
                    Button { picking = true } label: { Label("Photo or sketch", systemImage: "photo.on.rectangle") }.hubGlassButton()
                }
            }
        }
    }

    private func add(_ result: Result<[HubChatPhotoPicker.Picked], Error>) {
        guard case .success(let items) = result else { problem = String(localized: "This picture could not be read."); return }
        for item in items {
            if photos.count < 4, case .photo(let data, _) = item, let image = UIImage(data: data) {
                photos.append(Photo(data: HubChatPhotoPicker.jpeg(data) ?? data, image: image))
            } else {
                item.discard()
            }
        }
    }

    private func send() {
        sending = true
        problem = nil
        typing = false
        Task {
            defer { sending = false }
            let pictures = photos.enumerated().map { HubChatPhoto(name: "Picture \($0.offset + 1).jpg", mediaType: "image/jpeg", data: $0.element.data) }
            do { done(try await api.startBuild(words, knownSize: known, photos: pictures)) } catch { problem = HubBuildsView.words(error) }
        }
    }
}

private extension View {
    /// The editor sits on a tile, so its own background goes (iOS 16 and later).
    @ViewBuilder func hubClearEditor() -> some View {
        if #available(iOS 16.0, *) { scrollContentBackground(.hidden) } else { self }
    }
}
