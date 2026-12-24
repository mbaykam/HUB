#if canImport(ScreenCaptureKit)
import UIKit
import SwiftUI
import AVKit
import HubNative

/// Live screen sharing for the current call. Starting it opens Apple's picker
/// straight away; once the user picks, recent frames go to the call until they
/// stop, iOS stops capture, the iPhone locks or the call ends.
///
/// While sharing in another app, a Picture in Picture window shows the call's
/// words and anything the assistant marked, and the call's Live Activity
/// offers Point and Stop. Inside HUB nothing floats over the app (the user
/// found it in the way); the call bar's screen button stops sharing there.
/// Point opens the last frame seen outside HUB so the user can circle what
/// they mean.
@available(iOS 27.0, *)
@MainActor final class HubScreenShare: ObservableObject {
    static let shared = HubScreenShare()

    @Published private(set) var sharing = false
    @Published private(set) var connecting = false
    @Published private(set) var status = ""
    @Published private(set) var phase = ""
    @Published private(set) var captions = HubVoiceCaptionLines(transcript: "", hearing: "")
    @Published private(set) var mark: UIImage?
    @Published private(set) var markNote: String?
    @Published var collapsed = false

    private var context: HubVoiceAttachmentContext?
    private var capture: HubScreenCaptureSession?
    private var live: HubLiveScreenSharing?
    /// The newest frame captured while HUB itself was not on screen.
    private var outsideFrame: HubScreenFrame?
    /// The newest picture sent, for marks that arrive while the screen is still.
    private var lastJPEG: Data?
    private var shownMarks: [String] = []
    private var markClear: Task<Void, Never>?
    private var watchdog: Timer?
    private var panel: HubScreenPanelWindow?
    private var pip: HubScreenPictureInPicture?

    private init() {
        HubScreenShareStatus.captionsChanged = { [weak self] in self?.refreshCall() }
    }

    /// Opens Apple's picker for the given call. Repeating it while sharing
    /// lets the user pick something else; the share continues.
    func start(context: HubVoiceAttachmentContext) {
        if let current = self.context, current.callID == context.callID, current.sessionID == context.sessionID, let capture {
            HubDiagnostics.note("screen", "picker-again")
            capture.presentSystemPicker(); showPanel(); return
        }
        finish(notice: nil)
        HubDiagnostics.note("screen", "start")
        let capture: HubScreenCaptureSession
        do { capture = try HubScreenCaptureSession(context: context) }
        catch {
            HubDiagnostics.note("screen", "session-failed", String(describing: error))
            notify("Screen sharing is unavailable for this call. Reconnect voice and try again."); return
        }
        let live = HubLiveScreenSharing(consent: { id, start in
            try await context.voiceAPI.screenConsent(callId: context.callID, shareID: id, start: start)
        }, upload: { [weak self] id, sequence, frame in
            if let mark = try await context.voiceAPI.screenFrame(callId: context.callID, shareID: id, sequence: sequence, frame: frame) {
                await self?.received(mark, on: frame.jpeg)
            }
        }, unchanged: { [weak self] id in
            let status = try await context.voiceAPI.screenUnchanged(callId: context.callID, shareID: id)
            if let mark = status.highlight { await self?.receivedOnStillScreen(mark) }
            return status.hasFrame
        }, owned: context.stillOwned)
        self.context = context; self.capture = capture; self.live = live
        connecting = true; status = "Choose what to share"
        capture.changed = { [weak self] in self?.captureChanged() }
        capture.ended = { [weak self, weak capture] in
            HubDiagnostics.note("screen", "capture-ended", capture?.status)
            self?.finish(notice: nil)
        }
        capture.frameReady = { [weak self] frame in
            guard let self else { return }
            if UIApplication.shared.applicationState != .active { self.outsideFrame = frame }
            self.lastJPEG = frame.jpeg
            self.live?.offer(frame)
        }
        live.changed = { [weak self] in self?.liveChanged() }
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        refreshCall()
        capture.presentSystemPicker()
    }

