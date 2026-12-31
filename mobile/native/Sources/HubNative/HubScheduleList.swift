import Foundation

/// Why HUB did not take a change to the schedule, in its own words.
public struct HubScheduleFailure: Error, Equatable {
    public let message: String

    public init(answer: Data) {
        struct Answer: Decodable { let detail: String? }
        let detail = (try? JSONDecoder().decode(Answer.self, from: answer))?.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        message = detail.isEmpty ? String(localized: "HUB did not take that change.") : String(detail.prefix(300))
    }
}

/// The Schedule page's four parts: what comes once, what repeats, what HUB
/// looks out for, and the birthdays, one line for each person.
public struct HubScheduleList: Equatable {
    /// One birthday or anniversary with all the reminders that belong to it.
    public struct Birthday: Equatable, Identifiable {
        public let id: String
        /// The name of the reminder on the day itself, without "(in 5 days)".
        public let title: String
        /// The next time the day comes, at midnight. Today counts.
        public let day: Date
        public let jobs: [HubSchedule.Job]
        public var paused: Bool { jobs.allSatisfy { !$0.enabled } }

        /// How many days before the day a reminder comes.
        public func daysBefore(_ job: HubSchedule.Job, calendar: Calendar = .current) -> Int {
            guard let month = job.when.month, let number = job.when.day else { return 0 }
            let year = calendar.component(.year, from: day)
            for candidate in [year, year - 1] {
                guard let date = calendar.date(from: DateComponents(year: candidate, month: month, day: number)),
                      let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: day).day, days >= 0 else { continue }
                return days
            }
            return 0
        }
    }

    public enum Coming: Equatable, Identifiable {
        case job(HubSchedule.Job)
        case birthday(Birthday)

        public var id: String {
            switch self {
            case .job(let job): return job.id
            case .birthday(let birthday): return birthday.id
            }
        }
        /// When it happens.
        public var date: Date? {
            switch self {
            case .job(let job): return job.nextDate
            case .birthday(let birthday): return birthday.day
            }
        }
    }

    public let coming: [Coming]
    public let repeating: [HubSchedule.Job]
    public let watching: [HubSchedule.Job]
    public let mail: [HubSchedule.Mail]
    public let birthdays: [Birthday]
    /// Things that ended in the last days: HUB keeps them three days.
    public let finished: [HubSchedule.Job]
    /// The next things at a time, over the first two parts, soonest first.
    public let next: [Coming]
    public let failing: [HubSchedule.Job]

    /// A birthday joins what is coming up this many days before.
    public static let birthdayNotice = 7

    public init(_ schedule: HubSchedule, now: Date = Date(), calendar: Calendar = .current) {
        let groups = HubBirthdays.group(schedule.jobs, now: now, calendar: calendar)
        let grouped = Set(groups.flatMap(\.jobs).map(\.id))
        let rest = schedule.jobs.filter { !grouped.contains($0.id) }
        let done = rest.filter { $0.state == "completed" }
        let live = rest.filter { $0.state != "completed" }
        let watches = live.filter(\.isWatching)
        let timed = live.filter { !$0.isWatching }
        let today = calendar.startOfDay(for: now)
        let near = groups.filter { group in
            guard !group.paused, let days = calendar.dateComponents([.day], from: today, to: group.day).day else { return false }
            return days <= Self.birthdayNotice
        }
        let once = timed.filter { $0.when.kind == "once" }, again = timed.filter { $0.when.kind != "once" }
        func sorted(_ items: [Coming]) -> [Coming] { items.sorted { ($0.date ?? .distantFuture, $0.id) < ($1.date ?? .distantFuture, $1.id) } }
        // Something that repeats shows here too when it comes today or tomorrow.
        let soon = again.filter { job in
            guard job.enabled, let next = job.nextDate, let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: next)).day else { return false }
            return days <= 1
        }
        coming = sorted((once + soon).map(Coming.job) + near.map(Coming.birthday))
        repeating = again.sorted { ($0.isFailing ? 0 : 1, $0.nextAt ?? .infinity, $0.id) < ($1.isFailing ? 0 : 1, $1.nextAt ?? .infinity, $1.id) }
        watching = watches.sorted { ($0.isFailing ? 0 : 1, $0.name.lowercased(), $0.id) < ($1.isFailing ? 0 : 1, $1.name.lowercased(), $1.id) }
        mail = (schedule.mail ?? []).sorted { ($0.status == "waiting" ? 1 : 0, $0.createdAt) < ($1.status == "waiting" ? 1 : 0, $1.createdAt) }
        birthdays = groups
        finished = done.sorted { ($0.last?.at ?? 0) > ($1.last?.at ?? 0) }
        next = sorted((once + again).filter { $0.enabled && $0.nextAt != nil }.map(Coming.job) + near.map(Coming.birthday))
        failing = live.filter(\.isFailing)
    }

    public var isEmpty: Bool { coming.isEmpty && repeating.isEmpty && watching.isEmpty && mail.isEmpty && birthdays.isEmpty && finished.isEmpty }
}

extension HubSchedule.Job {
    public var nextDate: Date? { nextAt.map { Date(timeIntervalSince1970: $0 / 1_000) } ?? (when.kind == "once" ? when.at.map { Date(timeIntervalSince1970: $0 / 1_000) } : nil) }

    /// An older HUB does not say, so a look every so often or at one page counts.
    public var isWatching: Bool {
        if isReminder { return false }
        return watching ?? (when.kind == "every" || when.kind == "other")
    }

    /// The last run did not work, or HUB stopped trying.
    public var isFailing: Bool {
        guard state != "completed", !isReminder || status == "failed" else { return false }
        return status == "failed" || last?.status == "failed" || state == "paused" && error?.isEmpty == false
    }

