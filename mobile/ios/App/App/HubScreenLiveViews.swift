import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// The PC's whole screen, live: closed until tapped; a tap on the picture
/// opens it on the whole phone, where the owner can take control. A HUB from
/// before the live connection sends about one picture a second instead.
@MainActor
struct HubScreenLiveCard: View {
    let api: HubConversationAPI
    @Binding var open: Bool
    let visible: Bool
    @ObservedObject private var activity = HubAppActivity.shared
    @ObservedObject private var link = HubLiveScreenLink.shared
    @State private var image: UIImage?
    @State private var updated: Date?
    @State private var failed = false
    @State private var fullScreen = false

    private var watching: Bool { open && visible && activity.isActive }
    private var older: Bool { watching && !link.available && !fullScreen }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
                if !open { image = nil; failed = false }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "display").foregroundStyle(HubWorkspacePalette.accent)
                    Text("PC screen").font(.subheadline.weight(.semibold))
                    if open, link.available ? link.connected && link.showing?.source == .pc && link.trouble == nil : updated != nil {
                        Circle().fill(Color.red).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text("Live").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(open ? "Hide" : "Watch").font(.footnote).foregroundStyle(HubWorkspacePalette.accent)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hub.work.screen")
            if open {
                Button { if link.available { HubLiveScreen.watchPC() } else { fullScreen = true } } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.35))
                        if link.available {
                            if link.showing?.source == .pc { HubLivePreview().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                            if let trouble = link.trouble {
                                Text(trouble).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                            } else if !link.connected {
                                ProgressView()
                            }
                        } else if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else if failed {
                            Text("The PC screen could not be captured. HUB may be restarting.")
                                .font(.footnote).foregroundStyle(.secondary).padding()
                        } else {
                            ProgressView()
                        }
                    }
                    .aspectRatio(16 / 9, contentMode: .fit)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("PC screen. Tap for full screen.")
            }
        }
        .task(id: older) { await stream(older) }
        .onAppear { watch(watching) }
        .onChange(of: watching) { watch($0) }
        .onDisappear { watch(false) }
        .fullScreenCover(isPresented: $fullScreen) {
            HubScreenFullView(api: api)
        }
    }

    private func watch(_ on: Bool) { link.want(on ? HubLiveScreenLink.Want(source: .pc, full: true) : nil, for: .card) }

    private func stream(_ running: Bool) async {
        guard running else { return }
        while !Task.isCancelled {
            do {
                let data = try await api.screenFrame()
                if let picture = UIImage(data: data) { image = picture; updated = Date(); failed = false }
            } catch {
                if Task.isCancelled { return }
                failed = image == nil
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
        }
    }
}

/// Full-screen live PC screen with pinch zoom; turn the phone for a bigger view.
@MainActor
struct HubScreenFullView: View {
    let api: HubConversationAPI
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var activity = HubAppActivity.shared
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                HubLiveScreenImage(image: image).ignoresSafeArea()
            } else if failed {
                Text("The PC screen could not be captured.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .preferredColorScheme(.dark)
        .task(id: activity.isActive) {
            guard activity.isActive else { return }
            while !Task.isCancelled {
                do {
                    let data = try await api.screenFrame()
                    if let picture = UIImage(data: data) { image = picture; failed = false }
                } catch {
                    if Task.isCancelled { return }
                    failed = image == nil
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }
}

/// A picture you can pinch to zoom and drag, keeping its zoom between updates.
struct HubLiveScreenImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.backgroundColor = .black
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = context.coordinator
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.tag = 7
        scroll.addSubview(view)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        guard let view = scroll.viewWithTag(7) as? UIImageView else { return }
        view.image = image
        if scroll.zoomScale == 1 { view.frame = scroll.bounds; scroll.contentSize = scroll.bounds.size }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView.viewWithTag(7) }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if scale <= 1, let view { view.frame = scrollView.bounds; scrollView.contentSize = scrollView.bounds.size }
        }
    }
}
