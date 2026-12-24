import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

/// What the chat's voice bar shows while a call is running.
struct HubVoiceCallSummary: Equatable {
    var sessionID: String?
    var status: String
    var muted: Bool
    /// The user's words, live, while they speak.
    var hearing = ""
    /// HUB sees the screen. Inside HUB there is no sharing panel, so the call
    /// bar's screen button stops sharing.
    var sharingScreen = false
    /// The call stays open but only listens for the assistant's name.
    var waitingForName = false
    var wakeName = ""

    @MainActor init(sessionID: String?, status: String, muted: Bool, hearing: String = "", sharingScreen: Bool = false) {
        self.sessionID = sessionID; self.status = status; self.muted = muted
        self.hearing = hearing; self.sharingScreen = sharingScreen
        let voice = HubAssistantCoordinator.shared.voice
        waitingForName = voice?.listeningInBackground == true
        wakeName = voice?.wakePhrase ?? HubAssistantName.current
    }
}

enum HubVoiceCallControl {
    case open, mute, end, camera, screen
}

/// The running call, at the bottom within thumb reach: what HUB is doing, the
/// user's own words as they are recognised, and the call's controls,
/// including the camera and screen sharing.
struct HubVoiceCallBar: View {
    let call: HubVoiceCallSummary
    let inThisChat: Bool
    var canShareScreen = HubVoiceCallBar.screenSharingAvailable
    let control: (HubVoiceCallControl) -> Void

    static var screenSharingAvailable: Bool {
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { return true }
        #endif
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The message box of a call: what you say is written here as you
            // speak, like dictation in other assistants.
            // Outside that chat the bar stays one line, with the words in it.
            if inThisChat { HStack(spacing: 8) {
                Image(systemName: call.muted ? "mic.slash" : call.waitingForName ? "ear" : "waveform")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(call.muted ? Color.orange : HubTint.up)
                    .symbolEffectPulse(active: !call.muted && !call.waitingForName && call.hearing.isEmpty)
                    .accessibilityHidden(true)
                Text(call.muted ? "Muted. Tap the microphone to talk." : call.waitingForName ? "Say \u{201C}\(call.wakeName)\u{201D} to talk" : call.hearing.isEmpty ? "Speak, your words appear here" : call.hearing)
                    .font(.body)
                    .foregroundStyle(call.hearing.isEmpty || call.muted ? Color.secondary : Color.primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .padding(.trailing, 36)
                    .animation(nil, value: call.hearing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(HubWorkspacePalette.border.opacity(0.07)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(call.hearing.isEmpty ? Text("Listening") : Text("You said: \(call.hearing)"))
            .accessibilityIdentifier("hub.voice.hearing")
            .overlay(alignment: .trailing) { HubVoiceWaitButton(waiting: call.waitingForName) }
            .padding(.top, 4)
            .padding(.trailing, 4) }
            HStack(spacing: 6) {
                Button { control(.open) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: call.muted ? "mic.slash.fill" : "waveform")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HubWorkspacePalette.onAccent)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(call.muted ? Color.orange : HubTint.up))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(inThisChat ? "Call · this chat" : "Voice call")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(call.muted ? String(localized: "Muted") : !inThisChat && !call.hearing.isEmpty ? call.hearing : call.status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(!inThisChat && !call.hearing.isEmpty ? .head : .tail)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Open voice controls")
                .accessibilityIdentifier("hub.voice.bar")
                Button { control(.mute) } label: {
                    Image(systemName: call.muted ? "mic.slash" : "mic")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(call.muted ? "Unmute" : "Mute")
                Button { control(.camera) } label: {
                    Image(systemName: "video.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Camera")
                .accessibilityHint("Shows HUB your camera, with pointers placed in the room.")
                .accessibilityIdentifier("hub.voice.video")
                if canShareScreen {
                    Button { control(.screen) } label: {
                        Image(systemName: call.sharingScreen ? "rectangle.slash" : "rectangle.inset.filled.and.person.filled")
                            .foregroundStyle(call.sharingScreen ? AnyShapeStyle(Color.red) : AnyShapeStyle(.tint))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(call.sharingScreen ? "Stop sharing screen" : "Share screen")
                    .accessibilityHint(call.sharingScreen ? "HUB stops seeing your screen." : "Lets HUB see your iPhone screen while you use other apps.")
                    .accessibilityIdentifier("hub.voice.screen")
                }
                Button { control(.end) } label: {
                    Image(systemName: "phone.down.fill")
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.red))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("End voice call")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous), tint: HubTint.up.opacity(0.1))
        .animation(.easeOut(duration: 0.2), value: call.hearing.isEmpty)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }
}

/// Rest without hanging up: the call then waits for the assistant's name,
/// heard on the PC only, and costs nothing meanwhile.
private struct HubVoiceWaitButton: View {
    let waiting: Bool

    var body: some View {
        Button { HubAssistantCoordinator.shared.voice?.toggleAttention() } label: {
            Image(systemName: waiting ? "play.fill" : "moon.zzz")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting ? "Talk again" : "Wait until I say your name")
        .accessibilityIdentifier("hub.voice.wait")
    }
}

extension View {
    /// A gentle pulse on an SF Symbol where iOS has it (17 and later).
    @ViewBuilder func symbolEffectPulse(active: Bool) -> some View {
        if #available(iOS 17.0, *) { symbolEffect(.pulse, isActive: active) } else { self }
    }
}
