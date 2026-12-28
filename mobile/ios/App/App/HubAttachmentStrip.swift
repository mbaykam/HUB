import SwiftUI
import UIKit
import HubNative
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Sends attached files to HUB while the user is still writing, so Send has
/// little left to do. One queue for all chats; a file goes on after a lost
/// connection, and after the app was in the background.
@MainActor
final class HubUploadQueue: ObservableObject {
    enum State: Equatable {
        case sending(Double), waiting, stored
        /// An older HUB: the file travels with the message.
        case withMessage
        case failed(String)
    }

    static let shared = HubUploadQueue()
    @Published private(set) var states: [UUID: State] = [:]
    /// Why HUB cannot read a file that did arrive.
    @Published private(set) var unreadable: [UUID: String] = [:]
    private var work: [UUID: Task<State, Never>] = [:]

    func start(_ file: HubAttachmentDraft, context: HubChatAttachmentContext) {
        if case .failed = states[file.id] { work[file.id] = nil }
        guard work[file.id] == nil else { return }
        states[file.id] = .sending(0)
        // Leaving the app for a moment must not stop a file halfway.
        let background = UIApplication.shared.beginBackgroundTask(withName: "HUB files")
        work[file.id] = Task { [weak self] in
            let result = await Self.send(file, context: context) { step in
                guard let self, self.work[file.id] != nil else { return }
                switch step {
                case .sending(let share): self.states[file.id] = .sending(share)
                case .waiting: self.states[file.id] = .waiting
                }
            }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            guard let self, self.work[file.id] != nil else { return result }
            self.states[file.id] = result
            if result == .stored, UTType(filenameExtension: (file.name as NSString).pathExtension)?.conforms(to: .image) != true {
                Task { [weak self] in
                    let reason = await context.upload.unreadableReason(file)
                    if let self, self.work[file.id] != nil { self.unreadable[file.id] = reason }
                }
            }
            return result
        }
    }

    /// Waits until the file is on HUB, starting again if it had failed.
    func finish(_ file: HubAttachmentDraft, context: HubChatAttachmentContext) async -> State {
        start(file, context: context)
        return await work[file.id]?.value ?? .failed("Could not be sent.")
    }

    func forget(_ id: UUID) {
        work.removeValue(forKey: id)?.cancel()
        states[id] = nil
        unreadable[id] = nil
    }

    private static func send(_ file: HubAttachmentDraft, context: HubChatAttachmentContext,
                             step: @escaping @MainActor (HubAttachmentAPI.Step) -> Void) async -> State {
        // In a chat that was just opened the file waits until HUB has made it.
        for turn in 0..<12 {
            if (try? await HubNewChats.shared.ready(file.sessionID)) != nil { break }
            await step(.waiting)
            try? await Task.sleep(nanoseconds: UInt64(min(turn + 1, 10)) * 1_000_000_000)
            if Task.isCancelled { break }
        }
        do {
            let stored = try await context.upload.sendInParts(file, read: { offset, count in
                try await context.store.part(file, from: offset, count: count)
            }, step: { value in await step(value) })
            return stored ? .stored : .withMessage
        } catch HubAttachmentError.signInRequired {
            return .failed("Sign in to HUB again")
        } catch HubAttachmentError.tooLarge {
            return .failed("Larger than 200 MB")
        } catch HubAttachmentError.callEnded {
            return .failed("This chat is gone")
        } catch HubAttachmentError.unavailable {
            return .failed("No connection")
        } catch {
            return .failed("Could not be sent")
        }
    }
}

