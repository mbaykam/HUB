import SwiftUI
import HubNative

/// What the Files page knows. The last list stays on the phone, so the page
/// has something to show the moment it opens.
@MainActor
final class HubFilesModel: ObservableObject {
    static let shared = HubFilesModel()

    struct Notice: Equatable { let text: String; var undo: [String] = [] }
    /// What was found for the words in the search field.
    struct Found: Equatable { let words: String; var text: [String: String] = [:]; var onPC: [HubPCEntry]?; var everywhere = true; var failed = false }

    @Published private(set) var list: HubSavedFiles?
    @Published private(set) var problem: String?
    @Published private(set) var found: Found?
    @Published var notice: Notice?
    /// The file on its way to the phone, and how much of it is here.
    @Published private(set) var opening: (id: String, share: Double)?

    /// Counts what was changed here, so a list asked for earlier is known to be old.
    private var changes = 0
    private var changing = 0

    /// Web pages run under Apps instead.
    var files: [HubSavedFile] { (list?.files ?? []).filter { $0.kind != .app } }
    var removed: [HubSavedFile] { (list?.removed ?? []).filter { $0.kind != .app } }

    nonisolated private static let kept = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Files.json")

    func load(_ api: HubConversationAPI) async {
        if list == nil, let data = await Task.detached(operation: { try? Data(contentsOf: Self.kept) }).value, list == nil {
            list = try? JSONDecoder().decode(HubSavedFiles.self, from: data)
        }
        do {
            // At most three times: a change on its way makes the answer old.
            for _ in 0..<3 {
                let asked = changes, value = try await api.savedFiles()
                problem = nil
                if asked == changes && changing == 0 { use(value); return }
                while changing > 0 { try await Task.sleep(nanoseconds: 100_000_000) }
            }
        } catch { if !Task.isCancelled { problem = HubPCTransfers.words(error) } }
    }

    private func use(_ value: HubSavedFiles) {
        if list != value { list = value }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: Self.kept, options: [.atomic, .completeFileProtection])
        }
    }

    // MARK: Search

    /// Names that are here show at once; words inside files and the PC's own
    /// folders follow, each as soon as it is ready.
    func search(_ words: String, api: HubConversationAPI) async {
        guard !words.isEmpty else { found = nil; return }
        found = Found(words: words, text: found?.text ?? [:], onPC: found?.onPC, everywhere: found?.everywhere ?? true)
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        async let inside: [HubSavedFileHit]? = try? await api.searchSavedFiles(words)
        async let folders: HubPCSearch? = try? await api.searchPC(words)
        let hits = await inside
        guard !Task.isCancelled, found?.words == words else { return }
        found?.text = Dictionary((hits ?? []).map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        let onPC = await folders
        guard !Task.isCancelled, found?.words == words else { return }
        found?.onPC = onPC?.entries ?? []
        found?.everywhere = onPC?.complete ?? true
        found?.failed = hits == nil || onPC == nil
    }

    /// Files with the words in their name first, then those with them inside.
    var hits: [HubSavedFile] {
        guard let found else { return [] }
        let named = files.filter { HubSearchMatch.finds(found.words, in: $0.name) }, ids = Set(named.map(\.id))
        return named + files.filter { !ids.contains($0.id) && found.text[$0.id] != nil }
    }

    // MARK: Changes

    /// Shows the change at once and takes it back when the PC says no.
    private func change(_ edit: (inout HubSavedFiles) -> Void, _ work: () async throws -> Void) async -> Bool {
        guard var next = list else { return false }
        let before = list
        edit(&next)
        changes += 1
        changing += 1
        defer { changing -= 1 }
        withAnimation(.easeOut(duration: 0.2)) { list = next }
        do { try await work(); if let list { use(list) }; return true }
        catch {
            withAnimation(.easeOut(duration: 0.2)) { list = before; notice = Notice(text: HubPCTransfers.words(error)) }
            return false
        }
    }

    func remove(_ ids: [String], api: HubConversationAPI) async {
        let gone = files.filter { ids.contains($0.id) }, now = Int(Date().timeIntervalSince1970 * 1_000)
        guard !gone.isEmpty else { return }
        let done = await change({ list in
            list.files.removeAll { ids.contains($0.id) }
            list.removed.insert(contentsOf: gone.map { var file = $0; file.removed = now; return file }, at: 0)
        }, { try await api.removeSavedFiles(gone.map(\.id)) })
        guard done else { return }
        let text = gone.count == 1 ? String(localized: "Deleted \(gone[0].name)") : String(localized: "Deleted \(gone.count) files")
        withAnimation(.easeOut(duration: 0.2)) { notice = Notice(text: text, undo: gone.map(\.id)) }
    }

    func restore(_ ids: [String], api: HubConversationAPI) async {
        let back = removed.filter { ids.contains($0.id) }
        notice = nil
        _ = await change({ list in
            list.removed.removeAll { ids.contains($0.id) }
            list.files = HubSavedFiles.sorted(list.files + back.map { var file = $0; file.removed = nil; return file }, by: .newest)
        }, { try await api.restoreSavedFiles(ids) })
    }

    func rename(_ file: HubSavedFile, to name: String, api: HubConversationAPI) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != file.name else { return }
        changes += 1
        changing += 1
        defer { changing -= 1 }
        do {
            let now = try await api.renameSavedFile(file.id, to: name)
            if var next = list, let at = next.files.firstIndex(where: { $0.id == file.id }) { next.files[at].name = now; use(next) }
        } catch { notice = Notice(text: HubPCTransfers.words(error)) }
    }

    // MARK: Opening

    /// The file on the phone, under its name now. The same one is not fetched twice.
    func bring(_ file: HubSavedFile, api: HubConversationAPI) async -> URL? {
        guard opening == nil else { return nil }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("Files-" + file.id.prefix(24), isDirectory: true), place = folder.appendingPathComponent(file.name)
        if let size = try? place.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == file.bytes { return place }
        opening = (file.id, 0)
        defer { opening = nil }
        let part = folder.appendingPathComponent(UUID().uuidString + ".part")
        do {
            try? manager.removeItem(at: folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try await api.downloadSavedFile(file, to: part) { [weak self] step in
                if case .moving(let share) = step { self?.moved(file.id, share) }
            }
            try manager.moveItem(at: part, to: place)
            return place
        } catch {
            try? manager.removeItem(at: folder)
            if !Task.isCancelled { notice = Notice(text: HubPCTransfers.words(error)) }
            return nil
        }
    }

    private func moved(_ id: String, _ share: Double) { if opening?.id == id { opening = (id, share) } }
}
