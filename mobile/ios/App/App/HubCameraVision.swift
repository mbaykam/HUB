import SwiftUI
import UIKit
import ARKit
import AVFoundation
import Vision
import HubNative

/// A recognised thing as drawn this display frame, for "Show what HUB sees".
struct HubProjectedMark: Identifiable, Equatable {
    let id: Int
    let label: String
    var text: String? = nil
    let rect: CGRect
}

/// The live camera of a video call. Apple's AR tracking keeps every number
/// and overlay attached to the real place; Apple's on-device vision finds
/// text, panels, objects and the user's fingertip. About once a second a
/// marked snapshot goes to HUB, which shows the model only what it asks for.
@MainActor
final class HubCameraVision: NSObject, ObservableObject, ARSessionDelegate {
    @Published private(set) var overlays: [HubProjectedOverlay] = []
    @Published private(set) var marks: [HubProjectedMark] = []
    @Published private(set) var note: String?
    @Published private(set) var status = "Starting the camera…"
    @Published private(set) var hint: String?
    @Published private(set) var paused = false
    @Published var showMarks = false
    @Published private(set) var torch = false
    /// Where the user tapped to say "this one".
    @Published private(set) var tapped: CGPoint?
    @Published var voice: HubVoiceCallSummary?

    let fixture: Bool
    private let context: HubVoiceAttachmentContext?
    private var live: HubLiveScreenSharing?
    private let room = HubCameraRoom()
    private lazy var pins = HubCameraPins(room: room)
    private var known: [Int: Known] = [:]
    private var poses: [UUID: Look] = [:]
    private var poseOrder: [UUID] = []
    private var lastShareStart = Date.distantPast
    private var sequences: [Int: Look] = [:]
    private var applied: String?
    private var timer: Timer?
    private var link: CADisplayLink?
    private var detecting = false
    private var lastUpload = Date.distantPast
    private var shareID = UUID()
    private var fixtureItems: [HubProjectedOverlay] = []
    private var fixtureSize = CGSize.zero

    private struct Known {
        let id: Int
        let kind: Int
        var label: String
        var text: String?
        var world: simd_float3
        var size: CGSize
        var seen: Date
    }

    /// An uploaded picture: where the camera was and what was numbered on it.
    private struct Look {
        let pose: HubCameraPose
        let marks: [HubVisionScene.Mark]
    }

    struct Detection: Sendable {
        let box: CGRect
        let label: String
        let text: String?
        let kind: Int // 0 text, 1 panel, 2 object, 3 fingertip
    }
    /// A place the user tapped; nothing the phone recognises by itself.
    private static let tapKind = 4

    init(context: HubVoiceAttachmentContext?, fixture: Bool = false) {
        self.context = context
        self.fixture = fixture
        super.init()
        guard let context, !fixture else {
            status = fixture ? "Camera preview" : "Start a voice call to share the camera."
            if fixture { note = "Plug the cable into the yellow WAN port" }
            return
        }
        let sharing = HubLiveScreenSharing(consent: { id, start in
            try await context.voiceAPI.screenConsent(callId: context.callID, shareID: id, start: start)
        }, upload: { [weak self] id, sequence, frame in
            let status = try await context.voiceAPI.cameraFrame(callId: context.callID, shareID: id, sequence: sequence, frame: frame)
            await self?.received(status, frame: frame.id, sequence: sequence)
        }, owned: context.stillOwned)
        sharing.changed = { [weak self] in self?.status = self?.live?.status ?? "" }
        live = sharing
    }

    // MARK: Lifecycle

    func attach(_ view: ARSCNView) {
        room.view = view
        view.session.delegate = self
        start()
    }

