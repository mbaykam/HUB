import SwiftUI
import ARKit
import HubNative

/// The video call: the live camera with HUB's anchored overlays on top.
struct HubCameraCallView: View {
    @ObservedObject var vision: HubCameraVision
    let mute: () -> Void
    let endCall: () -> Void
    let close: () -> Void

    var body: some View {
        ZStack {
            Group {
                if vision.fixture { HubCameraFixtureScene() } else { HubARCameraView(vision: vision) }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            // A tap says "this one".
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle())
                    .onAppear { if vision.fixture { vision.layoutFixture(size: geometry.size) } }
                    .gesture(DragGesture(minimumDistance: 0).onEnded { touch in
                        if hypot(touch.translation.width, touch.translation.height) < 12 { vision.tap(at: touch.location) }
                    })
            }
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel("Camera picture")
            .accessibilityHint("Tap something to show the assistant which one you mean.")
            .accessibilityIdentifier("hub.camera.picture")
            // Under the marks: what is pointed out stays bright.
            shades
            if vision.showMarks { HubSeenMarksLayer(marks: vision.marks, overlays: vision.overlays).ignoresSafeArea() }
            HubCameraOverlayLayer(items: vision.overlays).ignoresSafeArea()
            if let tapped = vision.tapped {
                HubTapRing().position(tapped).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 14) {
                topBar
                Spacer()
                if let hint = vision.hint {
                    Text(hint).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.8)).transition(.opacity)
                }
                if vision.note != nil || !vision.overlays.isEmpty { words }
                controls
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .animation(.easeOut(duration: 0.25), value: vision.note)
            .animation(.easeOut(duration: 0.25), value: vision.hint)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    /// Black from the edges, so the words and buttons need no boxes.
    private var shades: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
            Spacer(minLength: 0)
            // Dark enough from the first of the spoken words on, also over white paper.
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.62), location: 0.34),
                                   .init(color: .black.opacity(0.76), location: 0.6), .init(color: .black.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom).frame(height: 340)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Circle().fill(vision.paused ? HubWorkspacePalette.muted : HubWorkspacePalette.accent).frame(width: 8, height: 8)
                Text(state).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(action: close) { HubRoundIcon(systemName: "chevron.down") }
                .buttonStyle(.hub)
                .accessibilityLabel("Back to the chat")
                .accessibilityHint("Stops sharing the camera. The call continues.")
                .accessibilityIdentifier("hub.camera.close")
                .padding(.trailing, -10)
        }
        .frame(minHeight: 44)
    }

    private var state: String {
        if vision.paused { return String(localized: "Camera paused") }
        guard let voice = vision.voice else { return vision.status }
        return voice.muted ? String(localized: "Muted") : voice.status
    }

    /// The line that goes with the drawing, and the way to wipe both.
    private var words: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(vision.note ?? "").font(.title3.weight(.medium)).multilineTextAlignment(.leading).lineLimit(4)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("hub.camera.note")
            Button { withAnimation { vision.clearOverlays() } } label: { HubRoundIcon(systemName: "xmark") }
                .buttonStyle(.hub)
                .accessibilityLabel("Clear the drawing")
                .accessibilityIdentifier("hub.camera.clear")
                .padding(.trailing, -10)
        }
        .transition(.opacity)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            control(vision.voice?.muted == true ? "mic.slash.fill" : "mic.fill", on: vision.voice?.muted == true,
                    label: vision.voice?.muted == true ? "Unmute" : "Mute", action: mute)
            control(vision.torch ? "flashlight.on.fill" : "flashlight.off.fill", on: vision.torch,
                    label: vision.torch ? "Light off" : "Light on") { vision.toggleTorch() }
            control(vision.showMarks ? "eye.fill" : "eye", on: vision.showMarks,
                    label: vision.showMarks ? "Hide what HUB sees" : "Show what HUB sees") { vision.showMarks.toggle() }
            control(vision.paused ? "play.fill" : "pause.fill", on: vision.paused,
                    label: vision.paused ? "Resume camera" : "Pause camera") { vision.togglePause() }
            Button(action: endCall) {
                Image(systemName: "phone.down.fill").font(.title3.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 60, height: 52)
                    .background(Capsule().fill(Color(red: 0.93, green: 0.25, blue: 0.22)))
            }
            .buttonStyle(.hub)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("End call")
        }
        .padding(.bottom, 4)
    }

    private func control(_ icon: String, on: Bool, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(on ? HubWorkspacePalette.accent : .white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.hub)
        .accessibilityLabel(label)
    }
}

