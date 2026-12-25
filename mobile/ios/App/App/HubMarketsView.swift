import SwiftUI
import HubNative

/// The prices you follow, as HUB on the PC last read them.
@MainActor
final class HubMarketsModel: ObservableObject {
    @Published private(set) var value: HubMarkets?
    @Published private(set) var failed = false
    @Published private(set) var busy = false
    @Published var error: String?
    var api: HubConversationAPI?

    /// Opens with the prices shown last time; each panel says when they are from.
    func restore(_ api: HubConversationAPI) {
        self.api = api
        value = api.saved(.markets)
        failed = false
    }

    func reset() {
        api = nil
        value = nil
        error = nil
    }

    func load() async {
        guard let api else { return }
        do {
            let latest = try await api.markets()
            guard !Task.isCancelled else { return }
            if value != latest { value = latest }
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    /// Keeps prices fresh for as long as Home is on screen.
    func follow() async {
        while !Task.isCancelled {
            await load()
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
        }
    }

    func search(_ query: String) async -> [HubMarkets.Match]? {
        guard let api else { return nil }
        return try? await api.searchMarkets(query)
    }

    func add(_ match: HubMarkets.Match) async -> Bool {
        await change("Could not add \(match.name).") { try await $0.addMarket(match.symbol) }
    }

    func remove(_ entry: HubMarkets.Entry) async {
        _ = await change("Could not remove \(entry.name).") { try await $0.removeMarket(entry.symbol) }
    }

    func moveToTop(_ entry: HubMarkets.Entry) async {
        _ = await change("Could not move \(entry.name).") { try await $0.moveMarket(entry.symbol, to: 0) }
    }

    private func change(_ message: String, _ work: (HubConversationAPI) async throws -> HubMarkets) async -> Bool {
        guard let api, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            value = try await work(api)
            error = nil
            return true
        } catch {
            self.error = message + " Check that HUB is online and try again."
            return false
        }
    }
}

/// Today's prices as one line, or the area under it.
struct HubSparkline: Shape {
    let points: [Double]
    var filled = false

