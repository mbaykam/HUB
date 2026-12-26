import Foundation

public enum HubWhen: Hashable, Sendable {
    case today, yesterday, week, thirtyDays, month(Int), year(Int)

    public init(_ milliseconds: Double, now: Date = Date(), calendar: Calendar = .current) {
        let date = Date(timeIntervalSince1970: milliseconds / 1_000)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { self = .today }
        else if days == 1 { self = .yesterday }
        else if days <= 7 { self = .week }
        else if days <= 30 { self = .thirtyDays }
        else {
            let year = calendar.component(.year, from: date)
            self = year == calendar.component(.year, from: now) ? .month(calendar.component(.month, from: date)) : .year(year)
        }
    }
}

/// Notes or chats under the time they last changed, newest first.
public struct HubDayGroup<Item>: Identifiable {
    public let id: HubWhen
    public var items: [Item]

    public static func groups(_ items: [Item], now: Date = Date(), calendar: Calendar = .current, at: (Item) -> Double) -> [HubDayGroup<Item>] {
        var found: [HubDayGroup<Item>] = []
        for item in items.sorted(by: { at($0) > at($1) }) {
            let when = HubWhen(at(item), now: now, calendar: calendar)
            if found.last?.id == when { found[found.count - 1].items.append(item) } else { found.append(HubDayGroup(id: when, items: [item])) }
        }
        return found
    }
}
