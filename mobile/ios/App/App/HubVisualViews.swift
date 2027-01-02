import SwiftUI
import HubNative

/// The visuals of one reply, under its words.
struct HubVisualsView: View {
    let visuals: [HubVisual]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(visuals.enumerated()), id: \.offset) { HubVisualCard(visual: $0.element) }
        }
        // Without this the name of the group covers the names inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.chat.visuals")
    }
}

/// One visual in the chat; its heading opens it over the whole screen.
private struct HubVisualCard: View {
    let visual: HubVisual
    @State private var fullScreen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { fullScreen = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(visual.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.icon)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens it over the whole screen")
            .accessibilityIdentifier("hub.visual.open")
            HubVisualContent(visual: visual, large: false)
            HubVisualFooter(visual: visual)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HubWorkspacePalette.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .fullScreenCover(isPresented: $fullScreen) { HubVisualPage(visual: visual) }
    }
}

private struct HubVisualPage: View {
    let visual: HubVisual
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubNavigation {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HubVisualContent(visual: visual, large: true)
                    HubVisualFooter(visual: visual)
                }
                .padding(16)
            }
            .hubBackdrop()
            .navigationTitle(visual.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("hub.visual.done") } }
        }
        .preferredColorScheme(.dark)
    }
}

private struct HubVisualContent: View {
    let visual: HubVisual
    let large: Bool

    var body: some View {
        switch visual.type {
        case .sizes: HubSizesDrawing(visual: visual, large: large)
        case .chart: if visual.chart == "line" { HubLineChart(visual: visual, large: large) } else { HubBarChart(visual: visual, large: large) }
        case .steps, .timeline: HubStepsDrawing(visual: visual)
        case .map: HubMapVisual(visual: visual, large: large)
        case .weather: HubWeatherDrawing(items: visual.items)
        case .dates: HubDatesDrawing(items: visual.items)
        }
    }
}

/// What else belongs to it: a line of explanation, whether its numbers are
/// rounded, and the page they come from.
private struct HubVisualFooter: View {
    let visual: HubVisual

    var body: some View {
        if visual.note != nil || visual.approximate == true || visual.source != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let note = visual.note { Text(note) }
                if visual.approximate == true { Label("Approximate values", systemImage: "plusminus") }
                if let source = visual.source, let host = source.host {
                    Link(destination: source) { Text("Source: \(host.replacingOccurrences(of: "www.", with: ""))").foregroundStyle(HubWorkspacePalette.accent) }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// Steps with their state, or moments in time, along one line.
private struct HubStepsDrawing: View {
    let visual: HubVisual

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visual.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        mark(index, item)
                        if index < visual.items.count - 1 { Rectangle().fill(HubWorkspacePalette.line).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        if let when = item.when { Text(when).font(.footnote.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent) }
                        Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(item.state == "done" ? Color.secondary : Color.white)
                        if let note = item.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .padding(.top, 3)
                    .padding(.bottom, index < visual.items.count - 1 ? 16 : 0)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityValue(item.state == "done" ? Text("Done") : item.state == "now" ? Text("Now") : Text(""))
            }
        }
    }

    @ViewBuilder private func mark(_ index: Int, _ item: HubVisual.Item) -> some View {
        if visual.type == .timeline && item.state == nil {
            Circle().fill(HubWorkspacePalette.accent).frame(width: 10, height: 10).frame(width: 26, height: 26)
        } else if item.state == "done" {
            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(HubWorkspacePalette.icon)
                .frame(width: 26, height: 26).background(HubWorkspacePalette.line, in: Circle())
        } else {
            let now = item.state == "now"
            Text("\(index + 1)").font(.footnote.weight(.bold)).foregroundStyle(now ? HubWorkspacePalette.onAccent : .white)
                .frame(width: 26, height: 26)
                .background(now ? HubWorkspacePalette.accent : HubWorkspacePalette.line, in: Circle())
        }
    }
}

/// The weather now, and a row for each day with its range on one common scale.
private struct HubWeatherDrawing: View {
    let items: [HubVisual.Item]