/// The attached files above the message field: a picture of each, how far it
/// is, and what went wrong. Also holds what the attach menu opens.
@MainActor
struct HubAttachmentStrip: View {
    let files: [HubAttachmentDraft]
    let context: HubChatAttachmentContext?
    let preparing: Bool
    let locked: Bool
    let dictating: Bool
    @Binding var draft: String
    @ObservedObject var tools: HubAttachmentTools
    let remove: (HubAttachmentDraft) -> Void
    let add: ([HubChatPhotoPicker.Picked]) -> Void
    @ObservedObject private var queue = HubUploadQueue.shared
    @State private var lastDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !tools.waiting.isEmpty && files.count < 8 {
                Button { tools.takeShared() } label: {
                    Label(tools.waiting.count == 1 ? "Add \(tools.waiting[0].name)" : "Add \(tools.waiting.count) shared files",
                          systemImage: "square.and.arrow.down")
                        .font(.footnote.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(HubWorkspacePalette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.hub)
                .foregroundStyle(HubWorkspacePalette.accent)
                .disabled(locked)
                .accessibilityIdentifier("hub.chat.addShared")
            }
            if !files.isEmpty || preparing {
                ScrollViewReader { strip in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shown, id: \.id) { file in
                            HubAttachmentChip(file: file, state: queue.states[file.id] ?? .sending(0), store: context?.store, locked: locked,
                                              retry: { if let context { queue.start(file, context: context) } }, remove: { remove(file) })
                        }
                        if preparing {
                            ProgressView().frame(width: 72, height: 72)
                                .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .accessibilityLabel("Preparing files")
                        }
                    }
                    .background { GeometryReader { space in Color.clear.preference(key: HubStripWidth.self, value: space.size.width) } }
                }
                .modifier(HubStripKeepsItsSwipes())
                .onChange(of: failures) { ids in
                    if let first = ids.first { withAnimation { strip.scrollTo(first, anchor: .leading) } }
                }
                }
                ForEach(files.filter { queue.unreadable[$0.id] != nil }, id: \.id) { file in
                    Text("\(file.name): \(queue.unreadable[file.id] ?? "")").font(.footnote).foregroundStyle(HubTint.warm)
                }
            }
        }
        .padding(.bottom, files.isEmpty && !preparing && tools.waiting.isEmpty ? 0 : 6)
        .fullScreenCover(isPresented: $tools.cameraOpen) {
            HubCameraPicker { picked in if let picked { add([picked]) } }.ignoresSafeArea()
        }
        .onAppear { lastDraft = draft; tools.loadShared() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tools.loadShared() }
        // A change handler would still see the files from before the change.
        .task(id: files.map(\.id)) { startAll() }
        .onChange(of: draft) { value in
            defer { lastDraft = draft }
            guard !dictating, !locked, files.count < 8, let parts = HubPastedText.split(old: lastDraft, new: value),
                  let file = HubAttachmentTools.textFile(parts.pasted, name: "Pasted text.txt") else { return }
            draft = parts.rest
            add([.file(file)])
        }
    }

    private func failed(_ file: HubAttachmentDraft) -> Bool {
        if case .failed = queue.states[file.id] { return true } else { return false }
    }
    private var failures: [UUID] { files.filter(failed).map(\.id) }
    /// What went wrong comes first, where it is seen without scrolling.
    private var shown: [HubAttachmentDraft] { files.filter(failed) + files.filter { !failed($0) } }

    private func startAll() {
        guard let context else { return }
        for file in files where queue.states[file.id] == nil { queue.start(file, context: context) }
    }
}

private struct HubAttachmentChip: View {
    let file: HubAttachmentDraft
    let state: HubUploadQueue.State
    let store: HubAttachmentStore?
    let locked: Bool
    let retry: () -> Void
    let remove: () -> Void
    @State private var thumbnail: UIImage?

    private var type: UTType? { UTType(filenameExtension: (file.name as NSString).pathExtension) }
    private var isPicture: Bool { type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true }

    var body: some View {
        Group {
            // A failure needs its words, also for a picture.
            if isPicture, !failed, let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill().frame(width: 84, height: 72).clipped()
                    .overlay { progress(onPicture: true) }
                    .modifier(HubChipContent(label: label, retry: nil))
                    .overlay(alignment: .topTrailing) { removeButton(alignment: .topTrailing) }
            } else {
                HStack(spacing: 0) {
                    HStack(spacing: 8) {
                        ZStack {
                            if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)) }
                            else { Image(systemName: isPicture ? "photo" : "doc.fill").font(.title3).foregroundStyle(HubWorkspacePalette.icon) }
                        }
                        .frame(width: 36, height: 48)
                        .overlay { progress(onPicture: false) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name).font(.footnote.weight(.semibold)).lineLimit(failed ? 1 : 2).truncationMode(.middle)
                            Text(detail).font(.caption).foregroundStyle(failed ? HubTint.down : .secondary).lineLimit(1)
                            if failed { Text("Try again").font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent) }
                        }
                        .frame(maxWidth: 150, alignment: .leading)
                    }
                    .padding(.leading, 10)
                    .frame(height: 72)
                    // All of this side tries again, not only the words.
                    .modifier(HubChipContent(label: label, retry: failed ? retry : nil))
                    removeButton(alignment: .center)
                }
            }
        }
        .background(HubWorkspacePalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: file.id) { thumbnail = await loadThumbnail() }
    }

    private var label: String { "\(file.name), \(detail)" + (failed ? ". Try again" : "") }

    /// A small cross with a full-size place to touch, beside the name.
    private func removeButton(alignment: Alignment) -> some View {
        Button(action: remove) {
            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Color.black.opacity(0.65), in: Circle())
                .padding(alignment == .center ? 0 : 4)
                .frame(width: 44, height: alignment == .center ? 72 : 44, alignment: alignment).contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .disabled(locked)
        .accessibilityLabel("Remove \(file.name)")
    }

    private var failed: Bool { if case .failed = state { return true } else { return false } }
    private var detail: String {
        switch state {
        case .sending(let share): return share > 0 ? "Sending \(Int(share * 100)) %" : "Sending…"
        case .waiting: return "Waiting for connection"
        case .stored, .withMessage: return ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)
        case .failed(let reason): return reason
        }
    }

    @ViewBuilder private func progress(onPicture: Bool) -> some View {
        switch state {
        case .stored, .withMessage: EmptyView()
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").font(.title3).foregroundStyle(.white, HubTint.down)
        case .sending, .waiting:
            ZStack {
                Circle().stroke(Color.white.opacity(0.3), lineWidth: 3)
                Circle().trim(from: 0, to: share).stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.2), value: share)
                if state == .waiting { Image(systemName: "wifi.slash").font(.caption2).foregroundStyle(.white) }
            }
            .frame(width: 28, height: 28).padding(6)
            .background(Color.black.opacity(0.5), in: Circle())
        }
    }
    private var share: Double { if case .sending(let value) = state { return max(0.04, value) } else { return 0.04 } }

    private func loadThumbnail() async -> UIImage? {
        guard let store else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: await store.location(file), size: CGSize(width: 72, height: 72),
                                                   scale: UIScreen.main.scale, representationTypes: .thumbnail)
        // The private copy has no extension of its own.
        request.contentType = type
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
    }
}

