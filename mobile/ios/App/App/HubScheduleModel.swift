import Foundation
import HubNative

/// The schedule as HUB last sent it, for Home's tile, the calendar page and the
/// Schedule page, so a change on one of them shows on the others.
@MainActor
final class HubScheduleModel: ObservableObject {
    static let shared = HubScheduleModel()

    @Published private(set) var value: HubSchedule?
    @Published private(set) var failed = false
    @Published private(set) var busy = false
    @Published var notice: String?
    /// Set by a menu: the page opens with the form for a new one.
    var wantsNew = false
    private(set) var api: HubConversationAPI?

    var list: HubScheduleList? { value.map { HubScheduleList($0) } }
    /// HUB on the PC can change single settings (1.10.81 and later).
    var hasSettings: Bool { value?.settings == true }

    /// Starts with the list from last time.
    func use(_ api: HubConversationAPI) {
        guard self.api !== api else { return }
        self.api = api
        value = api.saved(.schedule)
        failed = false
        notice = nil
    }

    func reset() {
        api = nil
        value = nil
        failed = false
        notice = nil
    }

    func load() async {
        guard let api, !busy else { return }
        do {
            let latest = try await api.schedule()
            guard !Task.isCancelled, self.api === api, !busy else { return }
            if value != latest { value = latest }
            failed = false
        } catch {
            if !Task.isCancelled, self.api === api { failed = value == nil }
        }
    }

    /// While Home is on screen: what HUB did by itself shows within a minute.
    func follow() async {
        while !Task.isCancelled {
            await load()
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
        }
    }

    /// Sends one change; HUB answers with the whole new schedule.
    @discardableResult
    func change(_ command: [String: Any]) async -> Bool {
        guard let api else { return false }
        // Two switches tapped quickly go one after the other.
        while busy { do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return false } }
        guard self.api === api else { return false }
        busy = true
        defer { busy = false }
        do {
            let latest = try await api.changeSchedule(command)
            guard self.api === api else { return false }
            value = latest
            notice = nil
            return true
        } catch {
            guard self.api === api else { return false }
            notice = (error as? HubScheduleFailure)?.message ?? String(localized: "Could not save that change. Check that HUB is online, then try again.")
            if let latest = try? await api.schedule(), self.api === api { value = latest }
            return false
        }
    }

    @discardableResult
    func set(_ id: String, _ settings: [String: Any]) async -> Bool {
        await change(["action": "set", "id": id, "set": settings])
    }
}
