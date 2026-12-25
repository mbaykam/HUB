import SwiftUI
import HubNative

/// How much of each AI plan is used, at a glance: every service's fullest
/// limit. The tile opens the whole Usage page.
@MainActor
struct HubUsageSummary: View {
    /// Nil while HUB is not connected.
    let api: HubConversationAPI?
    /// The last reading kept on the phone, shown until HUB answers.
    var saved: HubUsageSnapshot?
    let visible: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var usage: HubUsageSnapshot?
    @State private var failed = false
    @State private var readAt = Date.distantPast

    private struct Load: Equatable {
        let api: ObjectIdentifier?
        let visible: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HubTileLabel(title: "Usage", icon: "chart.bar.xaxis", tint: HubTint.blue)
            if let usage = usage ?? saved {
                let meters = usage.meters()
                if meters.isEmpty {
                    Text("No limits reported yet").font(.subheadline).foregroundStyle(.secondary)
                } else if textSize.isAccessibilitySize {
                    ForEach(meters) { meter($0) }
                } else {
                    HStack(alignment: .top, spacing: 14) { ForEach(meters) { meter($0) } }
                }
            } else if failed || api == nil {
                Text(api == nil ? "Not connected" : "Could not load your usage").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(" ").font(.title3)
            }
        }
        .task(id: Load(api: api.map { ObjectIdentifier($0) }, visible: visible)) { await follow() }
    }

    /// Every five minutes while Home is on screen.
    private func follow() async {
        guard visible, let api else { return }
        while !Task.isCancelled {
            if Date().timeIntervalSince(readAt) > 60 {
                let latest = try? await api.usage()
                guard !Task.isCancelled else { return }
                if let latest { usage = latest; readAt = Date() }
                failed = latest == nil
            }
            do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
        }
    }

    private func meter(_ meter: HubUsageSnapshot.Meter) -> some View {
        let used = meter.used ?? 0
        let tint = used >= 90 ? HubTint.down : used >= 75 ? HubTint.warm : HubTint.blue
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: Self.name(meter.id)).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: meter.used == nil ? "–" : "\(Int(used.rounded()))%").font(.title3.weight(.semibold).monospacedDigit())
                Text(meter.used == nil ? String(localized: "no new number") : Self.window(meter.seconds)).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(HubWorkspacePalette.border.opacity(0.12))
                    if meter.used != nil { Capsule().fill(tint).frame(width: max(5, geometry.size.width * used / 100)) }
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meter.used == nil ? Text("\(Self.name(meter.id)): no new number yet") : Text("\(Self.name(meter.id)): \(Int(used.rounded())) percent used"))
    }

    private static func name(_ id: String) -> String {
        switch id {
        case "claude": return "Claude"
        case "codex": return "Codex"
        default: return "OpenRouter"
        }
    }

    /// What the share is of: "of week", "of 5 h", or just "used".
    private static func window(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return String(localized: "used") }
        if seconds == 604_800 { return String(localized: "of week") }
        if seconds < 172_800 { return String(localized: "of \(Int((seconds / 3_600).rounded())) h") }
        return String(localized: "of \(Int((seconds / 86_400).rounded())) days")
    }
}
