import SwiftUI
import WebKit
import SceneKit
import SceneKit.ModelIO
import ModelIO
import HubNative
import UniformTypeIdentifiers
import PDFKit
import AVKit
import QuickLook
import ImageIO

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
    /// Chosen by holding a file in the list: it is saved as soon as it is here.
    @State private var exportWhenReady = false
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
            .navigationTitle(selected?.name ?? selectedFile?.name ?? "Made in this chat")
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
                    Text(selected?.name ?? selectedFile?.name ?? "Made in this chat").font(.headline).lineLimit(1)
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
                HubActionButton("Retry") { failed = false; attempt += 1 }
                Spacer()
            } else if selected != nil || artifacts == nil {
                ProgressView().accessibilityLabel("Loading outputs").frame(maxHeight: .infinity)
            } else if let artifacts {
                List {
                    if !artifacts.isEmpty {
                        Section("Interactive apps") {
                            ForEach(artifacts) { item in
                                Button {
                                    selected = item
                                    failed = false
                                } label: {
                                    Label(item.name, systemImage: "doc.richtext").lineLimit(2).frame(minHeight: 44)
                                }
                                .contextMenu {
                                    Button { failed = false; selected = item } label: { Label("Open", systemImage: "arrow.up.forward") }
                                    Button { UIPasteboard.general.string = item.name } label: { Label("Copy name", systemImage: "doc.on.doc") }
                                }
                            }
                        }
                    }
                    Section("Files") {
                        if let files {
                            if files.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
                            ForEach(files) { file in
                                Button { selectedFile = file } label: {
                                    Label(file.name, systemImage: "doc").lineLimit(2).frame(minHeight: 44)
                                }
                                .contextMenu {
                                    Button { selectedFile = file } label: { Label("Open", systemImage: "arrow.up.forward") }
                                    Button { exportWhenReady = true; selectedFile = file } label: { Label("Save to Files", systemImage: "square.and.arrow.down") }
                                    Button { UIPasteboard.general.string = file.name } label: { Label("Copy name", systemImage: "doc.on.doc") }
                                }
                                .accessibilityIdentifier("hub.chat.output.\(file.id)")
                            }
                        } else if fileError {
                            HubActionButton("Retry files") { attempt += 1 }
                        } else if loadingFiles {
                            ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading files")
                        } else {
                            Text("Update HUB on the PC to see files here.").font(.subheadline).foregroundStyle(.secondary)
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
                    if !Task.isCancelled {
                        fileBytes = value
                        if exportWhenReady { exportWhenReady = false; exporting = true }
                    }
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
        exportWhenReady = false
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
                    .id(file.sha256)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if HubImageFileView.canShow(file.name), let image = UIImage(data: fileBytes) {
                HubImageFileView(image: image)
                    .id(file.sha256)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("hub.output.image")
            } else if HubMediaFileView.canShow(file.name) {
                HubMediaFileView(bytes: fileBytes, name: file.name)
                    .id(file.sha256)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("hub.output.media")
            } else if !HubQuickLookFileView.preferred(file.name), fileBytes.count <= 400_000,
                      let preview = String(data: fileBytes, encoding: .utf8) {
                ScrollView { Text(preview).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            } else {
                // Office documents, spreadsheets, long text and anything else
                // the phone itself can preview.
                HubQuickLookFileView(bytes: fileBytes, name: file.name)
                    .id(file.sha256)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("hub.output.quickLook")
            }
        } else if fileError {
            Text(fileFailureMessage ?? "Could not load this output.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            HubActionButton("Retry download") { attempt += 1 }
                .frame(minHeight: 44)
            Spacer()
        } else {
            ProgressView().accessibilityLabel("Loading file").frame(maxHeight: .infinity)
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
            .buttonStyle(.hub)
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
        context.coordinator.showLoading(in: view)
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
        private weak var spinner: UIActivityIndicatorView?

        /// Web content takes a moment to start: a spinner instead of an empty box.
        func showLoading(in view: WKWebView) {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
            spinner.startAnimating()
            self.spinner = spinner
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            spinner?.removeFromSuperview()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            spinner?.removeFromSuperview()
        }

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

    static let extensions: Set<String> = ["stl", "obj", "ply", "usdz", "usd", "usdc", "usda", "glb"]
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

    private static func matte(_ color: [Float]?) -> SCNMaterial {
        let material = SCNMaterial()
        if let color, color.count == 4 {
            material.diffuse.contents = UIColor(red: CGFloat(color[0]), green: CGFloat(color[1]),
                                                blue: CGFloat(color[2]), alpha: CGFloat(color[3]))
            if color[3] < 1 { material.transparency = CGFloat(color[3]); material.isDoubleSided = true }
        } else {
            material.diffuse.contents = UIColor(red: 0.62, green: 0.70, blue: 0.95, alpha: 1)
        }
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.6
        return material
    }

    /// GLB (what Blender exports) is read by HubGLB; SceneKit cannot open it.
    private static func glbScene(_ bytes: Data) -> SCNScene {
        let scene = SCNScene()
        guard let meshes = try? HubGLB.meshes(bytes) else { return scene }
        for mesh in meshes where !mesh.indices.isEmpty {
            let count = mesh.positions.count / 3
            let positions = mesh.positions.withUnsafeBufferPointer { Data(buffer: $0) }
            let normals = mesh.normals.withUnsafeBufferPointer { Data(buffer: $0) }
            let indices = mesh.indices.withUnsafeBufferPointer { Data(buffer: $0) }
            let stride = MemoryLayout<Float>.size * 3
            let geometry = SCNGeometry(sources: [
                SCNGeometrySource(data: positions, semantic: .vertex, vectorCount: count, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: stride),
                SCNGeometrySource(data: normals, semantic: .normal, vectorCount: count, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: stride)
            ], elements: [
                SCNGeometryElement(data: indices, primitiveType: .triangles, primitiveCount: mesh.indices.count / 3,
                                   bytesPerIndex: MemoryLayout<UInt32>.size)
            ])
            geometry.materials = [matte(mesh.color)]
            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        }
        return scene
    }

    private static func scene(_ bytes: Data, name: String) -> SCNScene {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "glb" { return glbScene(bytes) }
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
                geometry.materials = [matte(nil)]
            }
        }
        return scene
    }
}

/// A picture HUB sent: pinch or double tap to zoom.
struct HubImageFileView: UIViewRepresentable {
    let image: UIImage

    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff"]
    static func canShow(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 8
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.imageView = imageView
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ view: UIScrollView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func toggleZoom(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 3, height: scroll.bounds.height / 3)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// A copy of an output in the app's temporary folder, for viewers that read
/// files rather than bytes; removed when the viewer goes away.
final class HubTemporaryOutput {
    let url: URL

    init?(bytes: Data, name: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hub-output-" + UUID().uuidString, isDirectory: true)
        let safe = (name as NSString).lastPathComponent.replacingOccurrences(of: "/", with: "_")
        url = folder.appendingPathComponent(safe.isEmpty ? "output" : safe)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: url, options: .completeFileProtection)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

/// A video or recording HUB sent, with the system player controls.
struct HubMediaFileView: View {
    let bytes: Data
    let name: String
    @State private var file: HubTemporaryOutput?
    @State private var player: AVPlayer?
    @State private var failed = false

    static let audio: Set<String> = ["mp3", "m4a", "wav", "aac", "aif", "aiff", "caf"]
    static let extensions: Set<String> = audio.union(["mp4", "mov", "m4v"])
    static func canShow(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    var body: some View {
        Group {
            if let player {
                VStack(spacing: 16) {
                    if Self.audio.contains((name as NSString).pathExtension.lowercased()) {
                        Spacer()
                        Image(systemName: "waveform").font(.system(size: 56)).foregroundStyle(.secondary)
                        Text(name).font(.headline).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal)
                        VideoPlayer(player: player).frame(height: 90).padding(.horizontal)
                        Spacer()
                    } else {
                        VideoPlayer(player: player).ignoresSafeArea(.container, edges: .bottom)
                    }
                }
            } else if failed {
                Text("This file could not be prepared for playback. You can still save or share it.")
                    .foregroundStyle(.secondary).padding()
                Spacer()
            } else {
                ProgressView()
            }
        }
        .task {
            guard file == nil else { return }
            if let prepared = HubTemporaryOutput(bytes: bytes, name: name) {
                file = prepared
                player = AVPlayer(url: prepared.url)
            } else {
                failed = true
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// Office documents, spreadsheets and other files the phone can preview itself.
struct HubQuickLookFileView: View {
    let bytes: Data
    let name: String
    @State private var file: HubTemporaryOutput?
    @State private var checked = false

    /// Types that look better in the system preview than as raw text.
    static let preferredExtensions: Set<String> = ["csv", "rtf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key"]
    static func preferred(_ name: String) -> Bool { preferredExtensions.contains((name as NSString).pathExtension.lowercased()) }

    var body: some View {
        Group {
            if let file {
                HubQuickLookPreview(url: file.url).ignoresSafeArea(.container, edges: .bottom)
            } else if checked {
                Text("The phone cannot preview this kind of file. Save or share it to open it in another app.")
                    .foregroundStyle(.secondary).padding()
                Spacer()
            } else {
                ProgressView()
            }
        }
        .task {
            guard !checked else { return }
            if let prepared = HubTemporaryOutput(bytes: bytes, name: name),
               QLPreviewController.canPreview(prepared.url as NSURL) {
                file = prepared
            }
            checked = true
        }
    }
}

struct HubQuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
/// A picture the assistant sent, shown inside the chat. Downloaded once per version and
/// scaled down for the chat; the full file opens on tap.
struct HubSentImagePreview: View {
    let api: HubConversationAPI
    let sessionID: String
    let file: HubConversationFile
    @State private var image: UIImage?
    @State private var failed = false
    @State private var near = false

    static let maxBytes = 15_000_000
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 60_000_000
        return cache
    }()
    private var key: NSString { (file.id + ":" + file.sha256) as NSString }

    var body: some View {
        Group {
            if let image = image ?? Self.cache.object(forKey: key) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: min(320, max(140, 300 * image.size.height / max(image.size.width, 1))))
                    .clipped()
                    .accessibilityLabel(Text(file.name))
            } else if failed {
                EmptyView()
            } else {
                Rectangle().fill(Color.secondary.opacity(0.12))
                    .frame(maxWidth: .infinity).frame(height: 180)
                    .overlay(ProgressView())
            }
        }
        .hubNearScreen($near)
        .task(id: near ? key as String : "") {
            guard near, Self.cache.object(forKey: key) == nil else { return }
            do {
                let data = try await api.conversationFileBytes(sessionID: sessionID, file: file)
                guard !Task.isCancelled, let small = Self.thumbnail(data) else { failed = true; return }
                Self.cache.setObject(small, forKey: key, cost: Int(small.size.width * small.size.height * small.scale * small.scale * 4))
                image = small
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1000,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}