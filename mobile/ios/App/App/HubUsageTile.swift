import SwiftUI
import HubNative

/// How much of each AI plan is used, at a glance: the limits the user chose,
/// or every service's fullest one. The tile opens the whole Usage page.
@MainActor
struct HubUsageSummary: View {
    /// Nil while HUB is not connected.
    let api: HubConversationAPI?
    /// The last reading kept on the phone, shown until HUB answers.
    var saved: HubUsageSnapshot?
    let visible: Bool
    var size = HubHomeTiles.Size.wide
    /// The ids of the chosen limits, one after another.
    @AppStorage(HubUsageChoice.key) private var chosen = ""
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
            HubTileLabel(title: "Usage")
            if let usage = usage ?? saved {
                let meters = shown(usage)
                if meters.isEmpty {
                    Text("No limits reported yet").font(.subheadline).foregroundStyle(.secondary)
                } else if size == .large {
                    ForEach(meters) { line($0) }
                } else if textSize.isAccessibilitySize {
                    ForEach(meters) { meter($0) }
                } else {
                    // Three in a row at most, so every number can be read.
                    ForEach(Array(stride(from: 0, to: meters.count, by: 3)), id: \.self) { start in
                        HStack(alignment: .top, spacing: 20) { ForEach(meters[start..<min(start + 3, meters.count)]) { meter($0) } }
                    }
                }
            } else if failed || api == nil {
                Text(api == nil ? "Not connected" : "Could not load your usage").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(" ").font(.title3)
            }
        }
        .task(id: Load(api: api.map { ObjectIdentifier($0) }, visible: visible)) { await follow() }
    }

    private func shown(_ usage: HubUsageSnapshot) -> [HubUsageSnapshot.Meter] {
        let ids = HubUsageChoice.list(chosen)
        // The large tile has room for everything.
        if size == .large, ids.isEmpty { return usage.limits() }
        let meters = usage.meters(chosen: ids)
        return size == .small ? Array(meters.sorted { ($0.used ?? -1) > ($1.used ?? -1) }.prefix(1)) : meters
    }

    private static func tint(_ used: Double) -> Color { used >= 90 ? HubTint.down : used >= 75 ? HubTint.warm : Color.white }

    private static func bar(_ used: Double?) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(HubWorkspacePalette.border.opacity(0.12))
                if let used { Capsule().fill(tint(used)).frame(width: max(3, geometry.size.width * used / 100)) }
            }
        }
        .frame(height: 3)
    }

    /// One limit on a line of its own.
    private func line(_ meter: HubUsageSnapshot.Meter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: Self.name(meter)).font(.body).lineLimit(1)
                Text(Self.window(meter.seconds)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: meter.used.map { "\(Int($0.rounded()))%" } ?? "–").font(.body.weight(.semibold).monospacedDigit())
            }
            Self.bar(meter.used)
        }
        .padding(.bottom, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(meter))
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
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: Self.name(meter)).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(verbatim: meter.used.map { "\(Int($0.rounded()))%" } ?? "–").font(.title2.weight(.semibold).monospacedDigit())
            Text(meter.used == nil ? String(localized: "no new number") : Self.window(meter.seconds)).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Self.bar(meter.used).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(meter))
    }

    private static func spoken(_ meter: HubUsageSnapshot.Meter) -> Text {
        guard let used = meter.used else { return Text("\(name(meter)): no new number yet") }
        return Text("\(name(meter)): \(Int(used.rounded())) percent used")
    }

    static func name(_ meter: HubUsageSnapshot.Meter) -> String {
        let service: String
        switch meter.service {
        case "claude": service = "Claude"
        case "codex": service = "Codex"
        case "unlid": service = "Unlid"
        default: service = "OpenRouter"
        }
        return meter.part.map { service + " " + $0 } ?? service
    }

    /// What the share is of: "of week", "of 5 h", or just "used".
    static func window(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return String(localized: "used") }
        if seconds == 604_800 { return String(localized: "of week") }
        if seconds < 172_800 { return String(localized: "of \(Int((seconds / 3_600).rounded())) h") }
        return String(localized: "of \(Int((seconds / 86_400).rounded())) days")
    }
}

/// Which limits the Usage tile shows. Nothing chosen means the fullest one of
/// each service. Kept on this phone.
@MainActor
struct HubUsageChoice: View {
    nonisolated static let key = "hub.usage.shown"
    nonisolated static func list(_ chosen: String) -> [String] { chosen.split(separator: ",").map(String.init) }

    let api: HubConversationAPI?
    var saved: HubUsageSnapshot?
    @AppStorage(HubUsageChoice.key) private var chosen = ""
    @State private var usage: HubUsageSnapshot?
    @State private var failed = false

    var body: some View {
        let ids = Self.list(chosen)
        VStack(alignment: .leading, spacing: 0) {
            Text(ids.isEmpty ? "Nothing chosen, so the tile shows the fullest limit of each service." : "The tile shows only these.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 12)
            if let usage = usage ?? saved {
                let limits = usage.limits(), all = limits + usage.meters(chosen: ids).filter { meter in ids.contains(meter.id) && !limits.contains { $0.id == meter.id } }
                if all.isEmpty { Text("No limits reported yet").foregroundStyle(.secondary) }
                ForEach(all) { meter in
                    Toggle(isOn: Binding(get: { ids.contains(meter.id) }, set: { choose(meter.id, $0) })) {
                        HStack(spacing: 6) {
                            Text(verbatim: HubUsageSummary.name(meter))
                            Text(HubUsageSummary.window(meter.seconds)).font(.footnote).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(verbatim: meter.used.map { "\(Int($0.rounded()))%" } ?? "–").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .lineLimit(1)
                    }
                    .frame(minHeight: 52)
                    .overlay(alignment: .top) { HubHairline() }
                    .accessibilityIdentifier("hub.usage.choose.\(meter.id)")
                }
                if !ids.isEmpty {
                    HubActionButton("Let the tile choose") { chosen = "" }.frame(minHeight: 52)
                }
            } else if failed {
                Text("Could not load your usage").foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task {
            let latest = try? await api?.usage()
            guard !Task.isCancelled else { return }
            usage = latest
            failed = latest == nil
        }
    }

    private func choose(_ id: String, _ on: Bool) {
        let rest = Self.list(chosen).filter { $0 != id }
        chosen = (on ? rest + [id] : rest).joined(separator: ",")
    }
}