    func start() {
        guard !fixture else { return }
        guard ARWorldTrackingConfiguration.isSupported else {
            status = "The live camera needs an iPhone with motion tracking."
            return
        }
        guard let view = room.view else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { configuration.frameSemantics.insert(.sceneDepth) }
        if !paused { pins.reset(); known = [:] }
        view.session.run(configuration, options: paused ? [] : [.resetTracking, .removeExistingAnchors])
        paused = false
        shareID = UUID()
        lastShareStart = Date()
        live?.beginAfterSystemConsent(shareID)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    /// Stops sharing; the camera view stays for a moment while it closes.
    func stop() {
        timer?.invalidate(); timer = nil
        link?.invalidate(); link = nil
        live?.stop()
        light(false)
        room.view?.session.pause()
    }

    func togglePause() {
        if paused { start(); return }
        paused = true
        timer?.invalidate(); timer = nil
        live?.stop()
        light(false)
        room.view?.session.pause()
        status = "Camera paused. HUB no longer receives frames."
    }

    func clearOverlays() {
        pins.clear()
        note = nil
        overlays = []
        if fixture { layoutMoreFixture() }
    }

    func toggleTorch() { light(!torch) }

    private func light(_ on: Bool) {
        guard on != torch else { return }
        if fixture { torch = on; return }
        var camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        if #available(iOS 16.0, *) { camera = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera ?? camera }
        guard let camera, camera.hasTorch, (try? camera.lockForConfiguration()) != nil else { return }
        camera.torchMode = on ? .on : .off
        camera.unlockForConfiguration()
        torch = on
    }

    /// "This one": the assistant finds it on the next picture as a mark of its own.
    func tap(at point: CGPoint) {
        guard !paused else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard !fixture else { tapped = point; return }
        known = known.filter { $0.value.kind != Self.tapKind }
        guard let world = room.place(at: point), let id = (1...99).first(where: { known[$0] == nil }) else { return }
        known[id] = Known(id: id, kind: Self.tapKind, label: "The user taps here", text: nil, world: world, size: CGSize(width: 64, height: 64), seen: Date())
        tapped = point
    }

    // MARK: Seeing

    private func tick() {
        guard !detecting, !paused, let view = room.view, view.bounds.width > 0, let frame = room.frame, let pose = room.pose() else { return }
        if case .notAvailable = frame.camera.trackingState { return }
        let size = view.bounds.size
        // The camera is still on screen, so a share that ended after a long
        // network gap starts again.
        if let live, !live.active, context?.stillOwned() == true, Date().timeIntervalSince(lastShareStart) > 5 {
            lastShareStart = Date(); shareID = UUID(); live.beginAfterSystemConsent(shareID)
        }
        // What the user sees, so the model's coordinates are screen coordinates.
        guard let image = view.snapshot().cgImage else { return }
        let capturedAt = Date()
        let upload = live?.active == true && capturedAt.timeIntervalSince(lastUpload) >= 1
        detecting = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = HubCameraVision.detect(image)
            await self?.detected(found, pose: pose, image: image, size: size, upload: upload, capturedAt: capturedAt)
        }
    }

    private func detected(_ found: [Detection], pose: HubCameraPose, image: CGImage, size: CGSize, upload: Bool, capturedAt: Date) {
        detecting = false
        guard room.view != nil, !paused else { return }
        let now = Date()
        var claimed = Set<Int>()
        // What a pin follows is where the pin is.
        let held = pins.marks
        for mark in held { if let world = pins.world(ofMark: mark) { known[mark]?.world = world } }
        pins.recognise(found.map { ($0.box, $0.label, $0.text) }, pose: pose)
        for detection in found {
            let rect = CGRect(x: detection.box.minX * size.width, y: detection.box.minY * size.height,
                              width: detection.box.width * size.width, height: detection.box.height * size.height)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let reach = rect.insetBy(dx: -max(14, rect.width * 0.3), dy: -max(14, rect.height * 0.3))
            let match = known.values
                .filter { !claimed.contains($0.id) && $0.kind == detection.kind }
                .compactMap { item in room.point(item.world).map { (item, $0) } }
                .filter { reach.contains($0.1) }
                .min { hypot($0.1.x - center.x, $0.1.y - center.y) < hypot($1.1.x - center.x, $1.1.y - center.y) }
            if let match {
                let item = match.0
                var updated = item
                if !held.contains(item.id), let world = room.place(at: center) { updated.world = simd_mix(item.world, world, simd_float3(repeating: 0.35)) }
                updated.size = rect.size; updated.seen = now; updated.label = detection.label
                if let text = detection.text { updated.text = text }
                known[item.id] = updated
                claimed.insert(item.id)
            } else if let world = room.place(at: center), let id = (1...99).first(where: { known[$0] == nil }) {
                known[id] = Known(id: id, kind: detection.kind, label: detection.label, text: detection.text, world: world, size: rect.size, seen: now)
                claimed.insert(id)
            }
        }
        // Forget what has been gone a while, unless an overlay is pinned to it.
        known = known.filter { now.timeIntervalSince($0.value.seen) < ($0.value.kind == Self.tapKind ? 20 : 8) || held.contains($0.key) }
        guard upload else { return }
        lastUpload = now
        let scene = visibleScene(size: size, now: now)
        let id = UUID()
        poses[id] = Look(pose: pose, marks: scene.marks)
        poseOrder.append(id)
        while poseOrder.count > 12 { poses.removeValue(forKey: poseOrder.removeFirst()) }
        Task.detached(priority: .utility) { [weak self] in
            guard let rendered = HubCameraVision.render(image, marks: scene.marks) else { return }
            let frame = HubScreenFrame(id: id, jpeg: rendered.jpeg, capturedAt: capturedAt, width: rendered.width, height: rendered.height, scene: scene)
            await self?.live?.offer(frame)
        }
    }

