import Foundation

/// The short lines of the Schedule page.
public enum HubScheduleWords {
    /// "Today 18:00", "Tomorrow 09:00", "Fri 09:00", then "Jan 9".
    public static func day(_ date: Date, time: Bool = true, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var clock = Date.FormatStyle(date: .omitted, time: .shortened), week = Date.FormatStyle().weekday(.abbreviated), plain = Date.FormatStyle().day().month(.abbreviated)
        if calendar.component(.year, from: date) != calendar.component(.year, from: now), abs(date.timeIntervalSince(now)) > 180 * 86_400 { plain = plain.year() }
        clock.locale = locale; week.locale = locale; plain.locale = locale
        clock.timeZone = calendar.timeZone; week.timeZone = calendar.timeZone; plain.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let name: String
        switch days {
        case 0: name = String(localized: "Today")
        case 1: name = String(localized: "Tomorrow")
        case -1: name = String(localized: "Yesterday")
        case 2...6: name = date.formatted(week)
        default: return date.formatted(plain)
        }
        return time ? name + " " + date.formatted(clock) : name
    }

    public static func interval(_ minutes: Int) -> String {
        if minutes % 10_080 == 0, minutes > 0 { return minutes == 10_080 ? String(localized: "week") : String(localized: "\(minutes / 10_080) weeks") }
        if minutes % 1_440 == 0, minutes > 0 { return minutes == 1_440 ? String(localized: "day") : String(localized: "\(minutes / 1_440) days") }
        if minutes % 60 == 0, minutes > 0 { return minutes == 60 ? String(localized: "hour") : String(localized: "\(minutes / 60) hours") }
        return String(localized: "\(minutes) min")
    }

