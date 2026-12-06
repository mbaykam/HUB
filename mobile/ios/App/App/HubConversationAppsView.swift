import SwiftUI
import WebKit
import SceneKit
import SceneKit.ModelIO
import ModelIO
import HubNative
import UniformTypeIdentifiers
import PDFKit

@MainActor
struct HubConversationAppsView: View {
    let api: HubConversationAPI
    let sessionID: String
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var artifacts: [HubConversationApp]?
    @State private var files: [HubConversationFile]?
    @State private var selectedFile: HubConversationFile?
    @State private var fileBytes: Data?
    @State private var fileError = false
    @State private var loadingFiles = true
    @State private var exporting = false
    @State private var exportError = false
    @State private var selected: HubConversationApp?
    @State private var document: HubConversationAppDocument?
    @State private var failed = false
    @State private var attempt = 0
    @State private var fileFailureMessage: String?
    @State private var htmlFullScreen = false
    private let directFile: Bool

    init(api: HubConversationAPI, sessionID: String, pushed: Bool = false, initialFile: HubConversationFile? = nil) {
        self.api = api
        self.sessionID = sessionID
        self.pushed = pushed
        directFile = initialFile != nil
        _selectedFile = State(initialValue: initialFile)
    }

    var body: some View {
        content
            .navigationTitle(selected?.name ?? selectedFile?.name ?? "Conversation outputs")
            .navigationBarTitleDisplayMode(.inline)
            // Inside an output, its own back button returns to the list of outputs.
            .navigationBarBackButtonHidden(pushed && !directFile && (selected != nil || selectedFile != nil))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if pushed && !directFile && (selected != nil || selectedFile != nil) {
                        Button { clearSelection() } label: { Label("Outputs", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                    }
                }
            }
    }