    func stop() { finish(notice: nil) }

    /// Handles the Live Activity's links (mbhub://screen/point, /stop).
    func open(_ url: URL) {
        switch url.path {
        case "/point": point()
        case "/stop": stop()
        default: break
        }
    }

    /// Shows the last frame seen outside HUB so the user can circle something.
    func point() {
        guard sharing, let context else { return }
        guard let frame = outsideFrame, let image = UIImage(data: frame.jpeg) else {
            notify("Switch to what you want to show, then tap Point again.")
            return
        }
        let view = HubScreenPointView(image: image, send: { [weak self] marked in
            await self?.sendPointed(marked, context: context)
        }, close: { [weak self] in self?.topPresenter()?.dismiss(animated: true) })
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .fullScreen
        host.overrideUserInterfaceStyle = .dark
        topPresenter()?.present(host, animated: true)
    }

    // MARK: State

    private func captureChanged() {
        guard let capture, let live else { return }
        if let consent = capture.consentID {
            live.beginAfterSystemConsent(consent)
            if !live.active { finish(notice: live.status) }
        }
        updateSharing()
    }

    private func liveChanged() {
        guard let live else { return }
        if status != live.status { HubDiagnostics.note("screen", "live", live.status) }
        status = live.status
        updateSharing()
    }

    private func updateSharing() {
        let now = capture?.consentID != nil && live?.active == true
        if sharing != now { sharing = now; HubDiagnostics.note("screen", now ? "sharing" : "not-sharing") }
        if now { connecting = false; showPanel() }
        HubScreenShareStatus.active = now
    }

    /// Ends sharing when its call ends or live sharing gave up.
    private func check() {
        guard let context else { return }
        if !context.stillOwned() { HubDiagnostics.note("screen", "call-gone"); finish(notice: nil); return }
        if capture?.consentID != nil, live?.active == false { finish(notice: live?.status) }
    }

    /// Runs once when this share ends (stopped, cancelled in the picker or
    /// failed). A call started only for sharing ends with it, so the
    /// microphone does not stay on after the user stops sharing.
    var onFinished: (() -> Void)?

    private func finish(notice: String?) {
        let after = capture != nil ? onFinished : nil
        onFinished = nil
        defer { if let after { HubDiagnostics.note("screen", "ends-call"); after() } }
        watchdog?.invalidate(); watchdog = nil
        let capture = self.capture, live = self.live
        self.capture = nil; self.live = nil; self.context = nil
        capture?.ended = nil; capture?.changed = nil; capture?.frameReady = nil; live?.changed = nil
        live?.stop(); capture?.stop()
        outsideFrame = nil; lastJPEG = nil; mark = nil; markNote = nil; markClear?.cancel()
        sharing = false; connecting = false; collapsed = false
        HubScreenShareStatus.active = false
        hidePanel()
        if let notice { notify(notice) }
    }

    private func refreshCall() {
        guard let voice = HubAssistantCoordinator.shared.voice, voice.isActive else { return }
        let lines = HubVoiceCaptionLines(transcript: voice.transcript, hearing: voice.hearing)
        if captions != lines { captions = lines }
        let text = voice.muted ? "Muted" : voice.status.hasPrefix("Thinking") ? "Thinking" : voice.status
        if phase != text { phase = text }
    }

    // MARK: Marks

    private func receivedOnStillScreen(_ highlight: HubScreenHighlight) async {
        if let lastJPEG { await received(highlight, on: lastJPEG) }
    }

