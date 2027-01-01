#if DEBUG && targetEnvironment(simulator)
import Foundation
import HubNative

/// An invented schedule whose settings can really be changed, for the
/// simulator pictures. It follows HUB on the PC (host/schedule.ts), which has
/// its own tests.
final class HubScheduleFixture {
    static let shared = HubScheduleFixture()
    /// HUB before 1.10.81: no single settings, no modes for tasks, no mail.
    static let older = ProcessInfo.processInfo.arguments.contains("--hub-native-older-hub")
    /// The tiles of Home: as the other pictures have it, or as HUB 1.10.81 lists them,
    /// with the schedule below the to-dos.
    static let tiles: [String] = {
        if older { return HubHomeTiles.builtIn }
        guard small || ProcessInfo.processInfo.arguments.contains("--hub-native-schedule-tile") else { return HubHomeTiles.builtIn + HubHomeTiles.later }
        var tiles = HubHomeTiles.builtIn
        tiles.insert("schedule", at: (tiles.firstIndex(of: "todo") ?? 0) + 1)
        return tiles
    }()
    private static let small = ProcessInfo.processInfo.arguments.contains("--hub-native-small-schedule-tile")
    static let tileSizes = small ? ["schedule": "small", "usage": "small"] : [:]
    /// Every chat then shows a reply that another model wrote.
    static let chatAsked = ProcessInfo.processInfo.arguments.contains("--hub-native-second-model")

    private let lock = NSLock()
    private var revision = 4
    private var jobs: [[String: Any]]
    private var mail: [[String: Any]]
    private var heartbeat: [String: Any] = [
        "id": "job-heartbeat", "enabled": true, "everyMinutes": 60, "start": "08:00", "end": "23:00", "timezone": "Europe/Istanbul",
        "checklist": "Anything due today in my planner I have not done\nReplies I am waiting for in mail",
        "last": ["at": HubScheduleFixture.now - 1_200_000, "status": "completed", "text": "Nothing needed your attention.", "quiet": true] as [String: Any],
    ]

    private static let now = Date().timeIntervalSince1970 * 1_000
    private static let smart: [String: Any] = ["kind": "mode", "modeId": "11111111-1111-4111-8111-111111111111", "title": "Smart", "icon": "sparkles",
                                               "route": ["provider": "fixture", "model": "fixture-model"]]
    private static let automatic: [String: Any] = ["kind": "automatic", "route": ["provider": "fixture", "model": "fixture-small"]]