/// The part of a chip that says what it is; it tries again when that is needed.
@MainActor
private struct HubChipContent: ViewModifier {
    let label: String
    let retry: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { retry?() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(retry == nil ? [] : .isButton)
    }
}

private struct HubStripWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// While there is more to scroll to, a sideways finger on the strip belongs to
/// the strip and does not leave the chat.
@MainActor
private struct HubStripKeepsItsSwipes: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(HubStripWidth.self) { width = $0 }
            .background {
                GeometryReader { space in
                    let frame = space.frame(in: .global), own = width > space.size.width + 1 ? frame : nil
                    Color.clear
                        .onAppear { HubChatSwipe.keepOut = own }
                        .onChange(of: own) { HubChatSwipe.keepOut = $0 }
                }
            }
            .onDisappear { HubChatSwipe.keepOut = nil }
    }
}

/// What the attach menu of one chat opens or adds: the camera, the clipboard
/// and files other apps shared with HUB.
@MainActor
final class HubAttachmentTools: ObservableObject {
    static let shared = HubAttachmentTools()
    @Published var cameraOpen = false
    @Published private(set) var waiting: [HubSharedFile] = []
    /// Set by the open chat: takes files, and returns whether they were added.
    var receive: (([HubChatPhotoPicker.Picked], String) async -> Bool)?
    private var taking = false
    /// A saved file the next chat gets, and when it was asked for.
    private var brought: (file: URL, at: Date)?

    func bring(_ file: URL) { brought = (file, Date()) }

    /// The chat that just opened takes it, once.
    func takeBrought() async {
        guard let (file, at) = brought, let receive else { return }
        if Date().timeIntervalSince(at) > 60 { brought = nil; return }
        if await receive([.file(file)], "") { brought = nil }
    }

    func loadShared() {
        Task {
            guard let inbox = try? HubShareInbox.appGroupInbox() else { return }
            waiting = (try? await inbox.list()) ?? waiting
        }
    }

    /// Moves shared files into the open chat. A copy leaves the inbox only
    /// after the chat has it.
    func takeShared() {
        guard !taking, let receive, let inbox = try? HubShareInbox.appGroupInbox() else { return }
        taking = true
        Task {
            defer { taking = false; loadShared() }
            for item in waiting.prefix(8) {
                guard let copy = try? await inbox.export(item) else { continue }
                defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                // A shared link or a few words belong in the message itself.
                var words: String?
                if ["Shared link.txt", "Shared text.txt"].contains(item.name), item.bytes < 4_000 { words = try? String(contentsOf: copy, encoding: .utf8) }
                if await receive(words == nil ? [.file(copy)] : [], words ?? "") { try? await inbox.remove(item) } else { return }
            }
        }
    }

    /// Adds what was copied: pictures and files; plain words go into the message.
    func paste() {
        guard let receive else { return }
        let board = UIPasteboard.general, providers = board.itemProviders, text = board.string ?? ""
        Task {
            var picked: [HubChatPhotoPicker.Picked] = []
            for provider in providers.prefix(8) {
                if let item = await HubChatPhotoPicker.load(provider) { picked.append(item) }
            }
            if picked.isEmpty, text.count > HubPastedText.limit, let file = Self.textFile(text, name: "Pasted text.txt") { picked = [.file(file)] }
            _ = await receive(picked, picked.isEmpty ? text : "")
        }
    }

    static func textFile(_ text: String, name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Text-" + UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtection])
            return file
        } catch { return nil }
    }
}

/// Apple's camera for one photo or video.
struct HubCameraPicker: UIViewControllerRepresentable {
    let done: (HubChatPhotoPicker.Picked?) -> Void
    @Environment(\.dismiss) private var dismiss

    static var available: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = 1_800
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done, dismiss: { dismiss() }) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (HubChatPhotoPicker.Picked?) -> Void
        let dismiss: () -> Void
        init(done: @escaping (HubChatPhotoPicker.Picked?) -> Void, dismiss: @escaping () -> Void) { self.done = done; self.dismiss = dismiss }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            dismiss()
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
            if let movie = info[.mediaURL] as? URL {
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent("Picked-\(UUID().uuidString.prefix(8)).mov")
                done((try? FileManager.default.copyItem(at: movie, to: copy)) == nil ? nil : .video(copy, "Video \(stamp.string(from: Date())).mp4"))
            } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                done(.photo(HubChatPhotoPicker.jpeg(data) ?? data, "Photo \(stamp.string(from: Date())).jpg"))
            } else { done(nil) }
        }
    }
}