    /// Its model has no room left, and it goes on by itself later.
    public var isWaiting: Bool { status == "waiting-credit" || status == "budget-paused" }
}

/// Finds the reminders that belong to one birthday. The assistant makes up to
/// five for each person, days before and on the day, and gives each a name.
enum HubBirthdays {
    private static let words = "birth\\s?day|anniversar|do[ğg]um\\s?g[üu]n|y[ıi]l\\s?d[öo]n[üu]m"
    /// What only says when: "(in 5 days)", "tomorrow:", "5 days before", "yarın".
    private static let notes = [
        #"\(?\b(?:in|after)\s+(\d{1,2})\s+days?\b\)?"#, #"\(?\b(\d{1,2})\s+days?\s+(?:before|left|to go|until|away)\b\)?"#,
        #"\(?\b(\d{1,2})\s+gün\s*(?:önce|sonra|kala|kaldı|var)?\b\)?"#,
    ]
    private static let single = #"\(?\b(?:tomorrow|yarın)\b\)?"#, sameDay = #"\(?\b(?:today|bugün)\b\)?"#

    static func matches(_ job: HubSchedule.Job) -> Bool {
        job.isReminder && job.when.kind == "yearly" && job.when.month != nil && job.when.day != nil
            && (job.name + " " + job.text).range(of: words, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The name without its note, and how many days before the day it comes; nil when it does not say.
    static func read(_ name: String) -> (title: String, before: Int?) {
        var title = name, before: Int?
        for pattern in notes {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = expression.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let whole = Range(match.range, in: title), let number = Range(match.range(at: 1), in: title) else { continue }
            before = Int(title[number])
            title.removeSubrange(whole)
            break
        }
        for (pattern, days) in [(single, 1), (sameDay, 0)] {
            while let range = title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                before = before ?? days
                title.removeSubrange(range)
            }
        }
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":,;.!-–—·()"))
        title = title.trimmingCharacters(in: edges).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (title.isEmpty ? name : title, before)
    }

    /// Who it is about, so "Ada's birthday" and "Remember Ada’s birthday!" are one person.
    static func person(_ title: String) -> String {
        let plain = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "’", with: "'")
        let filler: Set<String> = ["birthday", "birth", "day", "anniversary", "wedding", "dogum", "gunu", "gunune", "gun", "yil", "donumu", "yildonumu", "is", "the", "of", "on",
                                   "reminder", "remember", "hatirlatma", "hatirlat", "happy", "s", "nin", "nun", "in", "un", "its", "it"]
        let names = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !filler.contains($0) }
        return names.joined(separator: " ")
    }

    static func group(_ jobs: [HubSchedule.Job], now: Date, calendar: Calendar) -> [HubScheduleList.Birthday] {
        struct Entry { let job: HubSchedule.Job; let title: String; let before: Int?; let day: Date }
        var people: [String: [Entry]] = [:]
        let today = calendar.startOfDay(for: now)
        for job in jobs where matches(job) {
            let (title, before) = read(job.name)
            var who = person(title)
            if who.isEmpty { who = person(read(job.text).title) }
            // Nobody named: it stays a line of its own.
            if who.isEmpty { who = "id " + job.id }
            // Someone can have a birthday and an anniversary.
            if (job.name + " " + job.text).range(of: "anniversar|y[ıi]l\\s?d[öo]n[üu]m", options: [.regularExpression, .caseInsensitive]) != nil { who += " +" }
            guard let day = next(month: job.when.month!, day: job.when.day!, before: before ?? 0, from: today, calendar: calendar) else { continue }
            people[who, default: []].append(Entry(job: job, title: title, before: before, day: day))
        }
        return people.map { who, entries in
            let named = entries.filter { $0.before != nil }.map(\.day)
            // Without a note the last reminder of the row is the day itself. Some
            // may already have passed this year, so far apart ones do not count.
            let soonest = entries.map(\.day).min()!
            let day = named.first ?? entries.map(\.day).filter { $0.timeIntervalSince(soonest) < 61 * 86_400 }.max()!
            let onDay = entries.first { $0.before == 0 } ?? entries.first { $0.before == nil && $0.day == day }
            let title = onDay?.title ?? entries.map(\.title).min { $0.count < $1.count }!
            return HubScheduleList.Birthday(id: "birthday " + who, title: title, day: day,
                                            jobs: entries.map(\.job).sorted { ($0.nextAt ?? .infinity, $0.id) < ($1.nextAt ?? .infinity, $1.id) })
        }
        .sorted { ($0.day, $0.id) < ($1.day, $1.id) }
    }

    /// The next time the day itself comes, for a reminder `before` days earlier.
    static func next(month: Int, day: Int, before: Int, from today: Date, calendar: Calendar) -> Date? {
        let year = calendar.component(.year, from: today)
        for candidate in (year - 1)...(year + 2) {
            var parts = DateComponents(year: candidate, month: month, day: day)
            // The 29th of February is the 28th in most years.
            if month == 2, day == 29, calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: candidate, month: 2, day: 1))!)?.count == 28 { parts.day = 28 }
            guard let reminder = calendar.date(from: parts), let date = calendar.date(byAdding: .day, value: before, to: reminder) else { return nil }
            if date >= today { return calendar.startOfDay(for: date) }
        }
        return nil
    }
}

extension HubConversationAPI {
    /// Changes single settings of one job; everything else stays.
    public func setSchedule(_ id: String, _ settings: [String: Any]) async throws -> HubSchedule {
        try await changeSchedule(["action": "set", "id": id, "set": settings])
    }
}
