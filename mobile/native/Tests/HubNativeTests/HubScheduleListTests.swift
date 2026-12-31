import XCTest
@testable import HubNative

final class HubScheduleListTests: XCTestCase {
    private let english = Locale(identifier: "en_GB")
    private var calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        value.locale = Locale(identifier: "en_GB")
        return value
    }()
    /// Thursday, 31 December 2026, 12:00 in Istanbul.
    private let now = Date(timeIntervalSince1970: 1_798_707_600)
    private let hour = 3_600_000.0

    private func job(_ id: String, _ name: String, kind: String = "reminder", text: String = "x", when: String, next: Double? = nil, more: String = "") -> String {
        let nextAt = next.map { "\"nextAt\":\($0)," } ?? ""
        return "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"kind\":\"\(kind)\",\"text\":\"\(text)\",\"when\":\(when),\(nextAt)\"enabled\":true,\"state\":\"active\",\"status\":\"scheduled\"\(more)}"
    }
    private func yearly(_ month: Int, _ day: Int) -> String { "{\"kind\":\"yearly\",\"month\":\(month),\"day\":\(day),\"hour\":9,\"minute\":0,\"summary\":\"x\"}" }
    private func schedule(_ jobs: [String], mail: String = "") throws -> HubSchedule {
        try JSONDecoder().decode(HubSchedule.self, from: Data("""
            {"revision":1,"settings":true,"heartbeat":{"enabled":false,"everyMinutes":60,"start":"08:00","end":"23:00","timezone":"UTC","checklist":""},"jobs":[\(jobs.joined(separator: ","))]\(mail)}
            """.utf8))
    }
    private func list(_ jobs: [String], mail: String = "") throws -> HubScheduleList { HubScheduleList(try schedule(jobs, mail: mail), now: now, calendar: calendar) }

    func testEachThingGoesToItsPart() throws {
        let ms = now.timeIntervalSince1970 * 1_000
        let list = try list([
            job("later", "Trip", when: "{\"kind\":\"once\",\"at\":\(ms + 90 * hour)}", next: ms + 90 * hour),
            job("soon", "Call", when: "{\"kind\":\"once\",\"at\":\(ms + hour)}", next: ms + hour),
            job("brief", "Brief", kind: "task", when: #"{"kind":"daily","hour":8,"minute":30,"days":[0,1,2,3,4,5,6]}"#, next: ms + 20 * hour, more: #","watching":false,"runner":{"kind":"mode","modeId":"m","title":"Smart"}"#),
            job("price", "Price", kind: "task", when: #"{"kind":"every","minutes":60}"#, next: ms + hour / 2, more: #","watching":true"#),
            job("page", "Page", kind: "task", when: #"{"kind":"other","summary":"When it changes"}"#),
            job("old", "Done", when: "{\"kind\":\"once\",\"at\":\(ms - hour)}").replacingOccurrences(of: "\"active\"", with: "\"completed\""),
        ], mail: #","mail":[{"id":"w","what":"Order","status":"waiting","createdAt":1,"until":2,"sessionId":"chat"}]"#)
        XCTAssertEqual(list.coming.map(\.id), ["soon", "later"])
        XCTAssertEqual(list.repeating.map(\.id), ["brief"])
        XCTAssertEqual(list.watching.map(\.id), ["page", "price"], "an older HUB does not say, so a page counts")
        XCTAssertEqual(list.mail.map(\.what), ["Order"])
        XCTAssertEqual(list.finished.map(\.id), ["old"])
        XCTAssertEqual(list.next.map(\.id), ["soon", "brief", "later"], "a look every hour is not something coming up")
        XCTAssertEqual(HubScheduleWords.rhythm(list.repeating[0].when, calendar: calendar), "Every day 08:30")
        XCTAssertEqual(HubScheduleWords.runner(list.repeating[0]), "Smart")
    }

    func testABirthdayIsOneLineForEachPersonAndComesUpInItsWeek() throws {
        let list = try list([
            job("a5", "Ada's birthday (in 5 days)", when: yearly(12, 31)), job("a1", "Ada's birthday (tomorrow)", when: yearly(1, 4)), job("a0", "Ada's birthday (today)", when: yearly(1, 5)),
            job("b1", "Tomorrow: Bora’s birthday!", when: yearly(3, 9)), job("b0", "Bora's birthday", when: yearly(3, 10)),
            job("c1", "Ayşe'nin doğum günü yarın", when: yearly(6, 1)), job("c0", "Ayşe doğum günü", when: yearly(6, 2)),
            job("d", "Ada's anniversary", when: yearly(8, 1)),
            job("rent", "Insurance", when: yearly(2, 1)),
        ])
        XCTAssertEqual(list.birthdays.map(\.title), ["Ada's birthday", "Bora's birthday", "Ayşe doğum günü", "Ada's anniversary"])
        XCTAssertEqual(list.birthdays.map(\.jobs.count), [3, 2, 2, 1])
        XCTAssertEqual(list.birthdays.map { calendar.dateComponents([.month, .day], from: $0.day) }.map { [$0.month!, $0.day!] }, [[1, 5], [3, 10], [6, 2], [8, 1]])
        XCTAssertEqual(list.birthdays[0].jobs.map { list.birthdays[0].daysBefore($0, calendar: calendar) }.sorted(), [0, 1, 5])
        XCTAssertEqual(list.coming.map(\.id), [list.birthdays[0].id], "five days away: it is coming up")
        XCTAssertEqual(list.next.count, 1)
        XCTAssertEqual(list.repeating.map(\.id), ["rent"], "something else that comes once a year is no birthday")
        XCTAssertEqual(HubScheduleWords.birthdays(list.birthdays, now: now, calendar: calendar, locale: english), "4 people, next one on 5 January")
    }

    func testBirthdaysOfAWholeWeekAheadAndPastOnes() throws {
        // Two of the three have passed this year already.
        let near = try list([job("p5", "Mina's birthday in 5 days", when: yearly(12, 29)), job("p1", "Mina's birthday tomorrow", when: yearly(1, 2)), job("p0", "Mina's birthday", when: yearly(1, 3))])
        XCTAssertEqual(near.birthdays.count, 1)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: near.birthdays[0].day), DateComponents(year: 2027, month: 1, day: 3))
        let far = try list([job("q", "Noah's birthday", when: yearly(1, 8))])
        XCTAssertTrue(far.coming.isEmpty, "eight days away")
        XCTAssertFalse(try list([job("q", "Noah's birthday", when: yearly(1, 7))]).coming.isEmpty, "a week away")
        // Without a note the last of a row is the day itself.
        let plain = try list([job("r1", "Ece birthday", when: yearly(4, 1)), job("r2", "Ece birthday", when: yearly(4, 4))])
        XCTAssertEqual(calendar.component(.day, from: plain.birthdays[0].day), 4)
    }

    func testTwoPeopleWithOneNameStayApartFromOthers() {
        XCTAssertEqual(HubBirthdays.person("Remember Ada’s birthday!"), HubBirthdays.person("Ada's Birthday"))
        XCTAssertNotEqual(HubBirthdays.person("Ada's birthday"), HubBirthdays.person("Ada Berg's birthday"))
        XCTAssertEqual(HubBirthdays.read("Ada's birthday (in 5 days)").before, 5)
        XCTAssertEqual(HubBirthdays.read("5 days before Ada's birthday").title, "Ada's birthday")
        XCTAssertEqual(HubBirthdays.read("Ada'nın doğum gününe 3 gün kala").before, 3)
    }

    func testAFailedTaskSaysWhenAndASwitchedRunSaysWhy() throws {
        let sunday = now.addingTimeInterval(-4 * 86_400).timeIntervalSince1970 * 1_000
        let failed = try list([job("b", "Backup", kind: "task", when: #"{"kind":"daily","hour":22,"minute":0,"days":[0]}"#, more: ",\"watching\":false,\"last\":{\"at\":\(sunday),\"status\":\"failed\",\"text\":\"No folder\"}")])
        XCTAssertEqual(failed.failing.map(\.id), ["b"])
        XCTAssertEqual(HubScheduleWords.failure(failed.repeating[0], now: now, calendar: calendar, locale: english), "Failed on Sunday. Tap to see why")
        let ms = now.timeIntervalSince1970 * 1_000
        let run = try schedule([job("s", "Brief", kind: "task", when: #"{"kind":"every","minutes":60}"#, more: ",\"last\":{\"at\":\(ms - 720_000),\"status\":\"completed\",\"text\":\"Still 32\",\"quiet\":true,\"switched\":{\"from\":\"own/big\",\"to\":\"codex/gpt\",\"why\":\"unreachable\"}}")]).jobs[0]
        XCTAssertEqual(run.last?.switched?.to, "codex/gpt")
        XCTAssertTrue(HubScheduleWords.watch(run, now: now).hasSuffix("Still 32"))
    }

    func testDaysAndStopsInWords() {
        func day(_ hours: Double) -> String { HubScheduleWords.day(now.addingTimeInterval(hours * 3_600), now: now, calendar: calendar, locale: english) }
        XCTAssertEqual(day(6), "Today 18:00")
        XCTAssertEqual(day(24), "Tomorrow 12:00")
        XCTAssertEqual(day(72), "Sun 12:00")
        XCTAssertEqual(day(24 * 9), "9 Jan")
        XCTAssertEqual(HubScheduleWords.interval(90), "90 min")
        XCTAssertEqual(HubScheduleWords.interval(2_880), "2 days")
        XCTAssertEqual(HubScheduleWords.stop(nil), "Never")
        XCTAssertEqual(HubScheduleWords.stop(HubSchedule.Stop(told: true)), "After it tells me")
        XCTAssertEqual(HubScheduleWords.stop(HubSchedule.Stop(at: (now.timeIntervalSince1970 + 9 * 86_400) * 1_000), now: now, calendar: calendar, locale: english), "9 Jan")
    }

    func testHUBsReasonForRefusingAChangeIsShown() {
        XCTAssertEqual(HubScheduleFailure(answer: Data(#"{"error":"schedule-operation-failed","detail":"Check every 5 minutes or less often"}"#.utf8)).message, "Check every 5 minutes or less often")
        XCTAssertFalse(HubScheduleFailure(answer: Data()).message.isEmpty)
    }

    func testTheScheduleTileWaitsForAHUBThatKnowsIt() {
        XCTAssertFalse(HubHomeTiles().known.contains("schedule"))
        XCTAssertEqual(HubHomeTiles(order: ["stocks", "todo", "schedule"]).shown.prefix(3), ["stocks", "todo", "schedule"])
    }
}
