import SwiftUI
import HubNative

/// Everything one build's page knows and does; the views only show it.
@MainActor
final class HubBuildPage: ObservableObject {
    let api: HubConversationAPI
    let id: String
    @Published private(set) var build: HubBuild?
    @Published private(set) var model: HubBuildModel?
    /// Slider positions that differ from the shown version.
    @Published private(set) var values: [String: Double] = [:]
    @Published private(set) var trial: HubBuildTrial?
    @Published private(set) var rebuilding = false
    @Published private(set) var busy = false
    @Published var problem: String?
    @Published private(set) var gone = false
    private var loaded = ""
    private var attempt: Task<Void, Never>?
    /// Set right after a request, until HUB shows that the work began.
    @Published private var askedAt: Date?

    init(api: HubConversationAPI, id: String) { self.api = api; self.id = id }

    /// The sizes and parts on screen: the tried ones while sliders are moved.
    var report: HubBuildReport? { trial?.report ?? build?.report }
    var working: Bool { build?.status.state == .working || askedAt != nil }
    var status: String { build?.status.state == .working ? build?.status.text ?? "" : String(localized: "Starting") }

    /// Follows the work while the page is open.
    func follow() async {
        await api.prepareBuilds()
        while !Task.isCancelled && !gone {
            await refresh()
            try? await Task.sleep(nanoseconds: working ? 1_500_000_000 : 8_000_000_000)
        }
    }

    func refresh() async {
        do {
            let latest = try await api.build(id)
            guard !Task.isCancelled, !busy else { return }
            if let asked = askedAt, latest.status.state == .working || latest.current != build?.current || Date().timeIntervalSince(asked) > 25 { askedAt = nil }
            if build == nil { problem = nil }
            await show(latest)
        } catch {
            guard !Task.isCancelled else { return }
            if let failure = error as? HubBuildFailure, failure.message.contains("no longer exists") { gone = true; problem = failure.message }
            else if build == nil { problem = HubBuildsView.words(error) }
        }
    }

    private func show(_ latest: HubBuild) async {
        // A new version replaces what the sliders were trying.
        if latest.current != build?.current { clearTrial() }
        if latest != build { build = latest }
        guard trial == nil, latest.current > 0 else { return }
        await load("\(latest.current)") { try await self.api.buildFile(self.id, name: "model.glb", version: latest.current) }
    }

    private func load(_ key: String, _ data: () async throws -> Data) async {
        guard loaded != key else { return }
        do {
            let read = try await HubBuildModel.read(try await data())
            // The user may have moved on while this was on its way.
            guard !Task.isCancelled, key == (trial?.trial ?? "\(build?.current ?? 0)") else { return }
            loaded = key
            model = read
        } catch {
            if !Task.isCancelled { problem = String(localized: "The model could not be loaded. HUB tries again.") }
        }
    }

    // MARK: Sizes

    func value(_ size: HubBuildReport.Size) -> Double {
        values[size.name] ?? size.value
    }

    func set(_ size: HubBuildReport.Size, _ raw: Double) {
        values[size.name] = size.snapped(raw)
    }

    /// Rebuilds with the slider sizes; a newer change replaces a waiting one.
    func tryValues() {
        guard let build, build.current > 0, !values.isEmpty else { return }
        attempt?.cancel()
        let wanted = values
        rebuilding = true
        problem = nil
        attempt = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let made = try await api.tryBuild(id, version: build.current, values: wanted)
                guard !Task.isCancelled else { return }
                trial = made
                await load(made.trial) { try await self.api.buildFile(self.id, name: "model.glb", version: build.current, trial: made.trial) }
                guard !Task.isCancelled else { return }
                rebuilding = false
            } catch {
                guard !Task.isCancelled else { return }
                rebuilding = false
                problem = HubBuildsView.words(error)
            }
        }
    }

    func resetValues() {
        clearTrial()
        problem = nil
        guard let build else { return }
        Task { await show(build) }
    }

    private func clearTrial() {
        attempt?.cancel()
        attempt = nil
        rebuilding = false
        values = [:]
        trial = nil
    }

    func keep() {
        guard let build else { return }
        let wanted = values
        act { try await self.api.keepBuild(self.id, version: build.current, values: wanted) }
    }

    // MARK: Versions and changes

    func use(_ version: Int) { act { try await self.api.useBuild(self.id, version: version) } }
    func rename(_ title: String) { act { try await self.api.renameBuild(self.id, title: title) } }

    private func act(_ run: @escaping () async throws -> HubBuild) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do { await show(try await run()) } catch { problem = HubBuildsView.words(error) }
        }
    }

    func remove() async -> Bool {
        do {
            try await api.deleteBuild(id)
            gone = true
            return true
        } catch {
            problem = HubBuildsView.words(error)
            return false
        }
    }

    /// Sends a wish to the assistant; true when it is on its way.
    func ask(_ words: String, part: String?) async -> Bool {
        guard let build else { return false }
        problem = nil
        do {
            try await api.askForChange(words, part: part, in: build)
            askedAt = Date()
            await refresh()
            return true
        } catch {
            problem = HubBuildsView.words(error)
            return false
        }
    }

    func stop() {
        guard let session = build?.sessionId else { return }
        askedAt = nil
        Task {
            try? await api.cancelChat(sessionID: session)
            await refresh()
        }
    }
}