    private func received(_ highlight: HubScreenHighlight, on jpeg: Data) async {
        guard !shownMarks.contains(highlight.id), let image = UIImage(data: jpeg) else { return }
        shownMarks.append(highlight.id)
        if shownMarks.count > 20 { shownMarks.removeFirst() }
        mark = HubScreenHighlighter.draw(highlight, on: image)
        markNote = highlight.note.isEmpty ? nil : highlight.note
        collapsed = false
        markClear?.cancel()
        markClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled else { return }
            self?.mark = nil; self?.markNote = nil
        }
        // The floating window is small; outside HUB the marked picture also
        // arrives as a notification that can be expanded.
        if UIApplication.shared.applicationState != .active {
            await HubScreenHighlighter.shared.show(highlight, on: jpeg)
        }
    }

    private func sendPointed(_ image: UIImage, context: HubVoiceAttachmentContext) async -> String? {
        guard context.stillOwned(), let jpeg = image.jpegData(compressionQuality: 0.85) else { return "The call has ended." }
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let store = try HubAttachmentStore(root: base.appendingPathComponent("HubAttachmentOutbox", isDirectory: true))
            let id = UUID()
            let draft = try await store.stage(data: jpeg, name: "Pointed screen.jpg", server: context.server, sessionID: context.sessionID, callID: context.callID, id: id, requestID: id)
            try await context.uploadAPI.upload(draft, bytes: jpeg)
            guard context.stillOwned() else { throw HubAttachmentError.callEnded }
            try await context.voiceAPI.share(callId: context.callID, uploadID: draft.id, requestID: draft.requestID,
                instruction: "The user drew on a picture of their shared iPhone screen to point at something; the marked area is outlined in color. Look at what they marked and answer about it, together with what they just said.")
            try await store.discard(draft)
            return nil
        } catch {
            return "HUB did not confirm the picture. Check the connection and try again."
        }
    }

    // MARK: Panel and Picture in Picture

    private func showPanel() {
        guard panel == nil, let scene = activeScene() else { return }
        let window = HubScreenPanelWindow(windowScene: scene, model: self)
        panel = window
        if pip == nil { pip = HubScreenPictureInPicture(source: window.panelView, model: self) }
    }

    private func hidePanel() {
        pip?.stop(); pip = nil
        panel?.isHidden = true; panel = nil
    }

    private func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private func topPresenter() -> UIViewController? {
        guard let root = activeScene()?.windows.first(where: { $0.isKeyWindow && !($0 is HubScreenPanelWindow) })?.rootViewController
                ?? activeScene()?.windows.first(where: { !($0 is HubScreenPanelWindow) })?.rootViewController else { return nil }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private func notify(_ text: String) {
        guard let presenter = topPresenter() else { return }
        let alert = UIAlertController(title: "Screen sharing", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }
}

/// The anchor Picture in Picture grows from when HUB leaves the screen. It
/// must stay in a window on screen for PiP to start by itself, so it is kept
/// there almost fully transparent and ignores touches: inside HUB nothing
/// visible floats over the app.
@available(iOS 27.0, *)
@MainActor private final class HubScreenPanelWindow: UIWindow {
    let panelView: UIView
    init(windowScene: UIWindowScene, model: HubScreenShare) {
        let host = UIHostingController(rootView: HubScreenPanel(model: model, floating: false))
        host.view.backgroundColor = .clear
        host.view.alpha = 0.02
        host.view.isUserInteractionEnabled = false
        host.sizingOptions = .intrinsicContentSize
        panelView = host.view
        super.init(windowScene: windowScene)
        windowLevel = .normal + 1
        backgroundColor = .clear
        let root = UIViewController()
        root.view.backgroundColor = .clear
        rootViewController = root
        root.addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        root.view.addSubview(host.view)
        let preferredWidth = host.view.widthAnchor.constraint(equalTo: root.view.widthAnchor, constant: -24)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredWidth,
            host.view.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor, constant: 6),
            host.view.centerXAnchor.constraint(equalTo: root.view.centerXAnchor),
            host.view.widthAnchor.constraint(lessThanOrEqualTo: root.view.widthAnchor, constant: -24),
            host.view.widthAnchor.constraint(lessThanOrEqualToConstant: 420)
        ])
        host.didMove(toParent: root)
        isHidden = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(windowScene:model:)") }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === rootViewController?.view ? nil : hit
    }
}

