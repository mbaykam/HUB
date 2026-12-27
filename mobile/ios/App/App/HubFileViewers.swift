import ImageIO
import PDFKit
import SwiftUI

/// What is in a file. Text, pictures and PDFs are shown here, at once and on
/// black; the system's viewer has the rest.
struct HubFileContent: View {
    let url: URL
    private let kind: Kind

    private enum Kind { case text(String), picture, document(PDFDocument), other }

    init(url: URL) {
        self.url = url
        if let text = HubPlainTextPage.read(url) { kind = .text(text) }
        else if HubFilePicture.kinds.contains(url.pathExtension.lowercased()) { kind = .picture }
        else if url.pathExtension.lowercased() == "pdf", let document = PDFDocument(url: url), !document.isLocked { kind = .document(document) }
        else { kind = .other }
    }

    var body: some View {
        switch kind {
        case .text(let text): HubPlainTextPage(text: text)
        case .picture: HubFilePicture(url: url).ignoresSafeArea(.container, edges: .bottom)
        case .document(let document): HubFilePDF(document: document).ignoresSafeArea(.container, edges: .bottom)
        case .other: HubQuickLookPreview(url: url).ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

/// A picture that can be zoomed. Large ones are read smaller, so a photo of
/// many megabytes does not fill the memory.
private struct HubFilePicture: View {
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false

    /// Moving pictures stay with the system's viewer.
    static let kinds: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "bmp", "tif", "tiff"]

    var body: some View {
        ZStack {
            Color(uiColor: HubWorkspacePalette.background)
            if let image {
                HubZoomableImage(image: image).accessibilityLabel(url.lastPathComponent).accessibilityIdentifier("hub.file.picture")
            } else if failed { HubQuickLookPreview(url: url) }
            else { ProgressView().accessibilityLabel("Opening") }
        }
        .task(id: url) {
            let place = url
            let read = await Task.detached(priority: .userInitiated) { Self.read(place) }.value
            if let read { image = read } else { failed = true }
        }
    }

    nonisolated private static func read(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 4_096,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

private struct HubFilePDF: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = HubWorkspacePalette.background
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
