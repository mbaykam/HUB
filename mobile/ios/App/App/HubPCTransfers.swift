import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import HubNative

/// Files on their way between the phone and the PC, one after the other. They
/// go on while other pages are open, and after a lost connection.
@MainActor
final class HubPCTransfers: ObservableObject {
    static let shared = HubPCTransfers()

    enum State: Equatable {
        case queued, moving(Double), waiting
        /// On the PC under this name.
        case sent(String)
        /// On the phone, ready to open.
        case here(URL)
        case failed(String)
    }
    struct Item: Identifiable, Equatable {
        let id: UUID
        let name: String
        let up: Bool
        /// The folder on the PC.
        let place: String
        var state: State
        var active: Bool {
            switch state { case .queued, .moving, .waiting: return true; default: return false }
        }
    }
    struct Arrival: Identifiable { let url: URL; var id: String { url.path } }

    @Published private(set) var items: [Item] = []
    /// A file the owner tapped is here: shown at once.
    @Published var arrived: Arrival?
    private var work: [UUID: (@escaping (HubPCStep) async -> Void) async throws -> State] = [:]
    private var folders: [UUID: URL] = [:]
    private var runner: Task<Void, Never>?
    private var running: (id: UUID, task: Task<State, Error>)?
    /// Counts files that reached the PC, so an open folder looks again.
    @Published private(set) var landed = 0

    /// `folder` in the temporary folder is removed once the file has arrived.
    func send(_ files: [URL], to path: String, place: String, api: HubConversationAPI, temporary: Bool) {
        for file in files {
            let id = UUID(), name = file.lastPathComponent
            if temporary { folders[id] = file.deletingLastPathComponent() }
            add(Item(id: id, name: name, up: true, place: place, state: .queued)) { step in
                let open = file.startAccessingSecurityScopedResource()
                defer { if open { file.stopAccessingSecurityScopedResource() } }
                return .sent(try await api.uploadPCFile(file, id: id, name: name, folder: path, step: step))
            }
        }
    }

    /// Adds files to Files, where HUB keeps them.
    func keep(_ files: [URL], api: HubConversationAPI, temporary: Bool) {
        for file in files {
            let id = UUID(), name = file.lastPathComponent
            if temporary { folders[id] = file.deletingLastPathComponent() }
            add(Item(id: id, name: name, up: true, place: String(localized: "Files"), state: .queued)) { step in
                let open = file.startAccessingSecurityScopedResource()
                defer { if open { file.stopAccessingSecurityScopedResource() } }
                return .sent(try await api.keepFile(file, id: id, name: name, step: step))
            }
        }
    }

    func fetch(_ entry: HubPCEntry, api: HubConversationAPI) {
        // The same file again: the one already here, unless it changed.
        if items.contains(where: { !$0.up && $0.active && $0.name == entry.name }) { return }
        let id = UUID()
        add(Item(id: id, name: entry.name, up: false, place: "", state: .queued)) { step in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PC-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent(entry.name)
            do { try await api.downloadPCFile(entry, to: file, step: step) }
            catch { try? FileManager.default.removeItem(at: folder); throw error }
            return .here(file)
        }
    }

    func retry(_ id: UUID) {
        guard work[id] != nil, case .failed? = items.first(where: { $0.id == id })?.state else { return }
        set(id, .queued)
        run()
    }

    /// Stops it, or takes a finished one off the list.
    func remove(_ id: UUID) {
        if running?.id == id { running?.task.cancel() }
        if case .here(let file)? = items.first(where: { $0.id == id })?.state { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        forget(id)
        items.removeAll { $0.id == id }
    }

    private func add(_ item: Item, _ job: @escaping (@escaping (HubPCStep) async -> Void) async throws -> State) {
        items.insert(item, at: 0)
        work[item.id] = job
        run()
    }
    private func set(_ id: UUID, _ state: State) {
        if let at = items.firstIndex(where: { $0.id == id }) { items[at].state = state }
    }
    private func forget(_ id: UUID) {
        work[id] = nil
        if let folder = folders.removeValue(forKey: id) { try? FileManager.default.removeItem(at: folder) }
    }

    private func run() {
        guard runner == nil else { return }
        runner = Task { [weak self] in
            // A moment outside the app must not stop a file halfway.
            let background = HubBackgroundTime("HUB files")
            while let self, let next = self.items.last(where: { $0.state == .queued }), let job = self.work[next.id] {
                await self.perform(next, job)
            }
            background.end()
            self?.runner = nil
        }
    }

    private func perform(_ item: Item, _ job: @escaping (@escaping (HubPCStep) async -> Void) async throws -> State) async {
        set(item.id, .moving(0))
        let task = Task { () async throws -> State in
            try await job { [weak self] step in
                switch step {
                case .moving(let share): self?.set(item.id, .moving(share))
                case .waiting: self?.set(item.id, .waiting)
                }
            }
        }
        running = (item.id, task)
        defer { running = nil }
        do {
            let result = try await task.value
            guard items.contains(where: { $0.id == item.id }) else { return }
            set(item.id, result)
            forget(item.id)
            if case .here(let file) = result { arrived = Arrival(url: file) }
            if case .sent = result { landed += 1 }
        } catch {
            set(item.id, .failed(Self.words(error)))
        }
    }

    static func words(_ error: Error) -> String {
        switch error {
        case let error as HubPCFailure: return error.message
        case HubAttachmentError.signInRequired: return String(localized: "Sign in to HUB again.")
        case HubAttachmentError.unavailable, is URLError: return String(localized: "No connection to your PC.")
        case HubAttachmentError.full: return String(localized: "Your iPhone has no room for this file.")
        default: return String(localized: "This did not work. Try again.")
        }
    }
}

/// Time to finish something after the app was left; given back when iOS asks.
@MainActor
final class HubBackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in Task { @MainActor in self?.end() } }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// The files under way and just finished.
struct HubPCTransferList: View {
    @ObservedObject private var transfers = HubPCTransfers.shared

