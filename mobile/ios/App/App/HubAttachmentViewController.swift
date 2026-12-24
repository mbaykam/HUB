import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HubNative

struct HubVoiceAttachmentContext {
    let server: HubServer
    let sessionID: String
    let callID: String
    let voiceAPI: HubVoiceAPI
    let uploadAPI: HubAttachmentAPI
    let stillOwned: () -> Bool
}

/// Files and photos during a call: pick them and they are sent, one after the
/// other, while the call goes on. What could not be sent stays in the list.
@MainActor final class HubAttachmentViewController: UITableViewController, UIDocumentPickerDelegate {
    private enum Row { case files, photos, shared(HubSharedFile), draft(HubAttachmentDraft) }

    private let context: HubVoiceAttachmentContext
    private let store: HubAttachmentStore
    private let inbox: HubShareInbox?
    private var rows: [[Row]] = [[.files, .photos], [], []]
    private var status: [UUID: String] = [:]
    private var busy = false
    private var message: String? { didSet { tableView.reloadData() } }

    init(context: HubVoiceAttachmentContext) throws {
        self.context = context
        inbox = try? HubShareInbox.appGroupInbox()
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        store = try HubAttachmentStore(root: base.appendingPathComponent("HubAttachmentOutbox", isDirectory: true))
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("Use init(context:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Share a file"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        Task { await reload() }
    }

    private func reload() async {
        do {
            // Drafts typed in a chat belong to that chat, not to a call.
            rows[1] = try await store.recovery().drafts
                .filter { $0.origin == context.server.origin.absoluteString && $0.callID != "text-composer" }.map(Row.draft)
        } catch { message = "Waiting files could not be read. They are kept." }
        rows[2] = ((try? await inbox?.list()) ?? []).map(Row.shared)
        tableView.reloadData()
    }

    // MARK: List

    override func numberOfSections(in tableView: UITableView) -> Int { rows.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows[section].count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        rows[section].isEmpty ? nil : section == 1 ? "Not sent yet" : section == 2 ? "Shared from other apps" : nil
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? message ?? "Sent to this call at once. Up to 200 MB each." : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.numberOfLines = 2
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.accessibilityTraits = .button
        func action(_ title: String, _ symbol: String) {
            cell.textLabel?.text = title
            cell.imageView?.image = UIImage(systemName: symbol)
            cell.textLabel?.textColor = busy ? .secondaryLabel : HubWorkspacePalette.accentUIColor
            cell.imageView?.tintColor = cell.textLabel?.textColor
        }
        func item(_ name: String, _ detail: String) {
            cell.textLabel?.text = name
            cell.detailTextLabel?.text = detail
            cell.detailTextLabel?.textColor = .secondaryLabel
        }
        switch rows[indexPath.section][indexPath.row] {
        case .files: action("Choose files", "folder")
        case .photos: action("Choose photos or videos", "photo")
        case .shared(let file): item(file.name, "Tap to send")
        case .draft(let draft): item(draft.name, status[draft.id] ?? "Tap to send")
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !busy else { return }
        switch rows[indexPath.section][indexPath.row] {
        case .files:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            present(picker, animated: true)
        case .photos:
            present(UIHostingController(rootView: HubChatPhotoPicker { [weak self] result in
                guard case .success(let items) = result else { return }
                self?.add(items)
            }), animated: true)
        case .shared(let file):
            run { [self] in
                guard let inbox else { return }
                let copy = try await inbox.export(file)
                defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                let draft = try await stage(copy)
                try await inbox.remove(file)
                try await send(draft)
            }
        case .draft(let draft): run { [self] in try await send(draft) }
        }
    }
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !busy, case .draft(let draft) = rows[indexPath.section][indexPath.row] else { return nil }
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Remove") { [weak self] _, _, done in
            Task {
                try? await self?.store.discard(draft)
                await self?.reload()
                done(true)
            }
        }])
    }

    // MARK: Sending

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { add(urls.map { .file($0) }) }

    private func add(_ items: [HubChatPhotoPicker.Picked]) {
        run { [self] in
            var drafts: [HubAttachmentDraft] = []
            for item in items {
                switch item {
                case .photo(let data, let name):
                    drafts.append(try await store.stage(data: data, name: name, server: context.server, sessionID: context.sessionID, callID: context.callID))
                case .video(let url, let name):
                    defer { item.discard() }
                    let (video, _) = try await HubChatPhotoPicker.compressVideo(url, name: name)
                    defer { try? FileManager.default.removeItem(at: video.deletingLastPathComponent()) }
                    drafts.append(try await stage(video))
                case .file(let url): drafts.append(try await stage(url))
                }
            }
            await reload()
            for draft in drafts { try await send(draft) }
        }
    }

    private func stage(_ url: URL) async throws -> HubAttachmentDraft {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try await store.stage(source: url, server: context.server, sessionID: context.sessionID, callID: context.callID)
    }

    /// One thing at a time; the reason stays visible when it did not work.
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            do { try await work() } catch { message = describe(error) }
            busy = false
            await reload()
        }
    }

    private func send(_ waiting: HubAttachmentDraft) async throws {
        guard context.stillOwned() else { throw HubAttachmentError.callEnded }
        var draft = waiting
        // Left over from an earlier call: it goes to this one.
        if draft.callID != context.callID || draft.sessionID != context.sessionID {
            draft = try await stage(named: waiting)
            try await store.discard(waiting)
            await reload()
        }
        let file = draft
        do {
            let inParts = try await context.uploadAPI.sendInParts(file, read: { [store] offset, count in
                try await store.part(file, from: offset, count: count)
            }, step: { [weak self] step in await self?.show(step, for: file.id) })
            if !inParts {
                let bytes = try await store.bytes(file, server: context.server, sessionID: context.sessionID, callID: context.callID)
                try await context.uploadAPI.upload(file, bytes: bytes)
            }
            guard context.stillOwned() else { throw HubAttachmentError.callEnded }
            try await context.voiceAPI.share(callId: context.callID, uploadID: file.id, requestID: file.requestID)
        } catch {
            status[file.id] = "Not sent · Tap to try again"
            throw error
        }
        try await store.discard(file)
        status[file.id] = nil
        message = "\(file.name) is in the call."
        await reload()
    }

    /// The same file again, for the current call.
    private func stage(named old: HubAttachmentDraft) async throws -> HubAttachmentDraft {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Call-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(old.name)
        try FileManager.default.copyItem(at: await store.location(old), to: copy)
        return try await stage(copy)
    }

    private func show(_ step: HubAttachmentAPI.Step, for id: UUID) {
        switch step {
        case .sending(let share): status[id] = "Sending \(Int(share * 100)) %"
        case .waiting: status[id] = "Waiting for connection"
        }
        tableView.reloadData()
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case HubAttachmentError.tooLarge: return "A file is empty or larger than 200 MB."
        case HubAttachmentError.full: return "Too many files are waiting. Send or remove some first."
        case HubAttachmentError.signInRequired, HubVoiceAPIError.signInRequired: return "Sign in to HUB again, then try again."
        case HubAttachmentError.callEnded, HubVoiceAPIError.callUnavailable: return "The call has ended. The file is kept for the next one."
        default: return "Not everything could be sent. Check the connection, then tap the file to try again."
        }
    }
}
