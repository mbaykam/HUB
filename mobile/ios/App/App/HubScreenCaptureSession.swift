#if canImport(ScreenCaptureKit)
import UIKit
import ScreenCaptureKit
import CoreImage
import ImageIO
import HubNative

/// The newest picture of the screen, turned into a JPEG about once a second.
/// iOS sends pictures only while the screen changes, so the last one of a
/// movement is kept here until its turn instead of being dropped: otherwise
/// HUB would go on seeing the middle of a page change.
private final class HubScreenJPEGEncoder: @unchecked Sendable {
    enum Turn { case picture(Data, Date), unchanged, nothing }
    private let lock = NSLock()
    private let context = CIContext()
    private var waiting: (pixels: CVPixelBuffer, at: Date)?
    private var visible = false
    func reset() { lock.lock(); waiting = nil; visible = false; lock.unlock() }
    /// The screen went blank or iOS paused the capture: nothing to show.
    func hide() { reset() }
    func receive(_ pixels: CVPixelBuffer, at: Date) { lock.lock(); waiting = (pixels, at); visible = true; lock.unlock() }
    /// Call from the capture queue only, about once a second.
    func turn() -> Turn {
        lock.lock(); let next = waiting; waiting = nil; let visible = self.visible; lock.unlock()
        guard let next else { return visible ? .unchanged : .nothing }
        guard let jpeg = encode(next.pixels) else { return .nothing }
        // No newer picture has come since, so this one is still on screen.
        return .picture(jpeg, max(next.at, Date().addingTimeInterval(-1)))
    }
    private func encode(_ pixels: CVPixelBuffer) -> Data? {
        let image = CIImage(cvPixelBuffer: pixels)
        guard image.extent.width > 0, image.extent.height > 0 else { return nil }
        // Large enough for small text on a phone screen.
        let scale = min(1, 1900 / max(image.extent.width, image.extent.height))
        let sized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return context.jpegRepresentation(of: sized, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [quality: 0.7])
    }
}