    var body: some View {
        if !transfers.items.isEmpty {
            VStack(spacing: 0) {
                ForEach(transfers.items.prefix(6)) { item in row(item) }
            }
            .hubTile(padding: 0)
            .animation(.easeOut(duration: 0.2), value: transfers.items.count)
        }
    }

    private func row(_ item: HubPCTransfers.Item) -> some View {
        HStack(spacing: 12) {
            Button { tap(item) } label: {
                HStack(spacing: 12) {
                    mark(item)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        Text(note(item)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        if case .moving(let share) = item.state { ProgressView(value: share).tint(HubWorkspacePalette.accent) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.hub)
            Button { transfers.remove(item.id) } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .buttonStyle(.hub)
            .accessibilityLabel(item.active ? "Stop \(item.name)" : "Remove \(item.name) from this list")
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .contain)
    }

    private func tap(_ item: HubPCTransfers.Item) {
        switch item.state {
        case .here(let file): transfers.arrived = .init(url: file)
        case .failed: transfers.retry(item.id)
        default: break
        }
    }

    private func mark(_ item: HubPCTransfers.Item) -> some View {
        let symbol: String, color: Color
        switch item.state {
        case .failed: (symbol, color) = ("arrow.clockwise.circle.fill", HubTint.down)
        case .sent, .here: (symbol, color) = ("checkmark.circle.fill", HubTint.up)
        default: (symbol, color) = (item.up ? "arrow.up.circle" : "arrow.down.circle", HubWorkspacePalette.accent)
        }
        return Image(systemName: symbol).font(.title3).foregroundStyle(color).accessibilityHidden(true)
    }

    private func note(_ item: HubPCTransfers.Item) -> String {
        switch item.state {
        case .queued: return String(localized: "Next in line")
        case .moving(let share): return item.up ? String(localized: "To your PC, \(Int(share * 100))%") : String(localized: "To your iPhone, \(Int(share * 100))%")
        case .waiting: return String(localized: "Waiting for the connection")
        case .sent(let name): return name == item.name ? String(localized: "In \(item.place)") : String(localized: "In \(item.place) as \(name)")
        case .here: return String(localized: "Tap to open")
        case .failed(let why): return why + " " + String(localized: "Tap to try again.")
        }
    }
}

/// A file from the PC: look at it, then keep it or send it on.
struct HubPCFileViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    var body: some View {
        HubNavigation {
            HubFileContent(url: url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share or save")
                    }
                }
        }
        .sheet(isPresented: $sharing) { HubShareSheet(file: url) }
    }
}

/// What is in a file. Short plain text is shown here; the system's viewer is
/// slow with it.
struct HubFileContent: View {
    let url: URL
    private let text: String?

    init(url: URL) {
        self.url = url
        text = HubPlainText.read(url)
    }

    var body: some View {
        if let text { HubPlainTextPage(text: text) } else {
            HubQuickLookPreview(url: url).ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

private struct HubPlainTextPage: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text.isEmpty ? String(localized: "This file is empty.") : text)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.white)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Color(uiColor: HubWorkspacePalette.background))
        .accessibilityIdentifier("hub.pc.text")
    }
}

/// Photos and videos exactly as they are; a chat gets smaller copies instead.
struct HubPCPhotoPicker: UIViewControllerRepresentable {
    /// Each file lies in a temporary folder of its own.
    let done: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = 50
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done, dismiss: { dismiss() }) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let done: ([URL]) -> Void, dismiss: () -> Void
        init(done: @escaping ([URL]) -> Void, dismiss: @escaping () -> Void) { self.done = done; self.dismiss = dismiss }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            dismiss()
            guard !results.isEmpty else { return }
            let done = done
            Task { @MainActor in
                var files: [URL] = []
                // One at a time: long videos are copied here.
                for result in results { if let file = await Self.copy(result.itemProvider) { files.append(file) } }
                done(files)
            }
        }

        private static func copy(_ provider: NSItemProvider) async -> URL? {
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            guard let type = types.first(where: { $0.conforms(to: .movie) }) ?? types.first(where: { $0.conforms(to: .image) }) else { return nil }
            return await withCheckedContinuation { answer in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                    guard let url else { return answer.resume(returning: nil) }
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ToPC-" + UUID().uuidString, isDirectory: true)
                    let copy = folder.appendingPathComponent(url.lastPathComponent)
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                        try FileManager.default.copyItem(at: url, to: copy)
                        answer.resume(returning: copy)
                    } catch { answer.resume(returning: nil) }
                }
            }
        }
    }
}
