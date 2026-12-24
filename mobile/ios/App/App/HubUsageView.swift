import SwiftUI
import UIKit
import HubNative

@MainActor
struct HubUsageView: View {
    let api: HubConversationAPI
    /// Pushed inside Settings, where the navigation bar already shows the title and Back.
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var usage: HubUsageSnapshot?
    @State private var failed = false
    @State private var refreshing = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !embedded {
                HStack {
                    Text("Usage limits").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }
                }
            }
            if let usage {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let claude = usage.claudeCode, claude.state != "not-configured" {
                            claudeCode(claude)
                        }
                        provider("Codex", usage.codex) {
                            if (usage.codex.rateLimits ?? []).isEmpty && usage.codex.credits == nil && usage.codex.individualLimit == nil {
                                Text("Codex did not report usage limits.").foregroundStyle(.secondary)
                            }
                            ForEach(usage.codex.rateLimits ?? []) { limit in
                                let name = limit.name ?? limit.id
                                if name.lowercased() != "codex" { Text(name).font(.subheadline.bold()) }
                                ForEach(Array(limit.windows.enumerated()), id: \.offset) { item in
                                    let window = item.element
                                    let used = max(0, min(100, 100 - window.remainingPercent))
                                    ProgressView(value: used, total: 100) {
                                        Text(windowLabel(window.windowSeconds))
                                    } currentValueLabel: {
                                        Text("\(used, specifier: "%.0f")% used")
                                    }
                                    .tint(limitTint(used))
                                }
                            }
                            if let credits = usage.codex.credits {
                                row("Credits", credits.unlimited ? "Unlimited" : (credits.balance ?? "Available"))
                            }
                            if let limit = usage.codex.individualLimit {
                                let used = max(0, min(100, 100 - limit.remainingPercent))
                                ProgressView(value: used, total: 100) {
                                    Text("Monthly spend")
                                } currentValueLabel: {
                                    Text("\(used, specifier: "%.0f")% used · \(usdString(limit.remaining)) left of \(usdString(limit.limit))")
                                }
                                .tint(limitTint(used))
                            }
                        }
                        provider("OpenRouter", usage.openRouter) {
                            money("Daily", usage.openRouter.usageDaily)
                            money("Weekly", usage.openRouter.usageWeekly)
                            money("Monthly", usage.openRouter.usageMonthly)
                            money("API key usage", usage.openRouter.usage)
                            if let limit = usage.openRouter.limit {
                                creditProgress("Key spending limit", available: limit.remaining, total: limit.amount)
                                if let reset = limit.reset { row("Reset", reset.capitalized) }
                            } else {
                                Text("No spending cap on this key.").foregroundStyle(.secondary)
                            }
                            if let account = usage.openRouter.account {
                                creditProgress("Account credits", available: max(0, account.totalCredits - account.totalUsage), total: account.totalCredits)
                            }
                            if usage.openRouter.isFreeTier == true { Text("Free tier").foregroundStyle(.secondary) }
                        }
                        provider("Unlid", usage.unlid) {
                            money("Balance", usage.unlid.balance)
                            money("Held", usage.unlid.held)
                            money("Available", usage.unlid.available)
                            money("Monthly", usage.unlid.usageMonthly)
                            if let account = usage.unlid.account {
                                if let available = usage.unlid.available, account.totalCredits > 0 {
                                    creditProgress("Credit", available: available, total: account.totalCredits)
                                }
                                money("Lifetime spend", account.totalUsage)
                                money("Total credits", account.totalCredits)
                            }
                            Text("Totals include usage outside HUB.").font(.footnote).foregroundStyle(.secondary)
                        }
                        provider("Soniox", usage.soniox) {
                            speech("Today", usage.soniox.today)
                            speech("Last 7 days", usage.soniox.last7Days)
                            speech("Month", usage.soniox.month)
                            if let models = usage.soniox.models, !models.isEmpty {
                                DisclosureGroup("By model · this month") {
                                    ForEach(models) { model in speech(model.id, model.month) }
                                }
                            } else {
                                Text("No completed Soniox usage is reported for this month.").foregroundStyle(.secondary)
                            }
                            Text("Project totals use UTC and include other apps. Active sessions appear when they finish.")
                                .font(.footnote).foregroundStyle(.secondary)
                            if let billing = URL(string: "https://console.soniox.com/") {
                                Link("Open Soniox billing", destination: billing)
                            }
                        }
                    }
                }
                if failed {
                    Text("Refresh failed. Showing the last successful reading.").font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Refresh") { attempt += 1 }.disabled(refreshing)
                    Spacer()
                    if refreshing { ProgressView().controlSize(.small) }
                    else if let updated = readingDate(usage.updatedAt) {
                        Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if failed {
                Button("Retry loading usage") { failed = false; attempt += 1 }
            } else {
                ProgressView("Loading usage…")
            }
        }
        .task(id: attempt) {
            refreshing = true
            defer { if !Task.isCancelled { refreshing = false } }
            do {
                let value = try await api.usage()
                if !Task.isCancelled { usage = value; failed = false }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .navigationTitle("Usage limits")
        .navigationBarTitleDisplayMode(.inline)
        .hubBackdrop()
    }

    /// One service. One that is not set up has nothing to show.
    @ViewBuilder private func provider<Content: View>(_ title: String, _ provider: HubUsageSnapshot.Provider, @ViewBuilder content: () -> Content) -> some View {
        if provider.state != "not-configured" {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                if provider.state == "ready" { content() }
                else { Text(provider.message ?? provider.state.replacingOccurrences(of: "-", with: " ").capitalized).foregroundStyle(.secondary) }
                if let warning = provider.warning { Text(warning).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HubWorkspacePalette.border.opacity(0.08)))
        }
    }

    /// Every bar fills with what is used, like the tile on Home.
    private func limitTint(_ used: Double) -> Color {
        used >= 90 ? .red : used >= 75 ? .orange : HubWorkspacePalette.accent
    }

    /// Claude subscription limits, as Claude Code reported them on HUB's last
    /// Claude Code turn. They are shared with Claude Code and claude.ai.
    private func claudeCode(_ claude: HubUsageSnapshot.Provider) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Claude Code").font(.headline)
            if claude.state == "waiting" {
                Text("Limits appear after HUB's first Claude Code reply.").foregroundStyle(.secondary)
            } else if claude.state != "ready" {
                Text(claude.message ?? "Claude Code limits are unavailable.").foregroundStyle(.secondary)
            }
            ForEach(claude.windows ?? []) { window in
                let used = max(0, min(100, window.usedPercent))
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: used, total: 100) {
                        Text(claudeWindowName(window.id))
                    } currentValueLabel: {
                        Text("\(used, specifier: "%.0f")% used")
                    }
                    .tint(limitTint(used))
                    if let resetsAt = window.resetsAt {
                        Text("Resets \(Date(timeIntervalSince1970: resetsAt).formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let warning = claude.warning { Text(warning).font(.footnote).foregroundStyle(.orange) }
            if let observed = claude.observedAt.flatMap(readingDate) {
                Text("As of HUB's last Claude Code reply, \(observed.formatted(.relative(presentation: .named))). Shared with Claude Code and claude.ai.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HubWorkspacePalette.border.opacity(0.08)))
        .accessibilityIdentifier("hub.usage.claude-code")
    }

    private func claudeWindowName(_ id: String) -> String {
        switch id {
        case "five_hour": return "5-hour limit"
        case "seven_day": return "Weekly limit"
        case "seven_day_opus": return "Weekly Opus limit"
        case "seven_day_sonnet": return "Weekly Sonnet limit"
        default: return id.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).monospacedDigit() }
    }

    private func windowLabel(_ seconds: Double) -> String {
        if seconds == 604_800 { return "Weekly limit" }
        let hours = seconds / 3_600
        if hours < 48, hours.rounded() == hours { return String(format: "%g-hour limit", hours) }
        let days = seconds / 86_400
        if days.rounded() == days { return String(format: "%g-day limit", days) }
        return "Usage window"
    }

    private func readingDate(_ timestamp: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        if let date = formatter.date(from: timestamp) { return date }
        formatter.formatOptions.remove(.withFractionalSeconds)
        return formatter.date(from: timestamp)
    }

    @ViewBuilder private func money(_ label: String, _ value: Double?) -> some View {
        if let value { row(label, usd(value)) }
    }

    private func creditProgress(_ label: String, available: Double, total: Double) -> some View {
        let used = total > 0 ? min(100, max(0, (1 - available / total) * 100)) : 0
        return ProgressView(value: used, total: 100) {
            Text(label)
        } currentValueLabel: {
            Text("\(used, specifier: "%.0f")% used · \(usd(available)) left of \(usd(total))")
        }
        .tint(limitTint(used))
    }

    private func usd(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2...6)))
    }

    private func usdString(_ value: String) -> String {
        Double(value).map(usd) ?? value
    }

    @ViewBuilder private func speech(_ label: String, _ period: HubUsageSnapshot.Provider.SpeechPeriod?) -> some View {
        if let period {
            money(label, period.costUsd)
            Text("\(period.requests) requests · \(period.inputAudioMs / 1000, specifier: "%.1f")s input · \(period.outputAudioMs / 1000, specifier: "%.1f")s output")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}


/// The chat header's usage ring, like the Claude app's: how much of the
/// selected model's tightest limit is used. Tap for the full Usage page.
@MainActor
struct HubUsageGauge: View {
    let api: HubConversationAPI
    /// The chat's provider and model, e.g. "claude-code" and "opus".
    let provider: String?
    let model: String?
    @State private var usage: HubUsageSnapshot?
    @State private var open = false

    struct Reading: Equatable { let used: Double; let label: String }

    var body: some View {
        Group {
            if let reading = Self.reading(usage, provider: provider, model: model) {
                let used = max(0, min(100, reading.used))
                Button { open = true } label: {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                        Circle().trim(from: 0, to: used / 100)
                            .stroke(used >= 90 ? Color.red : used >= 75 ? Color.orange : HubWorkspacePalette.accent,
                                    style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int(used.rounded()))").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    }
                    .frame(width: 24, height: 24)
                    .frame(width: 40, height: 40)
                    .hubGlassCircle()
                }
                .accessibilityLabel("Usage: \(Int(used.rounded())) percent of \(reading.label) used")
                .accessibilityHint("Shows usage limits.")
                .accessibilityIdentifier("hub.chat.usage")
            } else {
                // An empty Group is no view at all, so its .task would never
                // run and the ring would never load. Keep a zero-size anchor.
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task {
            while !Task.isCancelled {
                if let value = try? await api.usage(), !Task.isCancelled { usage = value }
                try? await Task.sleep(nanoseconds: 300_000_000_000)
            }
        }
        .sheet(isPresented: $open) {
            NavigationView { HubUsageView(api: api, embedded: true)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = false } } } }
            .navigationViewStyle(.stack)
        }
    }

    /// The most-used limit that applies to the model; nil hides the ring.
    static func reading(_ usage: HubUsageSnapshot?, provider: String?, model: String?) -> Reading? {
        guard let usage, let route = provider?.lowercased() else { return nil }
        let name = (model ?? "").lowercased()
        if route.contains("claude") || route.contains("anthropic") {
            guard let claude = usage.claudeCode else { return nil }
            let windows = (claude.windows ?? []).filter { window in
                switch window.id {
                case "seven_day_opus": return name.contains("opus")
                case "seven_day_sonnet": return name.contains("sonnet")
                default: return true
                }
            }
            guard let top = windows.max(by: { $0.usedPercent < $1.usedPercent }) else { return nil }
            return Reading(used: top.usedPercent, label: top.id == "five_hour" ? "the 5-hour limit" : "the weekly limit")
        }
        if route.contains("codex") || route.contains("openai") || route.contains("chatgpt") {
            guard usage.codex.state == "ready" else { return nil }
            let windows = (usage.codex.rateLimits ?? []).flatMap(\.windows)
            guard let top = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) else { return nil }
            return Reading(used: 100 - top.remainingPercent, label: "the Codex limit")
        }
        for (key, value) in [("openrouter", usage.openRouter), ("unlid", usage.unlid)] where route.contains(key) {
            guard value.state == "ready", let limit = value.limit, limit.amount > 0 else { return nil }
            return Reading(used: (1 - limit.remaining / limit.amount) * 100, label: "the spending limit")
        }
        return nil
    }
}