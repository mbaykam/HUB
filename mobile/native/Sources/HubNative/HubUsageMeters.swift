import Foundation

extension HubUsageSnapshot {
    /// One service's fullest limit, for a quick look.
    public struct Meter: Equatable, Identifiable, Sendable {
        /// "claude", "codex" or "openrouter"; one limit of a service adds its own name, "claude:five_hour".
        public let id: String
        /// 0 to 100; nil when the last reading is from before the limit renewed.
        public let used: Double?
        /// How long the limit runs, when it is one that renews by the clock.
        public let seconds: Double?
        /// What this limit is for when a service has several of a kind, such as "Opus".
        public var part: String? = nil

        public var service: String { String(id.prefix { $0 != ":" }) }
    }

    /// Every limit that was reported, for the user to choose from.
    public func limits(now: Date = Date()) -> [Meter] {
        func share(_ used: Double) -> Double { max(0, min(100, used)) }
        var found = (claudeCode?.windows ?? []).map { window -> Meter in
            let current = (window.resetsAt ?? .infinity) > now.timeIntervalSince1970
            let seconds: Double? = window.id == "five_hour" ? 18_000 : window.id.hasPrefix("seven_day") ? 604_800 : nil
            let rest = window.id == "five_hour" ? "" : window.id.replacingOccurrences(of: "seven_day", with: "")
            let part = rest.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces).capitalized
            return Meter(id: "claude:" + window.id, used: current ? share(window.usedPercent) : nil, seconds: seconds, part: part.isEmpty ? nil : part)
        }
        if codex.state == "ready" {
            for limit in codex.rateLimits ?? [] {
                let name = limit.name ?? limit.id
                for window in limit.windows {
                    found.append(Meter(id: "codex:\(limit.id):\(Int(window.windowSeconds))", used: share(100 - window.remainingPercent),
                                       seconds: window.windowSeconds, part: name.lowercased() == "codex" ? nil : name))
                }
            }
            if let limit = codex.individualLimit { found.append(Meter(id: "codex:spend", used: share(100 - limit.remainingPercent), seconds: nil, part: "spend")) }
        }
        for (id, service) in [("openrouter", openRouter), ("unlid", unlid)] where service.state == "ready" {
            if let limit = service.limit, limit.amount > 0 {
                found.append(Meter(id: id + ":key", used: share((1 - limit.remaining / limit.amount) * 100), seconds: nil, part: "key"))
            }
            if let account = service.account, account.totalCredits > 0 {
                found.append(Meter(id: id + ":credit", used: share(account.totalUsage / account.totalCredits * 100), seconds: nil, part: "credit"))
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
    }

    /// The limits the user chose, in the order they are reported; one that is
    /// missing right now keeps its place without a number. None chosen: the
    /// fullest one of each service.
    public func meters(chosen: [String], now: Date = Date()) -> [Meter] {
        guard !chosen.isEmpty else { return meters(now: now) }
        let all = limits(now: now), here = all.filter { chosen.contains($0.id) }
        return here + chosen.filter { id in !here.contains { $0.id == id } }.map { Meter(id: $0, used: nil, seconds: nil) }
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