    private var content: some View {
        VStack(spacing: 12) {
            if !pushed {
                HStack {
                    if !directFile && (selected != nil || selectedFile != nil) {
                        Button { clearSelection() } label: {
                            Label("Outputs", systemImage: "chevron.left")
                        }
                    }
                    Text(selected?.name ?? selectedFile?.name ?? "Conversation outputs").font(.headline).lineLimit(1)
                    Spacer()
                    Button("Done") { dismiss() }
                }
                .padding(.horizontal, 16)
            }
            if let selectedFile {
                fileDetail(selectedFile)
            } else if let document {
                HubContainedDocumentView(document: document.document)
            } else if failed {
                Button("Retry") { failed = false; attempt += 1 }
                Spacer()
            } else if selected != nil || artifacts == nil {
                ProgressView("Loading outputs…").frame(maxHeight: .infinity)
            } else if let artifacts {
                List {
                    if !artifacts.isEmpty {
                        Section("Interactive apps") {
                            ForEach(artifacts) { item in
                                Button {
                                    selected = item
                                    failed = false
                                } label: {
                                    Label(item.name, systemImage: "doc.richtext").frame(minHeight: 44)
                                }
                            }
                        }
                    }
                    Section("Files") {
                        if let files {
                            if files.isEmpty { Text("No saved outputs in this conversation.").foregroundStyle(.secondary) }
                            ForEach(files) { file in
                                Button { selectedFile = file } label: {
                                    Label(file.name, systemImage: "doc").frame(minHeight: 44)
                                }
                                .accessibilityIdentifier("hub.chat.output.\(file.id)")
                            }
                        } else if fileError {
                            Button("Retry files") { attempt += 1 }
                        } else if loadingFiles {
                            ProgressView("Loading files…")
                        } else {
                            Text("File downloads require an updated HUB host.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .padding(.top, 12)
        .hubBackdrop()
        .task(id: LoadRequest(appID: selected?.id, fileID: selectedFile?.id, attempt: attempt)) {
            if let selectedFile {
                fileError = false
                fileFailureMessage = nil
                do {
                    let value = try await api.conversationFileBytes(sessionID: sessionID, file: selectedFile)
                    if !Task.isCancelled { fileBytes = value }
                } catch {
                    if !Task.isCancelled {
                        fileError = true
                        switch error {
                        case HubConversationFileError.versionUnavailable:
                            fileFailureMessage = "This version is no longer available: the original file was changed or removed. A newer file will not be substituted."
                        case HubAttachmentError.signInRequired:
                            fileFailureMessage = "Sign in to HUB again, then retry this file."
                        default:
                            fileFailureMessage = "Could not download and verify this file. Check the connection and retry."
                        }
                    }
                }
                return
            }
            do {
                if let selected {
                    let value = try await api.chatAppDocument(sessionID: sessionID, id: selected.id)
                    if !Task.isCancelled { document = value }
                } else {
                    if artifacts == nil {
                        let value = try await api.chatArtifacts(sessionID: sessionID)
                        if !Task.isCancelled { artifacts = value.artifacts ?? [] }
                    }
                    if files == nil && !Task.isCancelled {
                        loadingFiles = true
                        defer { loadingFiles = false }
                        do {
                            let value = try await api.conversationFiles(sessionID: sessionID)
                            if !Task.isCancelled { files = value; fileError = false }
                        } catch {
                            if !Task.isCancelled { fileError = true }
                        }
                    }
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .fileExporter(isPresented: $exporting, document: fileBytes.map { HubFileDocument(bytes: $0) },
                      contentType: selectedFile.flatMap { UTType(filenameExtension: ($0.name as NSString).pathExtension) } ?? .data,
                      defaultFilename: selectedFile?.name) { result in
            if case .failure = result { exportError = true }
        }
    }

    private func clearSelection() {
        selected = nil
        document = nil
        selectedFile = nil
        fileBytes = nil
        failed = false
        fileError = false
        exportError = false
    }

    @ViewBuilder private func fileDetail(_ file: HubConversationFile) -> some View {
        if let fileBytes {
            HStack {
                Button("Save to Files") { exportError = false; exporting = true }
                Spacer()
                if Self.isHTML(file.name) {
                    Button { htmlFullScreen = true } label: {
                        Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityIdentifier("hub.output.fullScreen")
                    Spacer()
                }
                HubShareFileButton(bytes: fileBytes, name: file.name, label: "Share output")
            }.padding(.horizontal, 16)
            if exportError { Text("Could not save this output.").font(.footnote) }
            if (file.name as NSString).pathExtension.lowercased() == "pdf" {
                if let document = PDFDocument(data: fileBytes), document.pageCount > 0 {
                    HubPDFDocumentView(document: document)
                        .id(file.sha256)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("hub.output.pdf")
                } else {
                    Text("This file could not be opened as a PDF. You can still save or share the verified original.")
                        .foregroundStyle(.secondary).padding()
                    Spacer()
                }
            } else if Self.isHTML(file.name), let html = String(data: fileBytes, encoding: .utf8) {
                // A page HUB made (a report, an interactive explainer) opens as
                // a page, edge to edge, with a button for the whole screen.
                HubContainedDocumentView(document: HubContainedDocumentView.normalized(html))
                    .id(file.sha256)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .accessibilityIdentifier("hub.output.html")
                    .fullScreenCover(isPresented: $htmlFullScreen) {
                        HubFullScreenPage(html: HubContainedDocumentView.normalized(html)) { htmlFullScreen = false }
                    }
            } else if HubModel3DView.canShow(file.name) {
                HubModel3DView(bytes: fileBytes, name: file.name)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if fileBytes.count <= 400_000, let preview = String(data: fileBytes, encoding: .utf8) {
                ScrollView { Text(preview).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            } else {
                Text("Save or share this file to open it in another app.").foregroundStyle(.secondary).padding()
                Spacer()
            }
        } else if fileError {
            Text(fileFailureMessage ?? "Could not load this output.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            Button("Retry download") { attempt += 1 }
                .frame(minHeight: 44)
            Spacer()
        } else {
            ProgressView("Loading file…").frame(maxHeight: .infinity)
        }
    }

    private struct LoadRequest: Equatable {
        let appID: String?
        let fileID: String?
        let attempt: Int
    }

    static func isHTML(_ name: String) -> Bool {
        ["html", "htm"].contains((name as NSString).pathExtension.lowercased())
    }
}

/// An HTML output across the whole screen, with one button to come back.
struct HubFullScreenPage: View {
    let html: String
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            HubContainedDocumentView(document: html).ignoresSafeArea()
            Button(action: close) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 14).padding(.top, 6)
            .accessibilityLabel("Exit full screen")
            .accessibilityIdentifier("hub.output.exitFullScreen")
        }
        .statusBarHidden()
    }
}

@MainActor
private struct HubPDFDocumentView: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

/// HTML deliverables get a throwaway WebKit document with no HUB origin,
/// persistent storage, credentials, permissions or native message handlers.
@MainActor
struct HubContainedDocumentView: UIViewRepresentable {
    let document: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController = WKUserContentController()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Explainers play their narration inline once the user taps play.
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        // Self-contained pages may read their own embedded data (data: and
        // blob: addresses) and run workers from it; the network stays closed.
        let csp = """
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' data: blob:; worker-src data: blob:; style-src 'unsafe-inline' data:; img-src data: blob:; media-src data: blob:; font-src data:; object-src 'none'; frame-src about:; connect-src data: blob:; form-action 'none'; base-uri 'none'">
            """
        let prefix = "<!doctype html><html><head>"
        let html = prefix + csp + document.dropFirst(prefix.count)
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    /// Any saved HTML file in the shape this view expects: a document that
    /// starts with the standard head, so the content policy goes first, and
    /// a phone-width viewport when the file has none.
    static func normalized(_ raw: String) -> String {
        let prefix = "<!doctype html><html><head>"
        let viewport = raw.range(of: "name=\"viewport\"", options: .caseInsensitive) == nil
            ? "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" : ""
        if let head = raw.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            return prefix + viewport + raw[head.upperBound...]
        }
        return prefix + "<meta charset=\"utf-8\">" + viewport + "</head><body>" + raw + "</body></html>"
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let target = action.targetFrame, let url = action.request.url,
                  ["about:blank", "about:srcdoc"].contains(url.absoluteString),
                  action.navigationType == .other else {
                decisionHandler(.cancel)
                return
            }
            if target.isMainFrame && action.sourceFrame.isMainFrame == false {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }
    }
}

/// A 3D model HUB sent: drag to turn it, pinch to zoom, two fingers to move.
struct HubModel3DView: UIViewRepresentable {
    let bytes: Data
    let name: String

    static let extensions: Set<String> = ["stl", "obj", "ply", "usdz", "usd", "usdc", "usda"]
    static func canShow(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(white: 0.12, alpha: 1)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.scene = Self.scene(bytes, name: name)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    private static func scene(_ bytes: Data, name: String) -> SCNScene {
        let ext = (name as NSString).pathExtension.lowercased()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? bytes.write(to: url)) != nil else { return SCNScene() }
        let asset = MDLAsset(url: url)
        asset.loadTextures()
        let scene = SCNScene(mdlAsset: asset)
        // Plain printable meshes come without materials: give them a soft matte one.
        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            if geometry.materials.isEmpty || ["stl", "ply"].contains(ext) {
                let material = SCNMaterial()
                material.diffuse.contents = UIColor(red: 0.62, green: 0.70, blue: 0.95, alpha: 1)
                material.lightingModel = .physicallyBased
                material.roughness.contents = 0.6
                geometry.materials = [material]
            }
        }
        return scene
    }
}