/// When HUB leaves the screen, the panel continues in a floating video-call
/// Picture in Picture window over other apps. It is display only; Point and
/// Stop are in the Live Activity and inside HUB.
@available(iOS 27.0, *)
@MainActor private final class HubScreenPictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    private var controller: AVPictureInPictureController?
    private var observers: [NSObjectProtocol] = []
    init?(source: UIView, model: HubScreenShare) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return nil }
        super.init()
        let call = AVPictureInPictureVideoCallViewController()
        call.preferredContentSize = CGSize(width: 360, height: 200)
        let host = UIHostingController(rootView: HubScreenPanel(model: model, floating: true))
        host.view.backgroundColor = .clear
        call.addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        call.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: call.view.topAnchor), host.view.bottomAnchor.constraint(equalTo: call.view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: call.view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: call.view.trailingAnchor)
        ])
        host.didMove(toParent: call)
        let controller = AVPictureInPictureController(contentSource: .init(activeVideoCallSourceView: source, contentViewController: call))
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.controller = controller
        controller.delegate = self
        let center = NotificationCenter.default
        // iOS opens the window by itself when HUB leaves the screen. If it did
        // not, ask once, and note why it could not.
        observers = [center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.leftHub() }
        }, center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if self?.controller?.isPictureInPictureActive == true { self?.controller?.stopPictureInPicture() }
            }
        }]
    }
    private func leftHub() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let controller = self?.controller, !controller.isPictureInPictureActive,
                  UIApplication.shared.applicationState == .background else { return }
            HubDiagnostics.note("screen", "pip-not-open", controller.isPictureInPicturePossible ? "possible" : "not possible")
            if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
        }
    }
    // Step notes: whether PiP opens on its own with the in-app panel hidden.
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in HubDiagnostics.note("screen", "pip-started") }
    }
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        let detail = String(describing: error)
        Task { @MainActor in HubDiagnostics.note("screen", "pip-failed", detail) }
    }
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
        controller = nil
    }
}

/// The sharing panel: state, the latest words both ways, the assistant's mark.
@available(iOS 27.0, *)
private struct HubScreenPanel: View {
    @ObservedObject var model: HubScreenShare
    let floating: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !model.collapsed || floating {
                if let mark = model.mark {
                    HStack(alignment: .top, spacing: 10) {
                        Image(uiImage: mark).resizable().scaledToFit()
                            .frame(maxWidth: floating ? 120 : 150, maxHeight: floating ? 90 : 120)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        if let note = model.markNote {
                            Text(note).font(.footnote).lineLimit(floating ? 4 : 5)
                        }
                    }
                }
                if let heard = model.captions.heard {
                    Label { Text(heard).lineLimit(2) } icon: { Image(systemName: "person.fill") }
                        .font(.footnote).foregroundStyle(HubWorkspacePalette.muted)
                }
                if let said = model.captions.said {
                    Label { Text(said).lineLimit(floating && model.mark != nil ? 2 : 4) } icon: {
                        Image(systemName: "sparkles").foregroundStyle(HubWorkspacePalette.accent)
                    }.font(.footnote)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: floating ? .infinity : 420, maxHeight: floating ? .infinity : nil, alignment: .topLeading)
        .background(floating ? AnyShapeStyle(HubWorkspacePalette.panel) : AnyShapeStyle(.regularMaterial),
                    in: RoundedRectangle(cornerRadius: floating ? 0 : 20, style: .continuous))
        .overlay {
            if !floating {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(HubWorkspacePalette.accent.opacity(0.35))
            }
        }
        .shadow(color: .black.opacity(floating ? 0 : 0.18), radius: 12, y: 4)
        .animation(.snappy, value: model.collapsed)
        .animation(.snappy, value: model.mark)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(model.sharing ? Color.red : HubWorkspacePalette.muted).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.sharing ? "HUB sees your screen" : "Starting screen sharing…").font(.subheadline.weight(.semibold))
                if !model.phase.isEmpty { Text(model.phase).font(.caption).foregroundStyle(HubWorkspacePalette.muted).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if !floating {
                Button { model.point() } label: {
                    Label("Point", systemImage: "hand.point.up.left").labelStyle(.iconOnly)
                        .frame(width: 36, height: 36).background(HubWorkspacePalette.accent.opacity(0.16), in: Circle())
                }
                .disabled(!model.sharing)
                .accessibilityLabel("Point at something on your screen")
                Button { model.collapsed.toggle() } label: {
                    Image(systemName: model.collapsed ? "chevron.down" : "chevron.up")
                        .frame(width: 36, height: 36).background(HubWorkspacePalette.border.opacity(0.08), in: Circle())
                }
                .accessibilityLabel(model.collapsed ? "Show captions" : "Hide captions")
                Button(role: .destructive) { model.stop() } label: {
                    Image(systemName: "stop.fill").foregroundStyle(.red)
                        .frame(width: 36, height: 36).background(Color.red.opacity(0.14), in: Circle())
                }
                .accessibilityLabel("Stop sharing")
            }
        }
        .buttonStyle(.plain)
    }
}

