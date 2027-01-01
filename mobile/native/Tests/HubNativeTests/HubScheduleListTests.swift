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
        XCTAssertEqual(list.coming.map(\.id), ["soon", "brief", "later"], "the brief comes tomorrow")
        XCTAssertEqual(list.repeating.map(\.id), ["brief"])
        XCTAssertEqual(list.watching.map(\.id), ["page", "price"], "an older HUB does not say, so a page counts")
        XCTAssertEqual(list.mail.map(\.what), ["Order"])
        XCTAssertEqual(list.finished.map(\.id), ["old"])
        XCTAssertEqual(list.next.map(\.id), ["soon", "brief", "later"], "a look every hour is not something coming up")
        XCTAssertEqual(HubScheduleWords.rhythm(list.repeating[0].when, calendar: calendar, locale: english).replacingOccurrences(of: "08", with: "8"), "Every day 8:30")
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
        XCTAssertTrue(["8:00", "08:00"].contains(HubScheduleWords.clock("08:00", locale: english)), "as the system writes it")
        XCTAssertEqual(HubScheduleWords.clock("later", locale: english), "later")
        XCTAssertTrue(HubScheduleWords.clock(17, 5, locale: Locale(identifier: "en_US")).hasPrefix("5:05"))
        XCTAssertEqual(HubScheduleWords.joined(["Every day", nil, "", "Smart"]), "Every day\u{00A0}· Smart")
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

    /// Word for word what HUB 1.10.81 answers.
    func testARealAnswerOfHUBIsRead() throws {
        let schedule = try JSONDecoder().decode(HubSchedule.self, from: Data(Self.answer.utf8))
        let list = HubScheduleList(schedule, now: Date(timeIntervalSince1970: 1_798_617_720), calendar: calendar)
        XCTAssertEqual(schedule.settings, true)
        XCTAssertEqual(list.watching.map(\.name), ["Page", "Phone price"])
        XCTAssertEqual(list.watching[0].watch?.value, "300")
        XCTAssertEqual(HubScheduleWords.runner(list.watching[1], names: ["claude-code/opus": "Opus"]), "Opus")
        XCTAssertEqual(list.watching[1].last?.switched?.why, "limit")
        XCTAssertEqual([list.watching[1].tellWhen, HubScheduleWords.stop(list.watching[1].stop)], ["under 30,000", "After it tells me"])
        XCTAssertEqual(list.repeating.map { HubScheduleWords.runner($0) }, ["Study"])
        XCTAssertEqual(list.birthdays.map(\.title), ["Ada's birthday"])
        XCTAssertEqual(list.coming.count, 3)
        XCTAssertEqual(list.mail.map(\.what), ["Order"])
    }

    private static let answer = #"""
        {"revision":8,"settings":true,"heartbeat":{"enabled":false,"everyMinutes":30,"start":"08:00","end":"23:00","timezone":"Europe/Istanbul","checklist":""},"jobs":[{"id":"42f7b6f9-4cb8-426f-bf48-0336f341dd93","name":"Phone price","kind":"task","text":"Look at the price.","when":{"kind":"every","minutes":60},"enabled":true,"state":"active","status":"scheduled","nextAt":1798621200000,"last":{"at":1798617600000,"status":"completed","text":"Still 32,000","quiet":true,"switched":{"from":"own/big","to":"claude-code/other","why":"limit","until":1798646400000}},"sessionId":"hub-automation-42f7b6f9-4cb8-426f-bf48-0336f341dd93-4867d79a-24a4-476d-b0fb-f099fefb926a","model":"main","runsOn":"opus","runner":{"kind":"model","route":{"provider":"claude-code","model":"opus"}},"watching":true,"tellWhen":"under 30,000","stop":{"told":true}},{"id":"63b2cce8-7198-4684-848f-37eac2b87e9c","name":"Page","kind":"task","text":"Tell me.","when":{"kind":"other","summary":"When https://example.com/a changes"},"enabled":true,"state":"active","status":"scheduled","nextAt":1798621200000,"model":"light","runsOn":"light","runner":{"kind":"automatic","route":{"provider":"own","model":"big"}},"watching":true,"watch":{"url":"https://example.com/a","minutes":60,"rule":"below","value":"300"}},{"id":"e8fc34e0-4bf7-4309-949e-7c8c77d0d25f","name":"Ada's birthday (in 5 days)","kind":"reminder","text":"Ada","when":{"kind":"yearly","month":12,"day":31,"hour":9,"minute":0,"timezone":"Europe/Istanbul","summary":"Every year on 31 December at 09:00"},"enabled":true,"state":"active","status":"scheduled","nextAt":1798696800000},{"id":"10e906a5-a1b6-42ea-bcbd-674238417e9b","name":"Brief","kind":"task","text":"News","when":{"kind":"daily","hour":10,"minute":0,"days":[0,1,2,3,4,5,6],"timezone":"Europe/Istanbul"},"enabled":true,"state":"active","status":"scheduled","nextAt":1798700400000,"model":"main","runsOn":"study","runner":{"kind":"mode","modeId":"17c0fa08-5000-4002-9595-132ccc612a4b","title":"Study","icon":"book","route":{"provider":"own","model":"big"}}},{"id":"cdd06b24-67ad-4c51-b487-32f4ae9f5cbb","name":"Call","kind":"reminder","text":"Call the bank","when":{"kind":"once","at":1798722000000},"enabled":true,"state":"active","status":"scheduled","nextAt":1798722000000}],"mail":[{"id":"11111111-1111-4111-8111-111111111111","what":"Order","status":"waiting","createdAt":1798614000000,"until":1798700400000,"sessionId":"chat","account":"a"}]}
        """#
}