    /// The numbered things in view right now, as fractions of the screen.
    private func visibleScene(size: CGSize, now: Date) -> HubVisionScene {
        let bounds = CGRect(origin: .zero, size: size)
        // What the user tapped comes first, so it is never one too many.
        let order = known.values.sorted { ($0.kind == Self.tapKind ? 0 : $0.id) < ($1.kind == Self.tapKind ? 0 : $1.id) }
        let marks: [HubVisionScene.Mark] = order.compactMap { item in
            guard now.timeIntervalSince(item.seen) < (item.kind == Self.tapKind ? 20 : 2.5), let point = room.point(item.world), bounds.contains(point) else { return nil }
            let rect = CGRect(x: point.x - item.size.width / 2, y: point.y - item.size.height / 2, width: item.size.width, height: item.size.height)
                .intersection(bounds)
            guard !rect.isNull, rect.width > 2, rect.height > 2 else { return nil }
            return .init(id: item.id, label: item.label, text: item.text,
                         x: rect.minX / size.width, y: rect.minY / size.height, width: rect.width / size.width, height: rect.height / size.height)
        }
        return HubVisionScene(marks: Array(marks.prefix(20)))
    }

    private func received(_ status: HubScreenStatus, frame: UUID, sequence: Int) {
        if let pose = poses.removeValue(forKey: frame) {
            sequences[sequence] = pose
            if sequences.count > 30, let oldest = sequences.keys.min() { sequences.removeValue(forKey: oldest) }
        }
        guard let overlay = status.overlay, overlay.id != applied else { return }
        applied = overlay.id
        apply(overlay)
    }

    // MARK: Overlays

    private func apply(_ overlay: HubCameraOverlay) {
        note = overlay.note.isEmpty ? (overlay.drawable.isEmpty ? nil : note) : overlay.note
        if overlay.drawable.isEmpty && overlay.clear { note = nil }
        let look = sequences[overlay.sequence]
        pins.add(overlay, pose: look?.pose, marks: look?.marks ?? []) { mark in
            known[mark].map { HubCameraPins.Thing(world: $0.world, size: $0.size, label: $0.label, text: $0.text) }
        }
        if !overlay.drawable.isEmpty {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            // It answered what the user tapped at.
            known = known.filter { $0.value.kind != Self.tapKind || pins.marks.contains($0.key) }
        }
    }

    /// Everything where it is for this display frame.
    @objc private func step() {
        guard let view = room.view, view.bounds.width > 0, let frame = room.frame else { return }
        if live?.active == true { pins.see(frame) }
        let drawn = pins.project()
        if drawn != overlays { overlays = drawn }
        let now = Date(), bounds = CGRect(origin: .zero, size: view.bounds.size)
        let spot = known.values.first { $0.kind == Self.tapKind && !pins.marks.contains($0.id) && now.timeIntervalSince($0.seen) < 20 }.flatMap { room.point($0.world) }
        if spot != tapped { tapped = spot }
        if showMarks {
            marks = known.values.sorted { $0.id < $1.id }.compactMap { item in
                guard item.kind != Self.tapKind, now.timeIntervalSince(item.seen) < 2.5, let point = room.point(item.world), bounds.contains(point) else { return nil }
                return HubProjectedMark(id: item.id, label: item.label, text: item.text,
                                        rect: CGRect(x: point.x - item.size.width / 2, y: point.y - item.size.height / 2, width: item.size.width, height: item.size.height))
            }
        } else if !marks.isEmpty { marks = [] }
    }

