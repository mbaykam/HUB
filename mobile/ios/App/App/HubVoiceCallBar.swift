import SwiftUI
import UIKit
import HubNative

/// What the call bar shows while a call is running.
struct HubVoiceCallSummary: Equatable {
    var sessionID: String?
    var status: String
    var muted: Bool
    /// The user's words, live, while they speak.
    var hearing = ""
    /// The assistant's words, live, while it speaks.
    var saying = ""
    /// When the assistant started to listen.
    var startedAt: Date?
    /// HUB sees the screen. Inside HUB there is no sharing panel, so the call
    /// bar's screen button stops sharing.
    var sharingScreen = false
    /// The call stays open but only listens for the assistant's name.
    var waitingForName = false
    var wakeName = ""

    @MainActor init(sessionID: String?, status: String, muted: Bool, hearing: String = "", saying: String = "", startedAt: Date? = nil,
                    sharingScreen: Bool = false) {
        self.sessionID = sessionID; self.status = status; self.muted = muted
        self.hearing = hearing; self.saying = saying; self.startedAt = startedAt; self.sharingScreen = sharingScreen
        let voice = HubAssistantCoordinator.shared.voice
        waitingForName = voice?.listeningInBackground == true
        wakeName = voice?.wakePhrase ?? HubAssistantName.current
    }

    /// One or two words for the bar; a longer message is told in full.
    fileprivate var state: String {
        if muted { return String(localized: "Muted") }
        if waitingForName { return String(localized: "Waiting") }
        let short = status.replacingOccurrences(of: "…", with: "")
        return short.count <= 20 ? short : String(localized: "Call")
    }
    fileprivate var message: String? { !waitingForName && status.count > 20 ? status : nil }
}

enum HubVoiceCallControl {
    case open, mute, end, camera, screen
}

/// The running call, at the bottom within thumb reach: what the assistant is
/// doing, how long the call lasts, and its controls. In the call's own chat
/// the words appear large above it as they are spoken.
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
        VStack(alignment: .leading, spacing: 14) {
            if inThisChat { HubVoiceCallWords(call: call).padding(.horizontal, 8) }
            else if let message = call.message { Text(message).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8) }
            HStack(spacing: 0) {
                Button { control(.open) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: call.muted ? "mic.slash" : call.waitingForName ? "ear" : "waveform")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(call.muted ? HubTint.warm : HubWorkspacePalette.accent)
                            .symbolEffectPulse(active: !call.muted && !call.waitingForName)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(call.state).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            detail.font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Open voice controls")
                .accessibilityIdentifier("hub.voice.bar")
                HubVoiceWaitButton(waiting: call.waitingForName)
                Button { control(.mute) } label: {
                    Image(systemName: call.muted ? "mic.slash.fill" : "mic").foregroundStyle(call.muted ? HubTint.warm : HubWorkspacePalette.icon)
                        .frame(width: 40, height: 44)
                }
                .accessibilityLabel(call.muted ? "Unmute" : "Mute")
                Button { control(.camera) } label: {
                    Image(systemName: "video").foregroundStyle(HubWorkspacePalette.icon).frame(width: 40, height: 44)
                }
                .accessibilityLabel("Camera")
                .accessibilityHint("Shows HUB your camera, with pointers placed in the room.")
                .accessibilityIdentifier("hub.voice.video")
                if canShareScreen {
                    Button { control(.screen) } label: {
                        Image(systemName: call.sharingScreen ? "rectangle.slash" : "rectangle.inset.filled.and.person.filled")
                            .foregroundStyle(call.sharingScreen ? Color.red : HubWorkspacePalette.icon)
                            .frame(width: 40, height: 44)
                    }
                    .accessibilityLabel(call.sharingScreen ? "Stop sharing screen" : "Share screen")
                    .accessibilityHint(call.sharingScreen ? "HUB stops seeing your screen." : "Lets HUB see your iPhone screen while you use other apps.")
                    .accessibilityIdentifier("hub.voice.screen")
                }
                Button { control(.end) } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(.white)
                        .frame(width: 46, height: 38)
                        .background(Capsule().fill(Color(uiColor: HubThemeSettings.rgb(0xFF4B46))))
                        .frame(height: 44)
                        .padding(.leading, 6)
                }
                .accessibilityLabel("End voice call")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .buttonStyle(.hub)
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 3)
            .hubGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    /// Outside the call's chat the line shows what you say; else the time.
    @ViewBuilder private var detail: some View {
        if !inThisChat && !call.hearing.isEmpty { Text(call.hearing).truncationMode(.head) }
        else if let started = call.startedAt { Text(started, style: .timer).monospacedDigit() }
        else { Text("Voice call") }
    }
}

/// The words of a call as they are spoken, yours or the assistant's.
private struct HubVoiceCallWords: View {
    let call: HubVoiceCallSummary

    private var spoken: (who: String, words: String)? {
        if !call.hearing.isEmpty { return (String(localized: "You"), call.hearing) }
        return call.saying.isEmpty ? nil : (HubAssistantName.current, call.saying)
    }

    private var note: String {
        if call.muted { return String(localized: "You are muted. Tap the microphone to talk.") }
        if call.waitingForName { return String(localized: "Say “\(call.wakeName)” to talk") }
        return call.message ?? String(localized: "Your words appear here")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let spoken {
                Text(spoken.who).font(.subheadline).foregroundStyle(.secondary)
                Text(spoken.words).font(.system(size: 25, weight: .semibold)).lineSpacing(3)
                    .lineLimit(5).truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(note).font(.body).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(nil, value: call)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.voice.hearing")
    }
}

/// Rest without hanging up: the call then waits for the assistant's name,
/// heard on the PC only, and costs nothing meanwhile.
private struct HubVoiceWaitButton: View {
    let waiting: Bool

    var body: some View {
        Button { HubAssistantCoordinator.shared.voice?.toggleAttention() } label: {
            Image(systemName: waiting ? "play.fill" : "moon").foregroundStyle(HubWorkspacePalette.icon).frame(width: 40, height: 44)
        }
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
