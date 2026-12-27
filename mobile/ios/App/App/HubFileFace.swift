import SwiftUI
import UIKit
import HubNative

/// Small pictures of files, made on the PC. Each comes over once and stays on
/// the phone until iOS needs the room.
@MainActor
final class HubSmallPictures {
    static let shared = HubSmallPictures()
    private let ready = NSCache<NSString, UIImage>()
    private var coming: [String: Task<UIImage?, Never>] = [:]
    /// Files the PC has no picture for.
    private var none: Set<String> = []

    init() { ready.countLimit = 600 }

    func now(_ key: String) -> UIImage? { ready.object(forKey: key as NSString) }

    func get(_ key: String, fetch: @escaping () async throws -> Data) async -> UIImage? {
        if let image = now(key) { return image }
        if none.contains(key) { return nil }
        if let task = coming[key] { return await task.value }
        let task = Task { () async -> UIImage? in
            let place = Self.place(key)
            if let image = await Task.detached(priority: .userInitiated, operation: { (try? Data(contentsOf: place)).flatMap { UIImage(data: $0) } }).value { return image }
            do {
                let data = try await fetch()
                guard let image = UIImage(data: data) else { return nil }
                Task.detached(priority: .utility) {
                    try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: place, options: [.atomic, .completeFileProtection])
                }
                return image
            } catch {
                if error is HubPCFailure { none.insert(key) }
                return nil
            }
        }
        coming[key] = task
        let image = await task.value
        coming[key] = nil
        if let image { ready.setObject(image, forKey: key as NSString) }
        return image
    }

    private static func place(_ key: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmallPictures", isDirectory: true)
            .appendingPathComponent(HubAttachmentStore.digest(Data(key.utf8)) + ".jpg")
    }
}

/// What a file looks like: its picture, or a symbol for its kind. Without a
/// `size` it is a square as wide as its place.
@MainActor
struct HubFileFace: View {
    let key: String
    let symbol: String
    var size: CGFloat?
    let fetch: (() async throws -> Data)?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let size { face.frame(width: size, height: size) } else { face.aspectRatio(1, contentMode: .fit) }
        }
        .clipShape(RoundedRectangle(cornerRadius: size == nil ? 12 : 8, style: .continuous))
        .task(id: key) {
            guard let fetch else { image = nil; return }
            let found = await HubSmallPictures.shared.get(key, fetch: fetch)
            if !Task.isCancelled { image = found }
        }
        .accessibilityHidden(true)
    }

    private var face: some View {
        Color.clear.overlay {
            if let image = image ?? HubSmallPictures.shared.now(key) { Image(uiImage: image).resizable().scaledToFill() }
            else {
                HubWorkspacePalette.panel.overlay {
                    Image(systemName: symbol).font(size == nil ? .title : .body).foregroundStyle(HubWorkspacePalette.icon)
                }
            }
        }
    }

    init(_ file: HubSavedFile, size: CGFloat? = nil, api: HubConversationAPI) {
        key = "kept:" + file.id
        self.size = size
        switch file.kind {
        case .picture: symbol = "photo"
        case .video: symbol = "film"
        case .sound: symbol = "waveform"
        case .code: symbol = "chevron.left.forwardslash.chevron.right"
        case .document: symbol = "doc.text"
        case .app, .other: symbol = "doc"
        }
        let shows = file.kind == .picture || file.kind == .video || file.name.lowercased().hasSuffix(".pdf")
        if shows { fetch = { try await api.savedFilePicture(file.id) } } else { fetch = nil }
    }

    init(_ entry: HubPCEntry, symbol: String, size: CGFloat? = nil, api: HubConversationAPI?) {
        key = "pc:\(entry.path):\(entry.modified):\(entry.bytes)"
        self.symbol = symbol
        self.size = size
        let shows = ["photo", "film"].contains(symbol) || entry.name.lowercased().hasSuffix(".pdf")
        if shows, let api { fetch = { try await api.pcPicture(entry.path) } } else { fetch = nil }
    }
}
