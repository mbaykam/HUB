import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HubNative

/// One archive on its way to HUB. It keeps going while other pages are open.
@MainActor
final class HubKnowledgeUpload: ObservableObject {
    static let shared = HubKnowledgeUpload()

    @Published private(set) var filename: String?
    @Published private(set) var sent = 0.0
    @Published private(set) var problem: String?
    /// The archive that arrived, until a page has shown it.
    @Published private(set) var arrived: HubKnowledgeArchivePreview?
    private var task: Task<Void, Never>?

    var running: Bool { filename != nil }

    func start(_ file: URL, api: HubConversationAPI) {
        guard !running else { return }
        filename = file.lastPathComponent
        sent = 0
        problem = nil
        arrived = nil
        // A locked phone would stop the upload.
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            let scoped = file.startAccessingSecurityScopedResource()
            do {
                arrived = try await api.stageKnowledgeArchive(file: file) { value in
                    Task { @MainActor in self.sent = max(self.sent, value) }
                }
            } catch HubAttachmentError.invalidFile {
                problem = "Choose a ZIP, JSON or HTML file up to 4 GB."
            } catch HubAttachmentError.signInRequired {
                problem = "Sign in to HUB again, then add the archive."
            } catch {
                problem = Task.isCancelled ? "Upload cancelled." : "The upload did not finish. Refresh the list to see if HUB has it, then try again."
            }
            if scoped { file.stopAccessingSecurityScopedResource() }
            UIApplication.shared.isIdleTimerDisabled = false
            filename = nil
            task = nil
        }
    }

    func cancel() { task?.cancel() }
    func failed(_ message: String) { problem = message }
    func takeArrived() -> HubKnowledgeArchivePreview? { defer { arrived = nil }; return arrived }
}

/// The button that adds an archive; while one is on its way, its progress and Cancel.
@MainActor
struct HubKnowledgeUploadRow: View {
    @ObservedObject var upload: HubKnowledgeUpload
    let choose: () -> Void

    var body: some View {
        if let filename = upload.filename {
            VStack(alignment: .leading, spacing: 8) {
                Text(filename).lineLimit(1).truncationMode(.middle)
                if upload.sent < 1 {
                    ProgressView(value: upload.sent)
                    Text("\(Int(upload.sent * 100))% sent. Keep HUB open.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                    Text("HUB is reading the archive. A big one takes a few minutes.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Button("Cancel upload", role: .cancel) { upload.cancel() }
        } else {
            HubActionButton("Add an archive", action: choose)
            if let problem = upload.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

/// Adds every chat of an archive at once.
@MainActor
struct HubKnowledgeAddAllSection: View {
    let preview: HubKnowledgeArchivePreview
    let add: (_ learn: Bool) async -> Void
    @State private var learn = false
    @State private var confirm = false

    private var waiting: Int { max(0, preview.conversations - preview.admitted) }

    var body: some View {
        if waiting > 0 {
            Section {
                HubActionButton("Add all \(waiting) conversations") { confirm = true }
                    .confirmationDialog("Add all conversations?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Add all") { Task { await add(learn) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(learn ? "HUB also sends them to your Knowledge AI model to write notes, within your budget."
                                   : "HUB can then find and use them. No AI model is used. You can withdraw them later.")
                    }
                Toggle("Also write notes from them", isOn: $learn)
            } footer: {
                Text("Added chats can be found in Knowledge without any AI cost. Writing notes sends them to your Knowledge AI model and uses its budget.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct HubKnowledgeArchivePicker: ViewModifier {
    @ObservedObject var upload: HubKnowledgeUpload
    @Binding var isPresented: Bool
    let api: HubConversationAPI
    let arrived: (HubKnowledgeArchivePreview) -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.zip, .json, .html]) { result in
                switch result {
                case .success(let file): upload.start(file, api: api)
                case .failure: upload.failed("Could not open that file.")
                }
            }
            .onAppear(perform: take)
            .onChange(of: upload.running) { running in if !running { take() } }
    }

    private func take() { if let preview = upload.takeArrived() { arrived(preview) } }
}

extension View {
    func hubKnowledgeArchivePicker(_ upload: HubKnowledgeUpload, isPresented: Binding<Bool>, api: HubConversationAPI,
                                   arrived: @escaping (HubKnowledgeArchivePreview) -> Void) -> some View {
        modifier(HubKnowledgeArchivePicker(upload: upload, isPresented: isPresented, api: api, arrived: arrived))
    }
}
