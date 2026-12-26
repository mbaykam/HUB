import Foundation
import HubNative

/// Home's layout, shared with the assistant through HUB on the PC. It is on
/// screen at once from the last look, changes under your finger, and follows
/// what the assistant does while Home is open. With an older HUB on the PC the
/// phone keeps the layout by itself.
@MainActor
final class HubHomeTilesModel: ObservableObject {
    @Published private(set) var value: HubHomeTiles
    @Published var error: String?
    var api: HubConversationAPI?

    /// What HUB last said; nil while this phone keeps the layout itself.
    private var confirmed: HubHomeTiles?
    private var pending = 0
    private var last: Task<Void, Never>?
    private var moving: (id: String, index: Int)?
    private var moveTimer: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let orderKey = "hub.home.tiles", hiddenKey = "hub.home.tiles.hidden", sharedKey = "hub.home.tiles.shared"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.sharedKey), let saved = try? JSONDecoder().decode(HubHomeTiles.self, from: data) {
            confirmed = saved
            value = saved
        } else {
            value = Self.local(defaults)
        }
    }

    private static func local(_ defaults: UserDefaults) -> HubHomeTiles {
        func list(_ key: String) -> [String] {
            (defaults.string(forKey: key) ?? "").split(separator: ",").map(String.init).filter(HubHomeTiles.builtIn.contains)
        }
        let hidden = defaults.object(forKey: hiddenKey) == nil ? HubHomeTiles.hiddenAtFirst : list(hiddenKey)
        var value = HubHomeTiles(order: list(orderKey), hidden: hidden)
        value.order = value.known
        return value
    }

    // MARK: - Following HUB

    /// Runs while Home is on screen. HUB holds each request until something
    /// changes, so a tile the assistant changed is here a moment later.
    func follow() async {
        var current: Int?
        while !Task.isCancelled {
            guard let api else { return }
            let started = Date()
            do {
                var latest = try await api.homeTiles(after: current)
                guard !Task.isCancelled, self.api === api else { return }
                let mine = Self.local(defaults)
                if latest.revision == 0, mine != HubHomeTiles() {
                    latest = try await api.changeHomeTiles(.carryOver(order: mine.order, hidden: mine.hidden))
                    guard !Task.isCancelled, self.api === api else { return }
                }
                // The first look always counts; later ones never go back in time.
                if current == nil || latest.revision >= (confirmed?.revision ?? 0) { accept(latest) }
                current = latest.revision
                // An answer that comes back at once with nothing new must not spin.
                if Date().timeIntervalSince(started) < 1 { try await Task.sleep(nanoseconds: 1_000_000_000) }
            } catch {
                if Task.isCancelled { return }
                current = nil
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
    }

    private func accept(_ latest: HubHomeTiles) {
        confirmed = latest
        if let data = try? JSONEncoder().encode(latest) { defaults.set(data, forKey: Self.sharedKey) }
        if pending == 0, value != latest { value = latest }
    }

    /// Another account, or signed out: nothing of the old layout stays.
    func reset() {
        moveTimer?.cancel()
        moveTimer = nil
        moving = nil
        confirmed = nil
        error = nil
        defaults.removeObject(forKey: Self.sharedKey)
        value = Self.local(defaults)
    }

    // MARK: - Changes from the phone

    func show(_ id: String, _ visible: Bool) {
        finishMove()
        value.show(id, visible)
        send(visible ? .show(id) : .hide(id))
    }

    func resize(_ id: String, _ size: HubHomeTiles.Size) {
        finishMove()
        value.resize(id, size)
        send(.size(id, size))
    }

    func remove(_ id: String) {
        finishMove()
        value.order.removeAll { $0 == id }
        value.tiles.removeAll { $0.id == id }
        send(.remove(id))
    }

    func restore(_ id: String) { finishMove(); send(.restore(id)) }
    func undo() { finishMove(); send(.undo) }

    /// A drag passes over many tiles; only where it ends is sent.
    func move(_ id: String, to target: String) -> Bool {
        if let moving, moving.id != id { finishMove() }
        guard let index = value.move(id, to: target) else { return false }
        if moving == nil { pending += 1 }
        moving = (id, index)
        moveTimer?.cancel()
        moveTimer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            self?.finishMove()
        }
        return true
    }

    private func finishMove() {
        guard let moving else { return }
        moveTimer?.cancel()
        moveTimer = nil
        self.moving = nil
        send(.move(moving.id, to: moving.index))
        pending -= 1
    }

    private func send(_ change: HubHomeTilesChange) {
        error = nil
        guard confirmed != nil else {
            // This phone keeps the layout until HUB does.
            defaults.set(value.known.joined(separator: ","), forKey: Self.orderKey)
            defaults.set(value.hidden.joined(separator: ","), forKey: Self.hiddenKey)
            return
        }
        pending += 1
        let before = last, api = api
        last = Task { [weak self] in
            await before?.value
            var latest: HubHomeTiles?
            if let api { latest = try? await api.changeHomeTiles(change) }
            self?.finish(latest, from: api)
        }
    }

    private func finish(_ latest: HubHomeTiles?, from sender: HubConversationAPI?) {
        pending -= 1
        guard let known = confirmed else { return }
        // Reconnected or switched while the change was on its way: show what
        // HUB last said; following it brings anything newer.
        guard sender === api else {
            if pending == 0 { value = known }
            return
        }
        if let latest { accept(latest) }
        else {
            error = String(localized: "Could not change Home. Check that HUB is online, then try again.")
            if pending == 0, let confirmed { value = confirmed }
        }
    }
}