    private var days: [HubVisual.Item] { items.filter { $0.high != nil && $0.low != nil } }

    var body: some View {
        let low = days.compactMap(\.low).min() ?? 0, high = max(days.compactMap(\.high).max() ?? 1, low + 1)
        VStack(alignment: .leading, spacing: 12) {
            if let now = items.first(where: { $0.value != nil }), let value = now.value {
                HStack(spacing: 12) {
                    symbol(now.symbol).font(.system(size: 34))
                    Text(degrees(value)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(now.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("Now").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                HStack(spacing: 10) {
                    Text(weekday(day)).font(.subheadline).frame(width: 48, alignment: .leading)
                    symbol(day.symbol).font(.body).frame(width: 28)
                    Text(day.rain.map { $0 >= 10 ? HubVisual.number($0, unit: "%") : "" } ?? "").font(.footnote).foregroundStyle(HubTint.blue).frame(width: 38, alignment: .leading)
                    Text(degrees(day.low ?? 0)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().frame(width: 34, alignment: .trailing)
                    GeometryReader { space in
                        let start = CGFloat(((day.low ?? low) - low) / (high - low)), end = CGFloat(((day.high ?? high) - low) / (high - low))
                        ZStack(alignment: .leading) {
                            Capsule().fill(HubWorkspacePalette.line)
                            Capsule().fill(LinearGradient(colors: [HubTint.blue, HubTint.warm], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(6, space.size.width * (end - start))).offset(x: min(space.size.width - 6, space.size.width * start))
                        }
                    }
                    .frame(height: 5)
                    Text(degrees(day.high ?? 0)).font(.subheadline).monospacedDigit().frame(width: 34, alignment: .trailing)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(weekday(day)): \(degrees(day.low ?? 0)) to \(degrees(day.high ?? 0)), rain \(HubVisual.number(day.rain ?? 0, unit: "%"))"))
            }
        }
    }

    private func symbol(_ name: String?) -> some View { Image(systemName: name ?? "cloud.fill").symbolRenderingMode(.multicolor).accessibilityHidden(true) }
    private func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
    private func weekday(_ item: HubVisual.Item) -> String {
        guard let day = item.start.flatMap(HubVisualDay.init)?.date else { return item.name }
        return Calendar.current.isDateInToday(day) ? String(localized: "Today") : day.formatted(.dateTime.weekday(.abbreviated))
    }
}

/// Appointments and dates, each with its day on the left.
private struct HubDatesDrawing: View {
    let items: [HubVisual.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let start = item.start.flatMap(HubVisualDay.init) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Text(start.date.formatted(.dateTime.month(.abbreviated))).font(.caption2.weight(.semibold)).foregroundStyle(HubWorkspacePalette.accent)
                            Text(start.date.formatted(.dateTime.day())).font(.title3.weight(.semibold)).monospacedDigit()
                        }
                        .frame(width: 46, height: 46)
                        .background(HubWorkspacePalette.line, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline.weight(.semibold))
                            Text(time(start, item.end.flatMap(HubVisualDay.init))).font(.footnote).foregroundStyle(.secondary)
                            if let place = item.place { Label(place, systemImage: "mappin").font(.footnote).foregroundStyle(.secondary) }
                            if let note = item.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func time(_ start: HubVisualDay, _ end: HubVisualDay?) -> String {
        let weekday = start.date.formatted(.dateTime.weekday(.wide))
        let same = end.map { Calendar.current.isDate($0.date, inSameDayAs: start.date) } ?? true
        var text = start.hasTime ? weekday + ", " + start.date.formatted(date: .omitted, time: .shortened) : weekday
        if let end {
            if !same { text += " – " + end.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) }
            else if end.hasTime, end != start { text += " – " + end.date.formatted(date: .omitted, time: .shortened) }
        }
        return text
    }
}