    private init() {
        let now = Self.now, calendar = Calendar.current
        func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Double {
            let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: Date()))!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!.timeIntervalSince1970 * 1_000
        }
        func job(_ id: String, _ name: String, _ kind: String, _ text: String, _ when: [String: Any], _ next: Double, _ more: [String: Any] = [:]) -> [String: Any] {
            let base: [String: Any] = ["id": id, "name": name, "kind": kind, "text": text, "when": when, "enabled": true, "state": "active", "status": "scheduled", "nextAt": next]
            return base.merging(more) { $1 }
        }
        func daily(_ hour: Int, _ minute: Int, _ days: [Int] = Array(0...6)) -> [String: Any] { ["kind": "daily", "hour": hour, "minute": minute, "days": days, "timezone": "Europe/Istanbul"] }
        func ran(_ hours: Double, _ text: String, _ more: [String: Any] = [:]) -> [String: Any] {
            let base: [String: Any] = ["at": now - hours * 3_600_000, "status": "completed", "text": text]
            return base.merging(more) { $1 }
        }
        var list: [[String: Any]] = [
            job("job-reminder", "Call the workshop", "reminder", "Ask whether the birch shelf is ready.", ["kind": "once", "at": at(1, 10)], at(1, 10), ["sourceSessionId": "fixture-work"]),
            job("job-once", "Compare the train tickets", "task", "Compare the prices for the coast on both days.", ["kind": "once", "at": at(3, 18, 30)], at(3, 18, 30), ["runner": Self.smart, "runsOn": "fixture-model"]),
            job("job-task", "Morning brief", "task", "Find the three most important tech headlines and summarize them.", daily(8, 30), at(1, 8, 30),
                ["runner": Self.smart, "runsOn": "fixture-model", "sessionId": "fixture-work",
                 "last": ran(5, "Three things today: the coast trains run again, rain from noon, and your parcel is at the shop.",
                             ["switched": ["from": "fixture/fixture-model", "to": "other/other-model", "why": "limit", "until": now + 7_200_000] as [String: Any]])]),
            job("job-backup", "Backup report", "task", "Check that last night's backup is there.", daily(22, 0, [0]), at(3, 22),
                ["runner": Self.automatic, "runsOn": "fixture-small", "sessionId": "fixture-work", "askedIn": "fixture-thesis-thread", "error": "The backup folder could not be opened.", "status": "failed",
                 "scripts": [["path": "C:\\Jobs\\list-backups.ps1", "approved": now - 90_000_000], ["path": "C:\\Jobs\\check-copy.ps1"]] as [[String: Any]],
                 "last": ["at": now - 3 * 86_400_000, "status": "failed", "text": "The backup folder could not be opened."] as [String: Any]]),
            job("job-rent", "Pay the rent", "reminder", "Rent is due today.", ["kind": "monthly", "day": 1, "hour": 9, "minute": 0, "timezone": "Europe/Istanbul", "summary": ""], at(12, 9)),
            job("job-watch", "Price of the blue headphones", "task", "Look at the price in the three shops.", ["kind": "every", "minutes": 180], now + 3_600_000,
                ["runner": Self.automatic, "runsOn": "fixture-small", "watching": true, "sessionId": "fixture-work", "tellWhen": "Only when it is under 3,000", "stop": ["told": true],
                 "last": ran(0.2, "Still 3,250 in all three", ["quiet": true])]),
            job("job-page", "Concert tickets", "task", "Tell me when tickets are on sale.", ["kind": "other", "summary": "When https://example.com/tickets changes"], now + 1_800_000,
                ["runner": Self.automatic, "runsOn": "fixture-small", "watching": true, "checkedAt": now - 720_000,
                 "watch": ["url": "https://example.com/tickets", "minutes": 60, "rule": "contains", "value": "Buy now"] as [String: Any]]),
        ]
        // Fourteen invented people, three reminders each; the first is in three days.
        for (index, name) in ["Ada", "Bora", "Cem", "Defne", "Ece", "Felix", "Greta", "Hugo", "Ida", "Jonas", "Kaya", "Lale", "Mina", "Noah"].enumerated() {
            let day = calendar.date(byAdding: .day, value: index == 0 ? 3 : index * 24, to: Date())!
            for before in [5, 1, 0] {
                let date = calendar.date(byAdding: .day, value: -before, to: day)!, parts = calendar.dateComponents([.month, .day], from: date)
                let note = before == 0 ? "today" : before == 1 ? "tomorrow" : "in \(before) days"
                let next = date < Date() ? calendar.date(byAdding: .year, value: 1, to: date)! : date
                list.append(job("birthday-\(name)-\(before)", "\(name)'s birthday (\(note))", "reminder", "\(name)'s birthday", [
                    "kind": "yearly", "month": parts.month ?? 1, "day": parts.day ?? 1, "hour": 9, "minute": 0, "timezone": "Europe/Istanbul", "summary": "Every year"], next.timeIntervalSince1970 * 1_000))
            }
        }
        jobs = list
        mail = [["id": "mail-1", "what": "Order confirmation", "status": "waiting", "createdAt": now - 7_200_000, "until": now + 2 * 86_400_000,
                 "checkedAt": now - 120_000, "sessionId": "fixture-work"],
                ["id": "mail-2", "what": "New flat listings", "status": "waiting", "createdAt": now - 90_000_000, "until": now + 300_000_000_000, "repeats": true,
                 "checkedAt": now - 120_000, "sessionId": "fixture-work", "found": ["from": "alerts@homes.example", "subject": "Two rooms near the park"]]]
    }

    func answer(for request: URLRequest, body: () -> [String: Any]?) -> Data? {
        guard request.url?.path == "/api/hub/schedule", request.value(forHTTPHeaderField: "x-hub-schedule") == "1" else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if request.httpMethod != "POST", request.url?.query?.hasPrefix("job=") == true { return Self.history }
        if request.httpMethod == "POST" {
            guard let command = body() else { return nil }
            change(command)
            revision += 1
        }
        var view: [String: Any] = ["revision": revision, "heartbeat": heartbeat, "jobs": jobs]
        if Self.older {
            view["jobs"] = jobs.map { job in job.filter { !["runner", "watching", "watch", "checkedAt", "tellWhen", "stop"].contains($0.key) } }
        } else {
            view["settings"] = true
            view["mail"] = mail
        }
        return try? JSONSerialization.data(withJSONObject: view)
    }

    private func change(_ command: [String: Any]) {
        let id = command["id"] as? String, index = jobs.firstIndex { $0["id"] as? String == id }
        switch command["action"] as? String {
        case "set":
            guard let index, let set = command["set"] as? [String: Any] else { return }
            for (key, value) in set {
                switch key {
                case "minutes": jobs[index]["when"] = ["kind": "every", "minutes": value]
                case "runner":
                    let runner = value as? [String: Any] ?? [:]
                    jobs[index]["runner"] = runner["kind"] as? String == "mode" ? Self.smart : runner["kind"] as? String == "automatic" ? Self.automatic : runner
                default: jobs[index][key] = value is NSNull || value as? String == "" ? nil : value
                }
            }
        case "pause", "resume":
            guard let index else { return }
            let on = command["action"] as? String == "resume"
            jobs[index]["enabled"] = on
            jobs[index]["state"] = on ? "active" : "paused"
        case "script":
            guard let index, let list = jobs[index]["scripts"] as? [[String: Any]] else { return }
            jobs[index]["scripts"] = list.map { one -> [String: Any] in
                guard one["path"] as? String == command["path"] as? String, let path = one["path"] else { return one }
                let answer = command["approve"] as? Bool == true ? "approved" : "denied"
                return ["path": path, answer: Self.now] as [String: Any]
            }
        case "delete": if let index { jobs.remove(at: index) }
        case "mail-cancel": mail.removeAll { $0["id"] as? String == id }
        case "heartbeat": heartbeat.merge(command["heartbeat"] as? [String: Any] ?? [:]) { $1 }
        default: break
        }
    }

    private static var history: Data? {
        let hour = 3_600_000.0
        return try? JSONSerialization.data(withJSONObject: ["runs": [
            ["id": "r4", "at": now - 72 * hour, "seconds": 9, "status": "failed", "error": "The backup folder could not be opened.", "did": ["hub_run_script"], "sessionId": "fixture-work"],
            ["id": "r3", "at": now - 96 * hour, "seconds": 48, "status": "completed", "quiet": true, "text": "Nothing needed your attention.", "did": ["hub_run_script 2", "read"], "sessionId": "fixture-work"],
            ["id": "r2", "at": now - 120 * hour, "seconds": 75, "status": "completed", "text": "Last night's backup is 2 GB smaller than usual. The photo folder is missing in it.", "did": ["hub_run_script 2", "web_fetch 3"], "sessionId": "fixture-work"],
        ] as [[String: Any]]])
    }

    /// Two turns: one that broke off and went on with the second model, and one
    /// that started on it.
    static func chat(now: Int) -> Data {
        func event(_ type: String, _ seq: Int, _ data: [String: Any]) -> [String: Any] {
            ["event": ["type": type, "seq": seq, "time": now - (40 - seq) * 1_000, "data": data] as [String: Any]]
        }
        func asked(_ seq: Int, _ words: String) -> [String: Any] {
            event("user/message", seq, ["source": ["kind": "user"], "content": [["type": "text", "text": words]]])
        }
        func said(_ seq: Int, _ turn: Int, _ words: String) -> [String: Any] {
            event("assistant/message", seq, ["turn": turn, "message": ["content": [["type": "text", "text": words]]]])
        }
        func switched(_ seq: Int, _ turn: Int, _ why: String) -> [[String: Any]] {
            let key = #"hub-fallback:{"from":"Sample Large","to":"Another Model","why":"\#(why)","mode":"Smart","until":\#(now + 7_200_000)}"#
            let failure = ["code": "subscription-limit", "message": "You have hit your usage limit."]
            return [event("llm/retry", seq, ["turn": turn, "step": 1, "retry": 1, "maxRetries": 1, "delayMs": 0, "policyKey": key, "failure": failure]),
                    event("llm/retry-started", seq + 1, ["turn": turn, "step": 1, "retry": 1])]
        }
        var records = [asked(1, "Which of the two shelves holds more?"), event("turn/start", 2, ["turn": 1])]
        records += switched(3, 1, "limit")
        records += [said(5, 1, "The birch one: 18 kg on each board, against 12 kg for pine of the same thickness."), event("turn/end", 6, ["turn": 1, "reason": ["kind": "completed"]]),
                    asked(7, "And which is easier to sand?"), event("turn/start", 8, ["turn": 2])]
        records += switched(9, 2, "unreachable")
        records += [said(11, 2, "Pine. It is softer, so it takes less work, but it also dents more easily."), event("turn/end", 12, ["turn": 2, "reason": ["kind": "completed"]])]
        return (try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "records": records] as [String: Any])) ?? Data()
    }
}
#endif