/// Apple's AR camera view; tracking and rendering belong to ARKit.
struct HubARCameraView: UIViewRepresentable {
    let vision: HubCameraVision

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        view.antialiasingMode = .none
        vision.attach(view)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}

/// What the phone recognised, as HUB sees it: a few names on the things
/// themselves, not a box around every find.
struct HubSeenMarksLayer: View {
    let marks: [HubProjectedMark]
    var overlays: [HubProjectedOverlay] = []

    static func names(_ marks: [HubProjectedMark], overlays: [HubProjectedOverlay], size: CGSize) -> [HubCameraNames.Placed] {
        let shown = overlays.filter(\.visible)
        // Clear of the bar at the top and the buttons at the bottom.
        let area = CGRect(x: 8, y: 110, width: max(0, size.width - 16), height: max(0, size.height - 310))
        return HubCameraNames.place(marks.map { .init(id: $0.id, label: $0.label, text: $0.text, box: $0.rect) }, in: area,
            taken: HubCameraOverlayLayer.labels(overlays, size: size).map { HubCameraOverlayLayer.frame($0.text, $0.center) },
            pointed: shown.map(\.point), said: shown.compactMap(\.label))
    }

    var body: some View {
        GeometryReader { geometry in
            let names = Self.names(marks, overlays: overlays, size: geometry.size)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(names, id: \.id) { item in
                    HStack(spacing: 6) {
                        Circle().fill(.white).frame(width: 5, height: 5)
                        Text(item.name).font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(HubCameraInk.paper))
                    .fixedSize()
                    .position(x: item.box.midX, y: item.box.midY)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: names.map(\.id))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A stand-in room for the simulator preview: a router on a desk with its
/// power light, ports and reset hole, a power adapter, a socket and a note.
struct HubCameraFixtureScene: View {
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.15, blue: 0.13), Color(red: 0.08, green: 0.07, blue: 0.08)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color(red: 1, green: 0.78, blue: 0.5).opacity(0.38), .clear], center: UnitPoint(x: 0.86, y: 0.08), startRadius: 0, endRadius: 380)
                LinearGradient(colors: [Color(red: 0.36, green: 0.26, blue: 0.2), Color(red: 0.22, green: 0.16, blue: 0.12)], startPoint: .top, endPoint: .bottom)
                    .frame(width: w, height: h * 0.448).offset(y: h * 0.552)
                Path { path in
                    path.move(to: CGPoint(x: 0.262 * w, y: 0.657 * h))
                    path.addCurve(to: CGPoint(x: 0.234 * w, y: 0.46 * h), control1: CGPoint(x: 0.28 * w, y: 0.587 * h), control2: CGPoint(x: 0.153 * w, y: 0.516 * h))
                }
                .stroke(Color(white: 0.1), lineWidth: 5)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.74)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 0.56 * w, height: 0.108 * h).offset(x: 0.178 * w, y: 0.352 * h)
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 12)
                Circle().fill(Color(red: 0.36, green: 1, blue: 0.54)).frame(width: 8, height: 8)
                    .shadow(color: Color(red: 0.36, green: 1, blue: 0.54), radius: 5)
                    .offset(x: 0.249 * w - 4, y: 0.383 * h - 4)
                Circle().fill(Color(white: 0.13)).frame(width: 8, height: 8).offset(x: 0.219 * w - 4, y: 0.447 * h - 4)
                ForEach(0..<5) { index in
                    RoundedRectangle(cornerRadius: 3).fill(index == 4 ? Color(red: 0.96, green: 0.82, blue: 0) : Color(white: 0.2))
                        .frame(width: 18, height: 12)
                        .offset(x: (0.328 + 0.0713 * CGFloat(index)) * w - 9, y: 0.437 * h - 6)
                }
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 0.168 * w, height: 0.047 * h).offset(x: 0.178 * w, y: 0.657 * h)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.8)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 0.142 * w, height: 0.066 * h).offset(x: 0.758 * w, y: 0.469 * h)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Router setup").font(.system(size: 13, weight: .semibold))
                    Text("Wi-Fi: HUB-Home").font(.system(size: 13))
                }
                .foregroundStyle(Color(white: 0.2))
                .padding(12)
                .frame(width: 0.356 * w, height: 0.113 * h, alignment: .topLeading)
                .background(Color(red: 0.95, green: 0.93, blue: 0.87), in: RoundedRectangle(cornerRadius: 4))
                .rotationEffect(.degrees(-4))
                .offset(x: 0.545 * w, y: 0.702 * h)
            }
        }
    }
}