    static func height(_ value: Double, in points: [Double], rect: CGRect) -> CGFloat {
        guard let low = points.min(), let high = points.max(), high > low else { return rect.midY }
        return rect.maxY - CGFloat((value - low) / (high - low)) * rect.height
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        for (index, value) in points.enumerated() {
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(index) / CGFloat(points.count - 1),
                                y: Self.height(value, in: points, rect: rect))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        if filled {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

struct HubSparklineView: View {
    let points: [Double]
    let tint: Color

    var body: some View {
        ZStack {
            HubSparkline(points: points, filled: true)
                .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
            HubSparkline(points: points).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

extension HubMarkets.Quote {
    var tint: Color {
        guard let changePercent, changePercent != 0 else { return .secondary }
        return changePercent > 0 ? HubTint.up : HubTint.down
    }
}

/// The panel behind the Stocks tile: today's line for one price, the list you
/// follow, and a search to add another.
struct HubMarketsPanel: View {
    @ObservedObject var model: HubMarketsModel
    @State private var chosen: String?
    @State private var reading: Int?
    @State private var query = ""
    @State private var matches: [HubMarkets.Match]?
    @State private var searchFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            let entries = model.value?.entries ?? []
            if let entry = entries.first(where: { $0.symbol == chosen }) ?? entries.first {
                chart(entry)
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider() }
                        row(item, selected: item.symbol == entry.symbol)
                    }
                }
            } else if model.value != nil {
                Text("Search for a share, index, currency or coin to follow it here.").font(.subheadline).foregroundStyle(.secondary)
            } else if model.failed {
                Button("Retry loading prices") { Task { await model.load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            }
            search
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(HubTint.warm)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(model.busy)
    }

    private func chart(_ entry: HubMarkets.Entry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.name).font(.headline).lineLimit(1)
            if let quote = entry.quote {
                let value = reading.flatMap { quote.points.indices.contains($0) ? quote.points[$0] : nil } ?? quote.price
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(quote.text(value)).font(.largeTitle.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(quote.currency).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let change = quote.changeText() { Text(change).font(.title3.weight(.semibold)).foregroundStyle(quote.tint) }
                }
                if quote.points.count > 1 {
                    GeometryReader { geometry in
                        ZStack(alignment: .topLeading) {
                            HubSparklineView(points: quote.points, tint: quote.tint)
                            if let reading, quote.points.indices.contains(reading) {
                                let rect = CGRect(origin: .zero, size: geometry.size)
                                Circle().fill(quote.tint).frame(width: 10, height: 10)
                                    .position(x: geometry.size.width * CGFloat(reading) / CGFloat(quote.points.count - 1),
                                              y: HubSparkline.height(quote.points[reading], in: quote.points, rect: rect))
                            }
                        }
                        .contentShape(Rectangle())
                        // Slide along the line to read a price; up and down still scrolls the panel.
                        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { drag in
                            guard reading != nil || abs(drag.translation.width) > abs(drag.translation.height) else { return }
                            let step = drag.location.x / max(1, geometry.size.width) * CGFloat(quote.points.count - 1)
                            reading = min(quote.points.count - 1, max(0, Int(step.rounded())))
                        }.onEnded { _ in reading = nil })
                    }
                    .frame(height: 130)
                    .accessibilityHidden(true)
                }
                Text(note(entry, quote)).font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("No price right now.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// Prices can lag, so the panel always says when one is from.
    private func note(_ entry: HubMarkets.Entry, _ quote: HubMarkets.Quote) -> String {
        let today = quote.date.map(Calendar.current.isDateInToday) ?? false
        let time = quote.date.map { $0.formatted(today ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute()) }
        let state = quote.open ? String(localized: "Market open") : String(localized: "Market closed")
        let price = time.map { String(localized: "price from \($0)") }
        let late = entry.failed == true ? String(localized: "could not refresh") : nil
        return [state, price, late].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ entry: HubMarkets.Entry, selected: Bool) -> some View {
        Button {
            reading = nil
            withAnimation(.easeInOut(duration: 0.2)) { chosen = entry.symbol }
        } label: {
            HStack(spacing: 10) {
                Text(entry.name).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 8)
                if let quote = entry.quote {
                    Text(quote.text(quote.price)).font(.body.monospacedDigit()).foregroundStyle(.secondary)
                    if let change = quote.changeText() {
                        Text(change).font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(quote.tint).frame(minWidth: 62, alignment: .trailing)
                    }
                }
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button { Task { await model.moveToTop(entry) } } label: { Label("Show on Home", systemImage: "house") }
            HubDeleteAction(title: "Stop following") { Task { await model.remove(entry) } }
        }
    }

    @ViewBuilder private var search: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Add a share, currency or coin", text: $query)
                .hubSearchField(clearing: $query)
                .submitLabel(.search)
                .disableAutocorrection(true)
                .accessibilityIdentifier("hub.markets.search")
                .task(id: query) { await find() }
            if searchFailed {
                Text("The search did not work. Try again in a moment.").font(.footnote).foregroundStyle(.secondary)
            } else if let matches {
                if matches.isEmpty { Text("Nothing found for “\(query)”.").font(.footnote).foregroundStyle(.secondary) }
                ForEach(matches) { match in
                    Button {
                        Task {
                            guard await model.add(match) else { return }
                            chosen = match.symbol
                            query = ""
                        }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.name).font(.body).lineLimit(1)
                                Text([match.symbol, match.exchange].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(HubWorkspacePalette.accent)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Follow \(match.name)")
                }
            }
        }
    }

    /// Looks as you type, once you pause.
    private func find() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 1 else { matches = nil; searchFailed = false; return }
        do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
        let found = await model.search(text)
        guard !Task.isCancelled else { return }
        matches = found
        searchFailed = found == nil
    }
}
