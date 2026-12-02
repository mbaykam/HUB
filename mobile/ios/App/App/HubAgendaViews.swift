import SwiftUI
import HubNative

/// Days that matter beyond the user's own plans: Turkey's fixed national
/// holidays, shown when the phone is set to Turkey. Religious holidays move
/// with the lunar calendar and are left to the user's own events.
enum HubSpecialDays {
    struct Holiday: Identifiable {
        let month: Int
        let day: Int
        let title: String
        var id: String { "\(month)-\(day)" }
    }

    static let turkey: [Holiday] = [
        Holiday(month: 1, day: 1, title: "Yılbaşı"),
        Holiday(month: 4, day: 23, title: "Ulusal Egemenlik ve Çocuk Bayramı"),
        Holiday(month: 5, day: 1, title: "Emek ve Dayanışma Günü"),
        Holiday(month: 5, day: 19, title: "Atatürk'ü Anma, Gençlik ve Spor Bayramı"),
        Holiday(month: 7, day: 15, title: "Demokrasi ve Milli Birlik Günü"),
        Holiday(month: 8, day: 30, title: "Zafer Bayramı"),
        Holiday(month: 10, day: 29, title: "Cumhuriyet Bayramı"),
    ]

    static var showsTurkey: Bool {
        TimeZone.current.identifier == "Europe/Istanbul" || Locale.current.regionCode == "TR"
    }

    static func holiday(on date: Date) -> Holiday? {
        guard showsTurkey else { return nil }
        let parts = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: date)
        return turkey.first { $0.month == parts.month && $0.day == parts.day }
    }

    /// An event that comes back every year (a birthday, an anniversary) is a special day.
    static func isSpecial(_ item: HubHomePlanner.Item) -> Bool { item.repeat == "yearly" }

    static func symbol(for item: HubHomePlanner.Item) -> String {
        let title = item.title.lowercased(with: Locale(identifier: "tr"))
        if title.contains("doğum") || title.contains("birthday") { return "gift.fill" }
        if title.contains("yıldönüm") || title.contains("anniversary") { return "heart.fill" }
        return "star.fill"
    }

    static let tint = Color(red: 1.0, green: 0.55, blue: 0.35)

    /// Everything ahead from today on, nearest first, within `days`: every
    /// event on the agenda (its next date for a repeating one) and holidays.
    /// Birthdays and holidays keep their own symbol; other events a calendar.
    static func upcoming(_ items: [HubHomePlanner.Item], within days: Int = 60, from now: Date = Date()) -> [(date: Date, title: String, symbol: String)] {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: days, to: today) else { return [] }
        var found: [(date: Date, title: String, symbol: String)] = []
        for item in items where item.kind == "event" && !item.deleted && item.state == "open" {
            if let next = item.nextOccurrence(from: today), next <= limit {
                found.append((next, item.title, isSpecial(item) ? symbol(for: item) : "calendar"))
            }
        }
        if showsTurkey {
            var day = today
            while day <= limit {
                if let holiday = holiday(on: day) { found.append((day, holiday.title, "flag.fill")) }
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? limit.addingTimeInterval(86_400)
            }
        }
        return found.sorted { $0.date < $1.date }
    }

    /// "Today", "Tomorrow" or "in 12 days".
    static func countdown(to date: Date, from now: Date = Date()) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days <= 0 { return String(localized: "Today") }
        if days == 1 { return String(localized: "Tomorrow") }
        return String(format: String(localized: "in %lld days"), days)
    }
}

/// Opens directions to a place in Google Maps, or on the web when the app is missing.
@MainActor
enum HubMaps {
    static func directions(to place: String) {
        let links = HubPlannerDraft.mapsLinks(for: place)
        guard let web = links.web else { return }
        guard let app = links.app else { UIApplication.shared.open(web); return }
        UIApplication.shared.open(app) { opened in
            if !opened { UIApplication.shared.open(web) }
        }
    }
}

/// A month of days with a dot for plans and a coloured ring for special days.
struct HubMonthGrid: View {
    @Binding var selection: Date
    let busy: (Date) -> Bool
    let special: (Date) -> Bool
    let accent: Color

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.firstWeekday = 2
        return value
    }

    private var days: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: selection),
              let count = calendar.range(of: .day, in: .month, for: selection)?.count else { return [] }
        let weekday = calendar.component(.weekday, from: interval.start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading)
            + (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                        .font(.caption2.weight(.medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 40) }
                }
            }
        }
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            step(value.translation.width < 0 ? 1 : -1)
        })
    }

    private func cell(_ day: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: selection)
        let today = calendar.isDateInToday(day)
        let isSpecial = special(day)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { selection = day }
        } label: {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(selected || today ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(selected ? HubWorkspacePalette.onAccent : today ? accent : .primary)
                    .frame(width: 32, height: 32)
                    .background {
                        if selected { Circle().fill(accent) }
                        else if isSpecial { Circle().fill(HubSpecialDays.tint.opacity(0.22)) }
                    }
                    .overlay { if isSpecial && !selected { Circle().strokeBorder(HubSpecialDays.tint, lineWidth: 1.2) } }
                Circle().fill(accent).frame(width: 4, height: 4).opacity(busy(day) ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (isSpecial ? ", special day" : "") + (busy(day) ? ", has plans" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func step(_ months: Int) {
        withAnimation(.easeInOut(duration: 0.2)) {
            selection = calendar.date(byAdding: .month, value: months, to: selection) ?? selection
        }
    }
}