/// Native-only adapter. Its caller supplies an owned voice context; only Apple's
/// picker grants capture. It neither uploads frames nor adds audio inputs.
@available(iOS 27.0, *)
@MainActor final class HubScreenCaptureSession: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let context: HubVoiceAttachmentContext
    private let owner: HubScreenOwner
    private let frames = HubScreenFrames()
    private var stream: SCStream?
    private var generation: UUID?
    private var pickerEpoch = UUID()
    private var observing = false
    private var lockObserver: NSObjectProtocol?
    private var turns: Timer?
    private var turning = false
    private var lastOffer = Date.distantPast
    private let queue = DispatchQueue(label: "hub.screen.video", qos: .userInitiated)
    private nonisolated let encoder = HubScreenJPEGEncoder()
    private(set) var status = "Screen sharing is off."
    var changed: (() -> Void)?
    var frameReady: ((HubScreenFrame) -> Void)?
    /// Capture ended: the picker was cancelled, iOS stopped it, or stop() ran.
    var ended: (() -> Void)?
    var consentID: UUID? { stream != nil ? generation : nil }
    init(context: HubVoiceAttachmentContext) throws {
        self.context = context
        owner = try HubScreenOwner(server: context.server, sessionID: context.sessionID, callID: context.callID)
        super.init()
        lockObserver = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }
    deinit { if let lockObserver { NotificationCenter.default.removeObserver(lockObserver) } }
    private func update(_ value: String) { status = value; changed?() }
    func presentSystemPicker() {
        guard context.stillOwned(), UIApplication.shared.isProtectedDataAvailable else {
            HubDiagnostics.note("screen", "picker-blocked", context.stillOwned() ? "device locked" : "call not owned")
            update("Unlock this iPhone and connect voice first."); return
        }
        HubDiagnostics.note("screen", "picker-shown")
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.showsMicrophoneControl = false; configuration.showsCameraControl = false
        picker.defaultConfiguration = configuration
        if !observing { picker.add(self); observing = true }
        picker.isActive = true
        update("Choose what to share.")
        picker.present()
    }
    func stop() {
        pickerEpoch = UUID()
        turns?.invalidate(); turns = nil; encoder.reset()
        let old = stream; stream = nil
        if let generation { Task { await frames.stop(generation: generation) } }
        generation = nil
        if observing { SCContentSharingPicker.shared.remove(self); SCContentSharingPicker.shared.isActive = false; observing = false }
        if let old { Task { try? await old.stopCapture() } }
        update("Screen sharing is off. The call goes on.")
        ended?()
    }
    func snapshotForExplicitReview() async throws -> HubScreenFrame {
        guard context.stillOwned(), let generation, stream != nil else { stop(); throw HubAttachmentError.callEnded }
        return try await frames.snapshot(generation: generation, owner: owner)
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in HubDiagnostics.note("screen", "picker-cancelled"); if self.stream == nil { self.stop() } }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        let text = String(describing: error)
        Task { @MainActor in HubDiagnostics.note("screen", "picker-failed", text); self.stop(); self.update("Screen sharing could not start. Retry the system picker.") }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.context.stillOwned() else { self.stop(); return }
            let epoch = UUID(); self.pickerEpoch = epoch
            let old = self.stream; self.stream = nil
            if let generation = self.generation { await self.frames.stop(generation: generation) }
            guard self.pickerEpoch == epoch else { return }
            self.generation = nil
            if let old { try? await old.stopCapture() }
            guard self.pickerEpoch == epoch, self.context.stillOwned() else { return }
            do {
                // iOS owns stream pacing and size, and records no sound unless
                // asked to. macOS-only settings must not be used here.
                let active = SCStream(filter: filter, configuration: SCStreamConfiguration(), delegate: self)
                self.encoder.reset()
                try active.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                let generation = await self.frames.beginAfterSystemConsent(owner: self.owner)
                guard self.pickerEpoch == epoch else { await self.frames.stop(generation: generation); return }
                self.generation = generation
                self.stream = active
                try await active.startCapture()
                guard self.pickerEpoch == epoch else { try? await active.stopCapture(); return }
                guard self.stream === active, self.context.stillOwned() else { self.stop(); return }
                self.startTurns()
                self.update("Sharing your screen.")
            } catch {
                let code = (error as NSError).code
                HubDiagnostics.note("screen", "capture-failed", "code \(code)")
                guard self.pickerEpoch == epoch else { return }
                self.stop(); self.update("Screen sharing could not start. Try again; the call goes on.")
            }
        }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let code = (error as NSError).code
        Task { @MainActor in
            HubDiagnostics.note("screen", "stopped-by-ios", "code \(code)")
            if self.stream === stream { self.stop() }
        }
    }
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(buffer) else { return }
        if let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
           let raw = info[.status] as? Int, let state = SCFrameStatus(rawValue: raw), state == .blank || state == .suspended || state == .stopped {
            encoder.hide(); return
        }
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        // Keep the picture's real age if this callback came late.
        let hostClock = CMClockGetHostTimeClock()
        var timestamp = CMSampleBufferGetPresentationTimeStamp(buffer)
        if let clock = stream.synchronizationClock { timestamp = CMSyncConvertTime(timestamp, from: clock, to: hostClock) }
        let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(hostClock), timestamp))
        let age = elapsed.isFinite && elapsed >= 0 && elapsed < 60 ? elapsed : 0
        encoder.receive(pixels, at: Date().addingTimeInterval(-age))
    }

    private func startTurns() {
        turns?.invalidate()
        turns = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.takeTurn() }
        }
    }
    private func takeTurn() {
        guard !turning, let generation, stream != nil else { return }
        guard context.stillOwned() else { stop(); return }
        turning = true
        let encoder = self.encoder
        queue.async { [weak self] in
            let turn = encoder.turn()
            Task { @MainActor in await self?.offer(turn, generation: generation) }
        }
    }
    private func offer(_ turn: HubScreenJPEGEncoder.Turn, generation: UUID) async {
        defer { turning = false }
        guard self.generation == generation, stream != nil else { return }
        let frame: HubScreenFrame
        do {
            switch turn {
            case .nothing: return
            case .picture(let jpeg, let at):
                try await frames.accept(jpeg: jpeg, generation: generation, capturedAt: at)
                frame = try await frames.snapshot(generation: generation, owner: owner)
            case .unchanged:
                // A still screen gives no new pictures; HUB forgets one after
                // five seconds unless it hears that nothing has changed.
                guard Date().timeIntervalSince(lastOffer) >= 1.9 else { return }
                frame = try await frames.refresh(generation: generation, owner: owner)
            }
        } catch { return } // One unusable picture; the next turn brings another.
        guard self.generation == generation, stream != nil, context.stillOwned() else { return }
        lastOffer = Date()
        frameReady?(frame)
    }
}
#endif
