import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import ImageIO

@MainActor
struct HubChatImageView: View {
    let name: String
    var canSave = false
    let load: () async throws -> Data
    @State private var image: UIImage?
    @State private var savedFile: SavedFile?
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var failed = false
    @State private var attempt = 0
    @State private var fullScreen = false

    private struct SavedFile {
        let bytes: Data
        let type: UTType
        let name: String
    }

    var body: some View {
        Group {
            if let image {
                VStack(alignment: .leading, spacing: 4) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .onTapGesture { fullScreen = true }
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(.isImage)
                        .accessibilityAction(named: "Open full screen") { fullScreen = true }
                    .fullScreenCover(isPresented: $fullScreen) {
                        HubImageViewer(image: image, name: name)
                    }
                    if let savedFile {
                        HStack {
                            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            Spacer()
                            HubShareFileButton(bytes: savedFile.bytes, name: savedFile.name, label: "Share screenshot")
                            Button {
                                exportFailed = false
                                exporting = true
                            } label: {
                                Image(systemName: "square.and.arrow.down").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Save screenshot to Files")
                        }
                        if exportFailed { Text("Could not save the screenshot.").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            } else if failed {
                Button("Retry loading image") { failed = false; attempt += 1 }
            } else {
                ProgressView("Loading image…")
            }
        }
        .fileExporter(isPresented: $exporting, document: savedFile.map { HubFileDocument(bytes: $0.bytes) },
                      contentType: savedFile?.type ?? .image, defaultFilename: savedFile?.name) { result in
            if case .failure = result { exportFailed = true }
        }
        .task(id: attempt) {
            do {
                let bytes = try await load()
                guard let decoded = UIImage(data: bytes) else { throw HubAttachmentError.invalidResponse }
                if !Task.isCancelled {
                    image = decoded
                    if canSave, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                       let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String) {
                        let leaf = (name as NSString).lastPathComponent
                        let safeName = leaf.isEmpty || leaf == "." || leaf == ".." ? "Screenshot" : leaf
                        let base = (safeName as NSString).deletingPathExtension
                        let filename = type.preferredFilenameExtension.map { "\(base).\($0)" } ?? safeName
                        savedFile = SavedFile(bytes: bytes, type: type, name: filename)
                    }
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

}

@MainActor
struct HubShareFileButton: View {
    let bytes: Data
    let name: String
    let label: LocalizedStringKey
    @State private var sharing = false
    @State private var sharedFile: URL?
    @State private var shareFailed = false

    var body: some View {
        Button { share() } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(label))
            .sheet(isPresented: $sharing, onDismiss: clearSharedFile) {
                if let sharedFile { HubShareSheet(file: sharedFile) }
            }
            .alert("Could not prepare this file for sharing", isPresented: $shareFailed) {
                Button("OK", role: .cancel) {}
            }
    }

    private func share() {
        guard !sharing else { return }
        clearSharedFile()
        shareFailed = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent(name)
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
            sharedFile = file
            sharing = true
        } catch {
            try? FileManager.default.removeItem(at: directory)
            shareFailed = true
        }
    }

    private func clearSharedFile() {
        guard let sharedFile else { return }
        try? FileManager.default.removeItem(at: sharedFile.deletingLastPathComponent())
        self.sharedFile = nil
    }
}

private struct HubShareSheet: UIViewControllerRepresentable {
    let file: URL
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in dismiss() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
struct HubChatPhotoPicker: UIViewControllerRepresentable {
    enum Picked {
        case photo(Data)
        /// A private copy in the temporary folder; the receiver removes it.
        case video(URL)
    }

    let completion: (Result<[Picked], Error>) -> Void
    @Environment(\.dismiss) private var dismiss

    /// Re-encodes a video at medium quality as MP4, at most 24 MB (longer
    /// videos keep their beginning). Returns the file and whether it was cut.
    nonisolated static func compressVideo(_ source: URL) async throws -> (URL, Bool) {
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else { throw HubAttachmentError.invalidFile }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Video-\(UUID().uuidString.prefix(8)).mp4")
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        export.fileLengthLimit = 24_000_000
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { done.resume() }
        }
        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw HubAttachmentError.invalidFile
        }
        let full = CMTimeGetSeconds(asset.duration)
        let kept = CMTimeGetSeconds(AVURLAsset(url: output).duration)
        return (output, full.isFinite && kept.isFinite && kept + 1 < full)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos])
        configuration.selectionLimit = 8
        configuration.selection = .ordered
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(dismiss: { dismiss() }, completion: completion)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let dismiss: () -> Void
        let completion: (Result<[Picked], Error>) -> Void

        init(dismiss: @escaping () -> Void, completion: @escaping (Result<[Picked], Error>) -> Void) {
            self.dismiss = dismiss
            self.completion = completion
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            dismiss()
            guard !results.isEmpty else { return }
            let completion = completion
            // Each item loads on its own queue; the picked order is kept and
            // items that cannot be read are left out.
            final class Box: @unchecked Sendable { var items: [Picked?]; init(_ n: Int) { items = Array(repeating: nil, count: n) } }
            let loaded = Box(results.count), lock = NSLock(), group = DispatchGroup()
            for (index, result) in results.enumerated() {
                group.enter()
                Self.load(result.itemProvider) { item in
                    lock.lock(); loaded.items[index] = item; lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let items = loaded.items.compactMap { $0 }
                completion(items.isEmpty ? .failure(HubAttachmentError.invalidFile) : .success(items))
            }
        }

        private static func load(_ provider: NSItemProvider, done: @escaping (Picked?) -> Void) {
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                    // The system deletes its copy when this returns: keep our own.
                    guard let url else { return done(nil) }
                    let copy = FileManager.default.temporaryDirectory
                        .appendingPathComponent("Picked-\(UUID().uuidString.prefix(8)).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)")
                    done((try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : .video(copy))
                }
                return
            }
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2400,
                      ] as CFDictionary) else { return done(nil) }
                let data = NSMutableData()
                guard let encoder = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
                else { return done(nil) }
                CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                done(CGImageDestinationFinalize(encoder) ? .photo(data as Data) : nil)
            }
        }
    }
}

/// Three softly pulsing dots while the assistant works, instead of a spinner.
/// A photo on a black full screen: pinch or double-tap to zoom, swipe down
/// or Close to go back, Share to send it on.
struct HubImageViewer: View {
    let image: UIImage
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var drag: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            HubZoomableImage(image: image)
                .ignoresSafeArea()
                .offset(y: drag)
                .simultaneousGesture(DragGesture(minimumDistance: 20).onChanged { value in
                    if value.translation.height > 0 && abs(value.translation.width) < value.translation.height { drag = value.translation.height }
                }.onEnded { value in
                    if value.translation.height > 140 { dismiss() } else { withAnimation(.spring()) { drag = 0 } }
                })
                .accessibilityLabel(name)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close image")
                Spacer()
                if let data = image.pngData() {
                    HubShareFileButton(bytes: data, name: ((name as NSString).deletingPathExtension.isEmpty ? "Image" : (name as NSString).deletingPathExtension) + ".png", label: "Share image")
                        .foregroundStyle(.white)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .opacity(drag > 0 ? 0 : 1)
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
    }
}

/// UIKit zooming: pinch, pan, and double-tap to toggle 2.5x.
struct HubZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.isUserInteractionEnabled = true
        view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
        ])
        context.coordinator.imageView = view
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ view: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        @objc func toggleZoom(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