    /// A time of day as this iPhone writes it: "08:30" or "8:30 AM".
    public static func clock(_ hour: Int, _ minute: Int, locale: Locale = .current) -> String {
        let zone = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.timeZone = zone
        guard let date = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: hour, minute: minute)) else { return "" }
        return date.formatted(style)
    }

    /// The same for a time HUB keeps as "08:00".
    public static func clock(_ time: String, locale: Locale = .current) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? clock(parts[0], parts[1], locale: locale) : time
    }

    /// Several facts in one line. A line that breaks does not start with a dot.
    public static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\u{00A0}· ")
    }

    /// How often something repeats, without its next date.
    public static func rhythm(_ when: HubSchedule.When, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = clock(when.hour ?? 0, when.minute ?? 0, locale: locale)
        switch when.kind {
        case "every": return String(localized: "Every \(interval(when.minutes ?? 60))")
        case "daily": return days(when.days ?? Array(0...6), calendar: calendar) + " " + time
        case "monthly": return String(localized: "Every month on day \(when.day ?? 1), \(time)")
        case "yearly":
            let names = calendar.shortMonthSymbols, month = (when.month ?? 1) - 1
            return String(localized: "Every year on \(names.indices.contains(month) ? names[month] : "") \(when.day ?? 1), \(time)")
        case "once": return String(localized: "Once")
        default: return when.summary ?? String(localized: "Automation")
        }
    }

    /// Its date, or how often it comes, and whether it is paused.
    public static func when(_ job: HubSchedule.Job, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var line = rhythm(job.when, calendar: calendar, locale: locale)
        if job.when.kind == "once" {
            line = job.nextDate.map { day($0, now: now, calendar: calendar, locale: locale) } ?? line
            if job.state == "completed" { line += " · " + String(localized: "done") }
        }
        return job.enabled || job.state == "completed" ? line : line + " · " + String(localized: "paused")
    }

    public static func days(_ days: [Int], calendar: Calendar = .current) -> String {
        let set = Set(days)
        if set.count == 7 { return String(localized: "Every day") }
        if set == [1, 2, 3, 4, 5] { return String(localized: "Weekdays") }
        if set == [0, 6] { return String(localized: "Weekends") }
        let names = calendar.shortWeekdaySymbols
        return days.sorted().compactMap { names.indices.contains($0) ? names[$0] : nil }.joined(separator: ", ")
    }

    /// "12 min ago", "yesterday". Just now is not "in 0 seconds".
    public static func ago(_ milliseconds: Double, now: Date = Date(), locale: Locale = .current) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1_000)
        guard now.timeIntervalSince(date) >= 60 else { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = locale
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// What a task runs on: "Automatic", the name of a mode, or a model.
    public static func runner(_ job: HubSchedule.Job, names: [String: String] = [:]) -> String? {
        let model = job.runner?.route.flatMap { names[$0.provider + "/" + $0.model] } ?? job.runsOn?.capitalized
        switch job.runner?.kind {
        case "automatic": return String(localized: "Automatic")
        case "mode": return job.runner?.title ?? model
        default: return model
        }
    }

    /// The second line of something HUB looks out for.
    public static func watch(_ job: HubSchedule.Job, now: Date = Date()) -> String {
        if job.isFailing { return failure(job, now: now) }
        if !job.enabled { return String(localized: "Paused") }
        if job.isWaiting { return String(localized: "Waits until its model can be used again") }
        let at = max(job.last?.at ?? 0, job.checkedAt ?? 0)
        guard at > 0 else { return String(localized: "Not checked yet") }
        let when = ago(at, now: now)
        // A page is looked at between runs; nothing there changed.
        if let last = job.last, last.at >= (job.checkedAt ?? 0), last.quiet != true, last.text != "Nothing needed your attention." {
            return String(localized: "Told you \(when)")
        }
        return String(localized: "Checked \(when): \(seen(job))")
    }

    private static func seen(_ job: HubSchedule.Job) -> String {
        guard let text = job.last?.text, job.last?.quiet == true, text != "Nothing needed your attention.", text.count <= 60 else { return String(localized: "no change") }
        return text
    }

    /// "Failed on Sunday. Tap to see why".
    public static func failure(_ job: HubSchedule.Job, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard job.last?.status == "failed", let at = job.last?.at else { return String(localized: "Did not work. Tap to see why") }
        let date = Date(timeIntervalSince1970: at / 1_000)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return String(localized: "Failed today. Tap to see why") }
        if days == 1 { return String(localized: "Failed yesterday. Tap to see why") }
        var style = days < 7 ? Date.FormatStyle().weekday(.wide) : Date.FormatStyle().day().month(.abbreviated)
        style.locale = locale
        style.timeZone = calendar.timeZone
        return String(localized: "Failed on \(date.formatted(style)). Tap to see why")
    }

    public static func mail(_ mail: HubSchedule.Mail, now: Date = Date()) -> String {
        if mail.failing == true { return String(localized: "HUB cannot read your mail right now") }
        if mail.repeats == true, mail.status == "waiting" {
            return mail.found.map { String(localized: "Last one: \($0.subject)") } ?? String(localized: "Tells you about each new one")
        }
        switch mail.status {
        case "arrived": return mail.found.map { String(localized: "Arrived: \($0.subject)") } ?? String(localized: "Arrived")
        case "expired": return String(localized: "Did not come")
        default: return String(localized: "Not here yet")
        }
    }

    /// When a task ends by itself.
    public static func stop(_ stop: HubSchedule.Stop?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let end = stop?.at.map { day(Date(timeIntervalSince1970: $0 / 1_000), time: false, now: now, calendar: calendar, locale: locale) }
        switch (stop?.told == true, end) {
        case (true, let end?): return String(localized: "After it tells me, or \(end)")
        case (true, nil): return String(localized: "After it tells me")
        case (false, let end?): return end
        case (false, nil): return String(localized: "Never")
        }
    }

    /// "14 people, next one on January 9"
    public static func birthdays(_ all: [HubScheduleList.Birthday], now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let next = all.first(where: { !$0.paused }) ?? all.first else { return "" }
        var style = Date.FormatStyle().day().month(.wide)
        style.locale = locale
        style.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: next.day).day ?? 0
        let when = days == 0 ? String(localized: "today") : days == 1 ? String(localized: "tomorrow") : String(localized: "on \(next.day.formatted(style))")
        return all.count == 1 ? String(localized: "1 person, \(when)") : String(localized: "\(all.count) people, next one \(when)")
    }
}