    // MARK: ARSessionDelegate

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let text: String?
        switch camera.trackingState {
        case .normal: text = nil
        case .notAvailable: text = "Camera tracking is unavailable."
        case .limited(.initializing): text = "Move your phone slowly to get started."
        case .limited(.excessiveMotion): text = "Move a little slower."
        case .limited(.insufficientFeatures): text = "Point at something with more light or detail."
        case .limited(.relocalizing): text = "Finding your place again…"
        case .limited: text = "Move your phone slowly."
        }
        Task { @MainActor in self.hint = text }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.hint = "The camera was interrupted." }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in self.hint = nil }
    }

    // MARK: On-device vision (off the main thread)

    nonisolated static func detect(_ full: CGImage) -> [Detection] {
        let image = scaled(full, longest: 960) ?? full
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        text.minimumTextHeight = 0.018
        let panels = VNDetectRectanglesRequest()
        panels.maximumObservations = 4
        panels.minimumConfidence = 0.75
        panels.minimumSize = 0.12
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 1
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try? handler.perform([text, panels, objects, hands])
        // Vision's boxes start at the bottom left; the screen's at the top left.
        func flip(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height) }
        var found: [Detection] = []
        let lines = (text.results ?? []).sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        for line in lines.prefix(8) {
            guard let words = line.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines), words.count >= 2 else { continue }
            found.append(Detection(box: flip(line.boundingBox), label: "Text", text: String(words.prefix(80)), kind: 0))
        }
        var regions: [(CGRect, Int)] = (panels.results ?? []).map { (flip($0.boundingBox), 1) }
        if let saliency = objects.results?.first {
            regions += (saliency.salientObjects ?? []).prefix(4).map { (flip($0.boundingBox), 2) }
        }
        for (box, kind) in regions {
            let classify = VNClassifyImageRequest()
            classify.regionOfInterest = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([classify])
            let name = classify.results?.first(where: { $0.confidence > 0.25 })?.identifier.replacingOccurrences(of: "_", with: " ")
            let label = name.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? (kind == 1 ? "Panel" : "Object")
            found.append(Detection(box: box, label: label, text: nil, kind: kind))
        }
        if let hand = hands.results?.first, let tip = try? hand.recognizedPoint(.indexTip), tip.confidence > 0.5 {
            let point = CGPoint(x: tip.location.x, y: 1 - tip.location.y)
            found.append(Detection(box: CGRect(x: point.x - 0.03, y: point.y - 0.02, width: 0.06, height: 0.04), label: "Fingertip", text: nil, kind: 3))
        }
        return found
    }

    nonisolated static func scaled(_ image: CGImage, longest: CGFloat) -> CGImage? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let factor = min(1, longest / max(width, height))
        let size = CGSize(width: (width * factor).rounded(), height: (height * factor).rounded())
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage()
    }

    /// The frame HUB receives: what the user sees, with each recognised thing
    /// numbered and a faint 5x5 grid (columns A-E, rows 1-5) for everything else.
    nonisolated static func render(_ image: CGImage, marks: [HubVisionScene.Mark]) -> (jpeg: Data, width: Int, height: Int)? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let factor = min(1, 1600 / max(width, height))
        let size = CGSize(width: (width * factor).rounded(), height: (height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            let unit = max(size.width, size.height) / 1600
            // The grid: faint quarter lines and edge labels.
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.22).cgColor)
            context.setLineWidth(1.5 * unit)
            for index in 1...4 {
                let x = size.width * CGFloat(index) / 5, y = size.height * CGFloat(index) / 5
                context.move(to: CGPoint(x: x, y: 0)); context.addLine(to: CGPoint(x: x, y: size.height))
                context.move(to: CGPoint(x: 0, y: y)); context.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.strokePath()
            let gridFont = UIFont.systemFont(ofSize: 22 * unit, weight: .bold)
            for (index, letter) in ["A", "B", "C", "D", "E"].enumerated() {
                Self.tag(letter, at: CGPoint(x: size.width * (CGFloat(index) + 0.5) / 5, y: 22 * unit), font: gridFont, fill: UIColor.black.withAlphaComponent(0.55))
                Self.tag("\(index + 1)", at: CGPoint(x: 22 * unit, y: size.height * (CGFloat(index) + 0.5) / 5), font: gridFont, fill: UIColor.black.withAlphaComponent(0.55))
            }
            // Numbered marks: a thin outline and a bright badge.
            let badgeFont = UIFont.systemFont(ofSize: 26 * unit, weight: .heavy)
            for mark in marks {
                // The outline sits just outside the thing and the number above its
                // corner, so neither hides the text or detail being marked.
                let box = CGRect(x: mark.x * size.width, y: mark.y * size.height, width: mark.width * size.width, height: mark.height * size.height)
                    .insetBy(dx: -4 * unit, dy: -4 * unit)
                let outline = UIBezierPath(roundedRect: box, cornerRadius: 8 * unit)
                outline.lineWidth = 3 * unit
                UIColor.black.withAlphaComponent(0.5).setStroke(); outline.stroke()
                outline.lineWidth = 1.8 * unit
                UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1).setStroke(); outline.stroke()
                let badge = 26 * unit, anchor: CGPoint
                if box.height < badge * 2 {
                    // A line of text: the number goes beside it, never on the line above.
                    let left = box.minX - badge * 0.8
                    anchor = CGPoint(x: left > badge ? left : min(size.width - badge, box.maxX + badge * 0.8), y: box.midY)
                } else {
                    let above = box.minY - 18 * unit
                    anchor = CGPoint(x: min(size.width - 24 * unit, max(24 * unit, box.minX + 14 * unit)),
                                     y: above > 24 * unit ? above : min(size.height - 24 * unit, box.maxY + 18 * unit))
                }
                Self.tag("\(mark.id)", at: anchor, font: badgeFont, fill: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), color: .black)
            }
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.6) else { return nil }
        return (jpeg, Int(size.width), Int(size.height))
    }

    nonisolated private static func tag(_ text: String, at center: CGPoint, font: UIFont, fill: UIColor, color: UIColor = .white) {
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let measured = label.size()
        let side = max(measured.width + font.pointSize * 0.6, measured.height + font.pointSize * 0.2)
        let rect = CGRect(x: center.x - side / 2, y: center.y - (measured.height + font.pointSize * 0.2) / 2, width: side, height: measured.height + font.pointSize * 0.2)
        fill.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
        label.draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
    }

    // MARK: Simulator preview

    /// Every overlay style laid out over a stand-in scene, so the design can
    /// be reviewed without a camera.
    func layoutFixture(size: CGSize) {
        guard fixture, fixtureItems.isEmpty, size.width > 0 else { return }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
        func item(_ id: String, _ style: HubCameraOverlay.Style, _ point: CGPoint, label: String?, step: Int? = nil, rect: CGRect? = nil, radius: CGFloat = 30) -> HubProjectedOverlay {
            HubProjectedOverlay(id: id, style: style, label: label, step: step, point: point, rect: rect, radius: radius, visible: true,
                                edgePoint: point, edgeAngle: 0)
        }
        // Positions match HubCameraFixtureScene: router, power light, WAN port, reset hole.
        let router = CGRect(x: 0.178 * size.width, y: 0.352 * size.height, width: 0.56 * size.width, height: 0.108 * size.height)
        let away = CGPoint(x: -0.66 * size.width, y: 0.61 * size.height)
        let pointer = HubCameraPins.edge(toward: away, ahead: true, in: size)
        fixtureItems = [
            item("router", .box, CGPoint(x: router.midX, y: router.midY), label: "Router", rect: router.insetBy(dx: -6, dy: -6)),
            item("wan", .arrow, at(0.613, 0.437), label: "WAN port"),
            item("light", .label, at(0.249, 0.383), label: "Power light"),
            item("reset", .circle, at(0.219, 0.447), label: "Reset button", radius: 16),
            HubProjectedOverlay(id: "modem", style: .circle, label: "Modem", step: nil, point: away, rect: nil, radius: 30, visible: false,
                                edgePoint: pointer.point, edgeAngle: pointer.angle),
        ]
        overlays = fixtureItems
        fixtureSize = size
        note = "Plug the cable into the yellow WAN port. The power light should turn white."
        marks = [HubProjectedMark(id: 1, label: "Router", rect: router),
                 HubProjectedMark(id: 2, label: "Socket", rect: CGRect(x: 0.758 * size.width, y: 0.469 * size.height, width: 0.142 * size.width, height: 0.066 * size.height)),
                 HubProjectedMark(id: 3, label: "Adapter", rect: CGRect(x: 0.178 * size.width, y: 0.657 * size.height, width: 0.168 * size.width, height: 0.047 * size.height))]
    }

    /// The other shapes, on the same stand-in scene.
    private func layoutMoreFixture() {
        let size = fixtureSize
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
        func item(_ id: String, _ style: HubCameraOverlay.Style, _ point: CGPoint, label: String? = nil, text: String? = nil, step: Int? = nil, line: [CGPoint] = []) -> HubProjectedOverlay {
            HubProjectedOverlay(id: id, style: style, label: label, step: step, text: text, point: point, line: line, radius: 22, visible: true, edgePoint: point, edgeAngle: 0)
        }
        overlays = [
            item("card", .text, at(0.45, 0.352), label: "Router", text: "Hold the small button for 10 seconds until the light blinks."),
            item("one", .step, at(0.262, 0.68), step: 1),
            item("way", .path, at(0.55, 0.6), label: "Into this socket", line: [at(0.31, 0.665), at(0.5, 0.63), at(0.72, 0.6), at(0.825, 0.545)]),
            item("wrong", .cross, at(0.399, 0.437), label: "Not this port"),
            item("paper", .area, at(0.72, 0.76), label: "Your Wi-Fi name", line: [at(0.535, 0.712), at(0.888, 0.69), at(0.912, 0.803), at(0.558, 0.827)]),
        ]
        note = "First the adapter into the socket, then the button."
        marks = []
    }
}
