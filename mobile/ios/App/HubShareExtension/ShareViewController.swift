import UIKit
import UniformTypeIdentifiers
import HubNative

/// Saves what another app shares (files, photos, videos, links, text) for HUB
/// and closes by itself. The next open chat offers it above the message field.
/// Nothing is sent from here: no sign-in, network or access to HUB.
@MainActor final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let close = UIButton(type: .system)
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .systemBackground
        status.text = "Saving for HUB…"
        status.numberOfLines = 0
        status.textAlignment = .center
        status.font = .preferredFont(forTextStyle: .headline)
        status.adjustsFontForContentSizeCategory = true
        close.setTitle("Close", for: .normal)
        close.isHidden = true
        close.addAction(UIAction { [weak self] _ in self?.extensionContext?.completeRequest(returningItems: nil) }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [spinner, status, close])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
        spinner.startAnimating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await saveAll() }
    }

    private func saveAll() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let inbox = try? HubShareInbox.appGroupInbox() else {
            return finish("HUB cannot take shared files on this iPhone. Open HUB and add the file with + instead.")
        }
        var saved = 0, problem: String?
        for provider in providers.prefix(20) {
            do {
                try await Self.save(provider, in: inbox)
                saved += 1
            } catch HubAttachmentError.full {
                problem = "Too many shared files are waiting. Open a chat in HUB to add them first."
                break
            } catch HubAttachmentError.tooLarge {
                problem = "A file is empty or larger than 200 MB."
            } catch {
                problem = "Something could not be saved. Your original was not changed."
            }
        }
        if let problem { return finish(saved > 0 ? "\(saved) saved. \(problem)" : problem) }
        guard saved > 0 else { return finish("There is nothing here HUB can save.") }
        spinner.stopAnimating()
        status.text = saved == 1 ? "Saved. Open a chat in HUB to add it." : "\(saved) saved. Open a chat in HUB to add them."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func finish(_ text: String) {
        spinner.stopAnimating()
        status.text = text
        close.isHidden = false
    }

    /// A file is copied piece by piece; a link or words become a small text file
    /// that HUB puts into the message.
    nonisolated private static func save(_ provider: NSItemProvider, in inbox: HubShareInbox) async throws {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if let type = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) && $0 != .plainText && $0 != .utf8PlainText }) {
            let (copy, name) = try await file(provider, type: type)
            defer { try? FileManager.default.removeItem(at: copy) }
            _ = try await inbox.save(file: copy, name: name)
        } else if types.contains(where: { $0.conforms(to: .url) }) {
            let link: URL = try await object(provider)
            if link.isFileURL { _ = try await inbox.save(file: link, name: link.lastPathComponent) }
            else { _ = try await inbox.save(Data(link.absoluteString.utf8), name: "Shared link.txt") }
        } else if types.contains(where: { $0.conforms(to: .text) }) {
            let text: NSString = try await nsObject(provider)
            _ = try await inbox.save(Data((text as String).utf8), name: "Shared text.txt")
        } else {
            throw HubAttachmentError.invalidFile
        }
    }

    /// The system's file is valid only inside its callback: keep a copy.
    nonisolated private static func file(_ provider: NSItemProvider, type: UTType) async throws -> (URL, String) {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { done in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { return done.resume(throwing: HubAttachmentError.invalidFile) }
                var name = (suggested ?? url.lastPathComponent).replacingOccurrences(of: "/", with: "-")
                if UTType(filenameExtension: (name as NSString).pathExtension) == nil {
                    let suffix = url.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "" : url.pathExtension
                    if !suffix.isEmpty { name += "." + suffix }
                }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                do {
                    try FileManager.default.copyItem(at: url, to: copy)
                    done.resume(returning: (copy, name))
                } catch { done.resume(throwing: HubAttachmentError.unavailable) }
            }
        }
    }

    nonisolated private static func object(_ provider: NSItemProvider) async throws -> URL {
        let link: NSURL = try await nsObject(provider)
        return link as URL
    }

    nonisolated private static func nsObject<Item: NSItemProviderReading>(_ provider: NSItemProvider) async throws -> Item {
        try await withCheckedThrowingContinuation { done in
            _ = provider.loadObject(ofClass: Item.self) { value, _ in
                if let value = value as? Item { done.resume(returning: value) } else { done.resume(throwing: HubAttachmentError.invalidFile) }
            }
        }
    }
}
