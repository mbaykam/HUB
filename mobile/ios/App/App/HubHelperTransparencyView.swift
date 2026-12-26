import SwiftUI
import UIKit
import HubNative

/// Compact chat card; its content comes from the helper's own recorded events.
struct HubHelperTransparencyCard: View {
    let api: HubConversationAPI
    let helper: HubHomeWork.Helper
    let open: () -> Void
    @State private var work: HubHelperTransparency?
    @State private var stale = false
    @State private var round = 0

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: work?.running == true ? "gearshape.2" : "person.crop.square")
                    Text(helper.title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                Text(work?.summary() ?? fallbackStatus).font(.caption.weight(.semibold))
                if let latest = work?.latest {
                    Text(latest).font(.caption).foregroundStyle(work?.outcome == "failed" ? Color.orange : Color.secondary).lineLimit(2)
                } else if let update = work?.result ?? work?.findings {
                    Text(update).font(.caption).lineLimit(2)
                }
                if stale { Text("Could not refresh").font(.caption2).foregroundStyle(.orange) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.hub)
        .contextMenu {
            Button(action: open) { Label("Open", systemImage: "arrow.right.circle") }
            if work?.running ?? (helper.state == .running) {
                Button(role: .destructive) { Task { try? await api.cancelChat(sessionID: helper.id) } } label: { Label("Stop", systemImage: "stop.circle") }
            }
            if work?.canRetry == true {
                Button { Task { await retry() } } label: { Label("Try again", systemImage: "arrow.clockwise") }
            }
            if let result = work?.result {
                Button { UIPasteboard.general.string = result } label: { Label("Copy result", systemImage: "doc.on.doc") }
            }
        }
        .task(id: round) {
            while !Task.isCancelled {
                do { work = try await api.helperTransparency(sessionID: helper.id); stale = false }
                catch { stale = true }
                guard work?.running ?? (helper.state == .running) else { return }
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }
    @MainActor private func retry() async {
        do {
            try await api.retryHelper(sessionID: helper.id)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            round += 1
        } catch { stale = true }
    }
    private var fallbackStatus: String {
        switch helper.state {
        case .running: return "Working"
        case .done: return "Done"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        }
    }
}

struct HubHelperTransparencyView: View {
    let api: HubConversationAPI
    let helper: HubHomeWork.Helper
    @State private var work: HubHelperTransparency?
    @State private var error: String?
    @State private var stopping = false
    @State private var stopRequested = false
    @State private var retrying = false
    /// Goes up with "Try again", so the page follows the work again.
    @State private var round = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                    HubActionButton("Refresh") { Task { await load() } }.frame(minHeight: 44)
                }
                if let work {
                    status(work)
                    if let result = work.result { section("Result", result) }
                    else if let findings = work.findings { section("So far", findings) }
                    section("Task", work.brief.isEmpty ? helper.title : work.brief)
                    DisclosureGroup("Every step") {
                        VStack(alignment: .leading, spacing: 10) {
                            if work.entries.isEmpty { Text("Nothing yet.").font(.footnote).foregroundStyle(.secondary) }
                            ForEach(Array(work.entries.enumerated()), id: \.offset) { _, entry in
                                logEntry(entry)
                            }
                            if let route = work.actualRoute {
                                Text("\(route.provider) / \(route.model) · \(HubHelperTransparency.billingLabel(route.billingBasis))")
                                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        .padding(.top, 10)
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("hub.helper.steps")
                } else if error == nil { ProgressView("Loading helper…") }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .navigationTitle(helper.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if work?.running ?? (helper.state == .running) {
                    Button(stopping || stopRequested ? "Stopping…" : "Stop") {
                        Task { await stop() }
                    }.disabled(stopping || stopRequested)
                }
            }
        }
        .task(id: round) {
            while !Task.isCancelled {
                await load()
                guard work?.running ?? (helper.state == .running) else { return }
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }
    private func status(_ work: HubHelperTransparency) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // The time counts on between two updates.
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    Text(work.summary(now: context.date)).font(.headline)
                }
                if work.running { ProgressView() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hub.helper.status")
            if let latest = work.latest {
                Text(latest).font(.subheadline).foregroundStyle(work.outcome == "failed" ? Color.orange : Color.secondary)
            }
            if stopRequested && work.running { Text("Stopping…").font(.footnote).foregroundStyle(.secondary) }
            if work.canRetry {
                Button { Task { await retry() } } label: {
                    HStack { Text("Try again"); if retrying { ProgressView() } }.frame(minHeight: 44)
                }
                .buttonStyle(.bordered).disabled(retrying)
                .accessibilityIdentifier("hub.helper.retry")
                Text("It goes on from where it stopped and reports in your chat.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func section(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.footnote).textSelection(.enabled)
        }
    }
    @ViewBuilder private func logEntry(_ entry: HubHelperTransparency.Entry) -> some View {
        if entry.kind == "text", let text = entry.text {
            HubMarkdownText(source: text)
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: entry.failed == true ? "xmark.circle" : entry.status == "running" ? "gearshape" : entry.kind == "event" ? "clock" : "checkmark.circle")
                    .foregroundStyle(entry.failed == true ? Color.orange : Color.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title ?? "Operation").font(.footnote.weight(.semibold))
                    if let status = entry.status { Text(status.capitalized).font(.caption2).foregroundStyle(.secondary) }
                    if let detail = entry.detail { Text(detail).font(.caption.monospaced()).textSelection(.enabled) }
                    if let result = entry.result { Text(result).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    @MainActor private func load() async {
        do { work = try await api.helperTransparency(sessionID: helper.id); error = nil }
        catch { self.error = "Could not refresh. What you see may be old." }
    }
    @MainActor private func retry() async {
        retrying = true
        do {
            try await api.retryHelper(sessionID: helper.id)
            error = nil
            stopRequested = false
            // Give the PC a moment to start, so the first look shows it working.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await load()
            round += 1
        } catch { self.error = "It could not be started again. Ask for the task in the chat." }
        retrying = false
    }
    @MainActor private func stop() async {
        stopping = true
        do { try await api.cancelChat(sessionID: helper.id); stopRequested = true; error = nil; await load() }
        catch { self.error = "Could not stop this helper. It may still be running. Try again." }
        stopping = false
    }
}

struct HubHelperRoutingPolicySection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Helpers use your subscriptions").font(.subheadline.weight(.semibold))
            Text("Quick jobs go to a lighter model. A model you pay for per use is never started by itself.")
        }
        .font(.footnote).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
}
