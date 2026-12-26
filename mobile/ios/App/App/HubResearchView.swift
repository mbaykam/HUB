import SwiftUI
import UIKit
import HubNative

@MainActor
struct HubResearchView: View {
    let sessionID: String
    let api: HubConversationAPI
    let didStart: (String) -> Void
    let openChat: (HubConversationChoice) -> Void
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HubResearchDraft
    @State private var requestID = UUID()
    @State private var catalog: HubResearchCatalog?
    @State private var job: HubResearchJob?
    @State private var showJobs: Bool
    @State private var busy = false
    @State private var error: String?
    @State private var confirmStop = false
    @State private var progress: HubResearchProgress?
    @State private var guidance = ""

    init(sessionID: String, api: HubConversationAPI, question: String, showJobs: Bool,
         didStart: @escaping (String) -> Void, openChat: @escaping (HubConversationChoice) -> Void, pushed: Bool = false) {
        self.pushed = pushed
        self.sessionID = sessionID
        self.api = api
        self.didStart = didStart
        self.openChat = openChat
        _draft = State(initialValue: HubResearchDraft(question: question))
        _showJobs = State(initialValue: showJobs)
    }

    var body: some View {
        HubNavigation(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error { Text(error).foregroundStyle(.secondary) }
                    if busy { ProgressView().accessibilityLabel("Updating research") }
                    if let job {
                        jobDetail(job)
                    } else if let catalog {
                        if showJobs { jobList(catalog) } else { form(catalog) }
                    } else if !busy {
                        HubActionButton("Retry") { Task { await loadCatalog() } }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(busy)
            }
            .hubBackdrop()
            .navigationTitle(job != nil ? "Research progress" : (showJobs ? "Your research" : "Research"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !pushed { Button("Done") { dismiss() }.disabled(busy) } }
            }
        }
        .interactiveDismissDisabled(busy)
        .task { await loadCatalog() }
        .task(id: job?.id) { await follow() }
        .onChange(of: draft) { _ in requestID = UUID() }
        .confirmationDialog("Stop research?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop research", role: .destructive) { Task { await change(.stop) } }
        }
    }

    private func form(_ catalog: HubResearchCatalog) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What would you like to find out?").font(.headline)
            TextEditor(text: $draft.question)
                .frame(minHeight: 100)
                .hubWritingArea("Write your question", empty: draft.question.isEmpty)
                .accessibilityLabel("Research question")
            Picker("Depth", selection: $draft.depth) {
                ForEach(HubResearchDraft.Depth.allCases, id: \.self) { depth in
                    Text(depth.rawValue.capitalized).tag(depth)
                }
            }
            Picker("Researcher", selection: $draft.characterID) {
                let automatic = catalog.characters.first { $0.id == catalog.automaticId }?.name
                Text(automatic.map { "Auto · \($0)" } ?? "Auto").tag("auto")
                ForEach(catalog.characters.filter { $0.model != nil }) { researcher in
                    Text(researcher.name).tag(researcher.id)
                }
            }
            Picker("Sources", selection: $draft.sources) {
                Text("Public web").tag(HubResearchDraft.Sources.web)
                Text("Public web + my Knowledge").tag(HubResearchDraft.Sources.webAndKnowledge)
            }
            Picker("Freshness", selection: $draft.freshness) {
                Text("Current when relevant").tag(HubResearchDraft.Freshness.current)
                Text("Prefer the past year").tag(HubResearchDraft.Freshness.year)
                Text("Any time").tag(HubResearchDraft.Freshness.any)
            }
            if let limit = catalog.limits[draft.depth.rawValue] {
                Text("Up to \(limit.minutes) active minutes, \(limit.reads) source reads and \(limit.rounds) rounds.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Research goes on while HUB is online and may cost money, depending on the model.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Start research") { Task { await start() } }
                .hubGlassButton(prominent: true)
                .disabled(draft.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.question.utf16.count > 12_000)
            HubActionButton("Your research") { showJobs = true; Task { await loadCatalog() } }
        }
    }

    private func jobList(_ catalog: HubResearchCatalog) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HubActionButton("New research") { showJobs = false }
            if catalog.jobs.isEmpty { Text("No research tasks yet.").foregroundStyle(.secondary) }
            ForEach(catalog.jobs) { item in
                Button { Task { await loadJob(item.id) } } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.headline)
                        Text(item.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.hub)
                Divider()
            }
            HubActionButton("Refresh") { Task { await loadCatalog() } }
        }
    }

    private func jobDetail(_ job: HubResearchJob) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HubActionButton("All research") {
                self.job = nil
                showJobs = true
                Task { await loadCatalog() }
            }
            Text(job.title).font(.title3.bold())
            Text(job.statusText).foregroundStyle(.secondary)
            if let reason = job.reason { Text(reason) }
            if let progress, progress.id == job.id, progress.running { live(progress) }
            if job.canSteer { steering(job) }
            if let checkpoint = job.checkpoint { Text(checkpoint).textSelection(.enabled) }
            if let ledger = job.ledger { evidence(ledger) }
            if let session = job.sessionId {
                HubActionButton("Open work session") {
                    dismiss()
                    openChat(HubConversationChoice(sessionId: session, title: job.title, updatedAt: 0))
                }
            }
            HStack {
                if job.state == "active" {
                    HubActionButton("Pause") { Task { await change(.pause) } }
                } else if job.state == "paused" {
                    HubActionButton("Resume") { Task { await change(.resume) } }
                }
                if job.status == "waiting-credit" {
                    HubActionButton("Credits restored") { Task { await change(.resumeCredit) } }
                }
                if ["active", "paused", "draft"].contains(job.state) {
                    Button("Stop", role: .destructive) { confirmStop = true }
                }
            }
            HubActionButton("Refresh") { Task { await loadJob(job.id) } }
        }
    }

    /// The pages being looked at, newest last; each opens in the browser.
    private func live(_ progress: HubResearchProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                Text(progress.text).font(.headline)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(progress.summary(now: context.date)).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(progress.pages.suffix(12).enumerated()), id: \.offset) { _, page in
                HStack(alignment: .firstTextBaseline) {
                    if let link = page.link { Link(page.title, destination: link).lineLimit(1) }
                    else { Text(page.title).lineLimit(1) }
                    Spacer(minLength: 8)
                    Text(page.note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.subheadline)
                .frame(minHeight: 32)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("research-progress")
    }

    private func steering(_ job: HubResearchJob) -> some View {
        HStack {
            TextField("Change direction, for example: focus on prices", text: $guidance, prompt: Text.hint("Change direction, for example: focus on prices"))
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .onSubmit { Task { await steer(job) } }
                .accessibilityIdentifier("research-guidance")
            HubActionButton("Send") { Task { await steer(job) } }
                .disabled(guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func evidence(_ ledger: HubResearchJob.Ledger) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let report = ledger.report {
                Text("Report").font(.headline)
                ForEach(report.claims.indices, id: \.self) { index in
                    let claim = report.claims[index]
                    Text(claim.uncertain == true ? "Uncertain · \(claim.text)" : claim.text).textSelection(.enabled)
                    ForEach(claim.citations.indices, id: \.self) { citation in
                        let id = claim.citations[citation].sourceId
                        if let source = ledger.observations.first(where: { $0.id == id }) { sourceLink(source) }
                    }
                }
                if !report.limitations.isEmpty { passages("Limits and gaps", report.limitations) }
                if !report.conflicts.isEmpty { passages("Conflicting evidence", report.conflicts) }
                HubActionButton("Copy report") { UIPasteboard.general.string = report.markdown }
            }
            DisclosureGroup("Sources and recorded passages") {
                ForEach(ledger.observations) { source in
                    DisclosureGroup(source.title) {
                        sourceLink(source)
                        Text(source.text).textSelection(.enabled)
                    }
                }
            }
            if !ledger.failures.isEmpty { passages("Source access issues", ledger.failures.map(\.message)) }
        }
    }

    private func passages(_ title: String, _ values: [String]) -> some View {
        DisclosureGroup(title) {
            ForEach(values.indices, id: \.self) { Text(values[$0]).textSelection(.enabled) }
        }
    }

    @ViewBuilder private func sourceLink(_ source: HubResearchJob.Ledger.Observation) -> some View {
        if let text = source.url, let url = URL(string: text), let scheme = url.scheme,
           ["https", "http"].contains(scheme), url.host != nil, url.user == nil, url.password == nil {
            Link(source.title, destination: url)
        } else {
            Text(source.title)
        }
    }

    private func loadCatalog() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { catalog = try await api.researchCatalog(sessionID: sessionID) }
        catch { if !Task.isCancelled { self.error = "Could not load research tasks." } }
    }

    private func loadJob(_ id: String) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { job = try await api.researchJob(sessionID: sessionID, id: id) }
        catch { if !Task.isCancelled { self.error = "Could not load research details." } }
    }

    /// Keeps an open job current by itself. HUB answers when something
    /// changes, so nothing is asked for again and again. An older HUB does not
    /// know progress; the job is then simply read every few seconds.
    private func follow() async {
        progress = nil
        guard let id = job?.id else { return }
        var seen: Int?
        while !Task.isCancelled, let current = job, current.id == id, ["active", "paused"].contains(current.state) {
            let began = Date()
            let update = try? await api.researchProgress(sessionID: sessionID, since: seen)
            guard !Task.isCancelled else { return }
            let changed = update?.id == id && update?.seq != seen
            if update?.id == id { progress = update; seen = update?.seq }
            if !changed || update?.phase == "done" || update?.phase == "stopped" {
                let pause = max(0, 5 - Date().timeIntervalSince(began))
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
            guard !Task.isCancelled, !busy, !changed || update?.running == false else { continue }
            if let fresh = try? await api.researchJob(sessionID: sessionID, id: id), job?.id == id, !busy { job = fresh }
        }
    }

    private func steer(_ job: HubResearchJob) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            self.job = try await api.steerResearch(sessionID: sessionID, job: job, guidance: guidance)
            guidance = ""
        } catch {
            self.error = "HUB did not take the new direction. Your text is still here. Refresh, then send it again."
        }
    }

    private func start() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let accepted = try await api.startResearch(sessionID: sessionID, draft: draft, requestID: requestID)
            job = accepted
            didStart(draft.question)
            requestID = UUID()
            draft.question = ""
        } catch {
            self.error = "Could not confirm the start. The question is retained. Retry to check this request."
        }
    }

    private func change(_ action: HubResearchAction) async {
        guard !busy, let job else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            self.job = try await api.changeResearch(sessionID: sessionID, job: job, action: action)
        } catch {
            self.error = "Could not confirm the change. Refresh the task before trying again."
        }
    }
}
