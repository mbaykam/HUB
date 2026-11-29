import WidgetKit
import SwiftUI
import ActivityKit

struct HubVoiceWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HubVoiceActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Image(systemName: context.state.muted ? "mic.slash" : context.state.sharingScreen == true ? "rectangle.on.rectangle" : "waveform").font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.sharingScreen == true ? "HUB sees your screen" : "HUB voice").font(.headline)
                        Text(context.state.muted ? "Microphone muted" : context.state.phase).font(.subheadline)
                    }
                    Spacer()
                }
                HubVoiceCaptions(state: context.state)
                if context.state.sharingScreen == true { HubScreenLinks() }
            }
            .padding(18)
            .activityBackgroundTint(Color(.secondarySystemBackground))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("HUB", systemImage: context.state.sharingScreen == true ? "rectangle.on.rectangle" : "waveform") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.muted ? "Muted" : context.state.phase).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HubVoiceCaptions(state: context.state)
                        if context.state.sharingScreen == true { HubScreenLinks() }
                    }
                }
            } compactLeading: { Image(systemName: context.state.sharingScreen == true ? "rectangle.on.rectangle" : "waveform") }
              compactTrailing: { Image(systemName: context.state.muted ? "mic.slash" : "mic") }
              minimal: { Image(systemName: "waveform") }
        }
    }
}

/// The user's latest words and the assistant's latest reply.
private struct HubVoiceCaptions: View {
    let state: HubVoiceActivityAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heard = state.heard, !heard.isEmpty {
                Label { Text(heard).lineLimit(2) } icon: { Image(systemName: "person.fill") }
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let said = state.said, !said.isEmpty {
                Label { Text(said).lineLimit(3) } icon: { Image(systemName: "sparkles").foregroundStyle(hubAccent) }
                    .font(.footnote)
            }
        }
    }
}

/// Point opens HUB on the latest frame so the user can circle something.
private struct HubScreenLinks: View {
    var body: some View {
        HStack(spacing: 10) {
            Link(destination: HubScreenLink.point) {
                Label("Point", systemImage: "hand.point.up.left")
                    .font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                    .background(hubAccent.opacity(0.18), in: Capsule())
            }
            Link(destination: HubScreenLink.stop) {
                Label("Stop sharing", systemImage: "stop.fill")
                    .font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                    .background(Color.red.opacity(0.16), in: Capsule())
            }
        }
    }
}

@main
struct HubVoiceWidgetBundle: WidgetBundle {
    var body: some Widget {
        HubVoiceWidget()
        HubQuickWidgetBundle().body
    }
}
