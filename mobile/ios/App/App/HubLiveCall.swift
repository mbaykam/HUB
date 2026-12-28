import SwiftUI
import UIKit
import HubNative

/// The running call for a page that lies over Home and its call bar, such as
/// the PC on the whole phone.
@MainActor
final class HubLiveCall: ObservableObject {
    static let shared = HubLiveCall()
    @Published var call: HubVoiceCallSummary?
    /// Why a call that was started over such a page did not begin.
    @Published var trouble: String?
    var start: () -> Void = {}
    var mute: () -> Void = {}
    var end: () -> Void = {}
}

/// The call while the PC is watched: what is said, how long it lasts, mute and
/// end. Without a call it is one button that starts one and stays here.
@MainActor
struct HubLiveCallControls: View {
    @ObservedObject private var live = HubLiveCall.shared
    @State private var ending = false

    var body: some View {
        if let call = live.call {
            HStack(spacing: 0) {
                Image(systemName: call.muted ? "mic.slash" : call.waitingForName ? "ear" : "waveform")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(call.muted ? HubTint.warm : HubWorkspacePalette.accent)
                    .symbolEffectPulse(active: !call.muted && !call.waitingForName)
                    .frame(width: 24).padding(.trailing, 8)
                    .accessibilityHidden(true)
                Text(call.state).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("hub.live.call.state")
                Button { live.mute() } label: {
                    Image(systemName: call.muted ? "mic.slash.fill" : "mic")
                        .foregroundStyle(call.muted ? HubTint.warm : HubWorkspacePalette.icon).frame(width: 44, height: 48)
                }
                .accessibilityLabel(call.muted ? "Unmute" : "Mute")
                .accessibilityIdentifier("hub.live.call.mute")
                Button { ending = true } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(.white)
                        .frame(width: 44, height: 36)
                        .background(Capsule().fill(Color(uiColor: HubThemeSettings.rgb(0xFF4B46))))
                        .frame(height: 48)
                }
                .accessibilityLabel("End voice call")
                .accessibilityIdentifier("hub.live.call.end")
            }
            .buttonStyle(.hub)
            .padding(.leading, 14).padding(.trailing, 6)
            .hubGlass(Capsule())
            .alert("End the voice call?", isPresented: $ending) {
                Button("Keep talking", role: .cancel) {}
                Button("End call", role: .destructive) { live.end() }
            } message: { Text("The conversation stays in your chats.") }
        } else {
            Button { live.start() } label: {
                Label("Talk", systemImage: "waveform").font(.headline).padding(.horizontal, 20).frame(minHeight: 48)
            }
            .buttonStyle(.hub)
            .hubGlass(Capsule())
            .accessibilityLabel("Start a voice call")
            .accessibilityHint("Tell the assistant what to do on the PC and watch it work here")
            .accessibilityIdentifier("hub.live.call.start")
        }
    }
}

/// The words of the call over the PC's picture, as they are spoken.
@MainActor
struct HubLiveCallWords: View {
    @ObservedObject private var live = HubLiveCall.shared

    var body: some View {
        if let call = live.call, let words = words(call) {
            Text(words)
                .font(.body.weight(.medium)).lineLimit(3).truncationMode(.head)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: 520)
                .padding(.horizontal, 24)
                .animation(nil, value: call)
                .allowsHitTesting(false)
                .accessibilityIdentifier("hub.live.call.words")
        }
    }

    private func words(_ call: HubVoiceCallSummary) -> String? {
        if !call.hearing.isEmpty { return call.hearing }
        if !call.saying.isEmpty { return call.saying }
        if call.muted { return nil }
        if call.waitingForName { return String(localized: "Say “\(call.wakeName)” to talk") }
        return call.message ?? (call.startedAt == nil ? nil : String(localized: "Say what to do on the PC"))
    }
}

/// What the assistant is doing on the PC at this moment.
@MainActor
struct HubLiveStepLine: View {
    let work: HubLiveWork

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(HubWorkspacePalette.accent).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(work.text).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 14).frame(minHeight: 36)
        .background(Color.black.opacity(0.72), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.live.step")
    }
}