/// The user circles what they mean on the last frame seen outside HUB.
@available(iOS 27.0, *)
private struct HubScreenPointView: View {
    let image: UIImage
    let send: (UIImage) async -> String?
    let close: () -> Void
    @State private var strokes: [[CGPoint]] = []
    @State private var drawing = false
    @State private var sending = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Cancel", action: close).disabled(sending)
                Spacer()
                Text("Draw around what you mean").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Clear") { strokes = [] }.disabled(strokes.isEmpty || sending)
            }
            .padding(.horizontal)
            GeometryReader { geometry in
                let frame = fitted(in: geometry.size)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: frame.width, height: frame.height)
                    Canvas { canvas, _ in
                        for stroke in strokes where stroke.count > 1 {
                            var path = Path()
                            path.addLines(stroke.map { CGPoint(x: $0.x * frame.width, y: $0.y * frame.height) })
                            canvas.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                            canvas.stroke(path, with: .color(HubWorkspacePalette.accent), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .frame(width: frame.width, height: frame.height)
                }
                .frame(width: frame.width, height: frame.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard !sending else { return }
                    let point = CGPoint(x: min(max(value.location.x / frame.width, 0), 1), y: min(max(value.location.y / frame.height, 0), 1))
                    if drawing, !strokes.isEmpty { strokes[strokes.count - 1].append(point) } else { strokes.append([point]); drawing = true }
                }.onEnded { _ in drawing = false })
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
            Button {
                sending = true; problem = nil
                Task {
                    if let error = await send(rendered()) { problem = error; sending = false } else { close() }
                }
            } label: {
                Text(sending ? "Sending…" : "Send to HUB").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(HubWorkspacePalette.accent)
            .disabled(strokes.isEmpty || sending)
            .padding(.horizontal)
        }
        .padding(.vertical)
        .background(Color.black.ignoresSafeArea())
    }

    private func fitted(in size: CGSize) -> CGSize {
        guard image.size.width > 0, image.size.height > 0 else { return size }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    /// The frame with the user's strokes burned in, as HUB will see it.
    private func rendered() -> UIImage {
        let size = image.size
        let width = max(4, size.width / 90)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            for stroke in strokes where stroke.count > 1 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
                path.lineCapStyle = .round; path.lineJoinStyle = .round
                path.lineWidth = width + 4; UIColor.black.withAlphaComponent(0.55).setStroke(); path.stroke()
                path.lineWidth = width; HubWorkspacePalette.accentUIColor.setStroke(); path.stroke()
            }
        }
    }
}
#endif
