import Foundation

extension HubUsageSnapshot {
    /// One service's fullest limit, for a quick look.
    public struct Meter: Equatable, Identifiable, Sendable {
        /// "claude", "codex" or "openrouter".
        public let id: String
        /// 0 to 100; nil when the last reading is from before the limit renewed.
        public let used: Double?
        /// How long the limit runs, when it is one that renews by the clock.
        public let seconds: Double?
    }

    /// The services that reported a limit. Claude's numbers date from its last
    /// reply; of a limit that has renewed since then nothing is known.
    public func meters(now: Date = Date()) -> [Meter] {
        func meter(_ id: String, _ limits: [(used: Double, seconds: Double?)]) -> Meter? {
            limits.max { $0.used < $1.used }.map { Meter(id: id, used: max(0, min(100, $0.used)), seconds: $0.seconds) }
        }
        let windows = claudeCode?.windows ?? []
        let claude = windows.filter { ($0.resetsAt ?? .infinity) > now.timeIntervalSince1970 }.map { window -> (used: Double, seconds: Double?) in
            let seconds: Double? = window.id == "five_hour" ? 18_000 : window.id.hasPrefix("seven_day") ? 604_800 : nil
            return (window.usedPercent, seconds)
        }
        var codexLimits: [(used: Double, seconds: Double?)] = []
        if codex.state == "ready" {
            codexLimits = (codex.rateLimits ?? []).flatMap(\.windows).map { (100 - $0.remainingPercent, $0.windowSeconds) }
            if let limit = codex.individualLimit { codexLimits.append((100 - limit.remainingPercent, nil)) }
        }
        var routerLimits: [(used: Double, seconds: Double?)] = []
        if openRouter.state == "ready", let limit = openRouter.limit, limit.amount > 0 {
            routerLimits = [((1 - limit.remaining / limit.amount) * 100, nil)]
        }
        let stale = windows.isEmpty ? nil : Meter(id: "claude", used: nil, seconds: nil)
        return [meter("claude", claude) ?? stale, meter("codex", codexLimits), meter("openrouter", routerLimits)].compactMap { $0 }
    }
}
