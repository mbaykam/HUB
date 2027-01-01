import SwiftUI
import HubNative

/// Things next to each other on one floor, all drawn to the same scale.
struct HubSizesDrawing: View {
    let visual: HubVisual
    let large: Bool
    @ScaledMetric(relativeTo: .caption) private var slot: CGFloat = 66
    @ScaledMetric(relativeTo: .caption) private var words: CGFloat = 52

    private var room: CGFloat { large ? 380 : 190 }

    var body: some View {
        GeometryReader { space in
            let items = visual.items
            let layout = HubSizeLayout(items.map { ($0.width ?? 1, $0.height ?? 1) }, space: (Double(space.size.width), Double(room)), slot: Double(slot))
            let ruler = layout.ruler(atMost: Double(space.size.width) * 0.3)
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 12) {
                        // Before the page has a width nothing can be laid out yet.
                        ForEach(Array(items.prefix(layout.widths.count).enumerated()), id: \.offset) { index, item in
                            let width = CGFloat(layout.widths[index]), height = CGFloat(layout.heights[index])
                            VStack(spacing: 8) {
                                Spacer(minLength: 0)
                                HubSizeFigure(item: item, color: Self.color(index)).frame(width: max(width, 1.5), height: max(height, 1.5))
                                VStack(spacing: 1) {
                                    Text(item.name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                                    Text(size(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .minimumScaleFactor(0.8)
                                .frame(height: words, alignment: .top)
                            }
                            .frame(width: max(slot, width))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(item.name), \(size(item))"))
                        }
                    }
                    .frame(minWidth: space.size.width, alignment: .center)
                    .frame(height: room + words + 8)
                }
                HStack(spacing: 8) {
                    Rectangle().fill(HubWorkspacePalette.icon).frame(width: CGFloat(ruler * layout.scale), height: 2)
                    Text(HubVisual.number(ruler, unit: visual.unit)).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(height: 14)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("All drawn to the same scale"))
            }
        }
        .frame(height: room + words + 8 + 24)
    }

    static func color(_ index: Int) -> Color { [HubTint.warm, HubTint.blue, HubTint.teal, HubTint.lilac][index % 4] }

    /// A round thing has one size; a cartridge is known by its bullet.
    private func size(_ item: HubVisual.Item) -> String {
        let width = item.width ?? 0, height = item.height ?? 0
        if item.shape == "round" { return "⌀ " + HubVisual.number(width, unit: visual.unit) }
        if item.shape == "cartridge", let tip = item.tip { return "⌀ " + HubVisual.number(tip) + " × " + HubVisual.number(height, unit: visual.unit) }
        return HubVisual.number(width) + " × " + HubVisual.number(height, unit: visual.unit)
    }
}

private struct HubSizeFigure: View {
    let item: HubVisual.Item
    let color: Color

    var body: some View {
        switch item.shape {
        case "round": Ellipse().fill(color.opacity(0.28)).overlay(Ellipse().stroke(color, lineWidth: 1.5))
        case "cylinder": Rectangle().fill(round(color)).clipShape(RoundedRectangle(cornerRadius: 3))
        case "cartridge":
            GeometryReader { space in
                let body = space.size.height * caseShare, tip = space.size.width * tipShare
                VStack(spacing: 0) {
                    HubBulletShape().fill(round(Color(uiColor: HubThemeSettings.rgb(0xC77B4A)))).frame(width: tip, height: max(0, space.size.height - body))
                    HubCaseShape(neck: tipShare < 0.75 ? min(1, tipShare * 1.1) : nil).fill(round(Color(uiColor: HubThemeSettings.rgb(0xD9B14C)))).frame(height: body)
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1).padding(.bottom, max(1, space.size.width * 0.14)) }
                }
                .frame(width: space.size.width)
            }
        case "person": HubPersonShape().fill(color.opacity(0.8))
        default: RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.28)).overlay(RoundedRectangle(cornerRadius: 3).stroke(color, lineWidth: 1.5))
        }
    }

    private var caseShare: CGFloat {
        guard let whole = item.height, whole > 0 else { return 0.7 }
        return CGFloat(min(1, (item.part ?? whole * 0.7) / whole))
    }

    private var tipShare: CGFloat {
        guard let whole = item.width, whole > 0 else { return 0.92 }
        return CGFloat(min(1, (item.tip ?? whole * 0.92) / whole))
    }

    /// Light from the left makes a round body look round.
    private func round(_ color: Color) -> LinearGradient {
        LinearGradient(stops: [.init(color: color.opacity(0.65), location: 0), .init(color: color, location: 0.3), .init(color: color.opacity(0.5), location: 1)], startPoint: .leading, endPoint: .trailing)
    }
}

/// The case: straight, or narrowed to a neck where the bullet is much thinner.
private struct HubCaseShape: Shape {
    let neck: CGFloat?

    func path(in rect: CGRect) -> Path {
        guard let neck else { return Path(rect) }
        let inset = rect.width * (1 - neck) / 2, top = rect.minY + rect.height * 0.12, shoulder = rect.minY + rect.height * 0.2
        var path = Path()
        path.addLines([CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: shoulder), CGPoint(x: rect.minX + inset, y: top), CGPoint(x: rect.minX + inset, y: rect.minY),
                       CGPoint(x: rect.maxX - inset, y: rect.minY), CGPoint(x: rect.maxX - inset, y: top), CGPoint(x: rect.maxX, y: shoulder), CGPoint(x: rect.maxX, y: rect.maxY)])
        path.closeSubpath()
        return path
    }
}

/// The part of a bullet that stands out of its case.
private struct HubBulletShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let shoulder = rect.minY + min(rect.height, rect.height * 0.75)
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.minX + rect.width * 0.04, y: rect.minY + rect.height * 0.08))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: shoulder), control: CGPoint(x: rect.maxX - rect.width * 0.04, y: rect.minY + rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct HubPersonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let head = min(rect.height * 0.15, rect.width * 0.5)
        var path = Path(ellipseIn: CGRect(x: rect.midX - head / 2, y: rect.minY, width: head, height: head))
        let top = rect.minY + head * 1.1, hip = rect.minY + rect.height * 0.52, leg = rect.width * 0.3
        path.addRoundedRect(in: CGRect(x: rect.minX + rect.width * 0.08, y: top, width: rect.width * 0.84, height: hip - top), cornerSize: CGSize(width: rect.width * 0.2, height: rect.width * 0.2))
        for x in [rect.midX - leg - rect.width * 0.03, rect.midX + rect.width * 0.03] {
            path.addRoundedRect(in: CGRect(x: x, y: hip - 2, width: leg, height: rect.maxY - hip + 2), cornerSize: CGSize(width: leg * 0.3, height: leg * 0.3))
        }
        return path
    }
}

/// Lying bars: names stay readable on a narrow screen.
struct HubBarChart: View {
    let visual: HubVisual
    let large: Bool

    var body: some View {
        let scale = HubChartScale(visual.items.compactMap(\.value), fromZero: true), series = visual.seriesNames
        let shown = large ? visual.items : Array(visual.items.prefix(8))
        VStack(alignment: .leading, spacing: 10) {
            if !series.isEmpty { HubChartKey(names: series) }
            ForEach(Array(shown.enumerated()), id: \.offset) { index, item in
                let value = item.value ?? 0, color = HubChartKey.color(item.series.flatMap { series.firstIndex(of: $0) } ?? 0)
                VStack(alignment: .leading, spacing: 4) {
                    if index == 0 || shown[index - 1].name != item.name || item.series == nil {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.name).font(.footnote)
                            Spacer(minLength: 8)
                            if item.series == nil { amount(value) }
                        }
                    }
                    HStack(spacing: 8) {
                        GeometryReader { space in
                            let zero = CGFloat(scale.place(0)), end = CGFloat(scale.place(value))
                            ZStack(alignment: .leading) {
                                Capsule().fill(HubWorkspacePalette.line)
                                Capsule().fill(color).frame(width: max(3, space.size.width * abs(end - zero))).offset(x: space.size.width * min(zero, end))
                            }
                        }
                        .frame(height: 10)
                        if item.series != nil { amount(value).frame(minWidth: 54, alignment: .trailing) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text([item.name, item.series, HubVisual.number(value, unit: visual.unit)].compactMap { $0 }.joined(separator: ", ")))
            }
            if shown.count < visual.items.count { Text("\(visual.items.count - shown.count) more over the whole screen").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func amount(_ value: Double) -> some View { Text(HubVisual.number(value, unit: visual.unit)).font(.footnote.weight(.semibold)).monospacedDigit() }
}

/// Lines over time, up to four, with a few round numbers beside them.
struct HubLineChart: View {
    let visual: HubVisual
    let large: Bool

    var body: some View {
        let scale = HubChartScale(visual.items.compactMap(\.value), fromZero: false), series = visual.seriesNames
        let names = labels, lines: [[HubVisual.Item]] = series.isEmpty ? [visual.items] : series.map { name in visual.items.filter { $0.series == name } }
        VStack(alignment: .leading, spacing: 10) {
            if !series.isEmpty { HubChartKey(names: series) }
            HStack(alignment: .top, spacing: 8) {
                GeometryReader { space in
                    ForEach(scale.marks, id: \.self) { mark in
                        Path { path in
                            let y = space.size.height * (1 - CGFloat(scale.place(mark)))
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: space.size.width, y: y))
                        }
                        .stroke(HubWorkspacePalette.line, lineWidth: 1)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let points = line.map { point($0, names, scale, space.size) }
                        Path { path in path.addLines(points) }
                            .stroke(HubChartKey.color(index), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        if let last = points.last { Circle().fill(HubChartKey.color(index)).frame(width: 8, height: 8).position(last) }
                    }
                }
                GeometryReader { space in
                    ForEach(scale.marks, id: \.self) { mark in
                        Text(HubVisual.number(mark)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: space.size.width, alignment: .leading)
                            .position(x: space.size.width / 2, y: space.size.height * (1 - CGFloat(scale.place(mark))))
                    }
                }
                .frame(width: 44)
            }
            .frame(height: large ? 320 : 170)
            .padding(.top, 6)
            HStack {
                if let first = names.first { Text(first) }
                Spacer(minLength: 8)
                if names.count > 2 { Text(names[names.count / 2]); Spacer(minLength: 8) }
                if names.count > 1, let last = names.last { Text(last) }
            }
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            .padding(.trailing, 52)
            if let unit = visual.unit, !unit.isEmpty { Text("In \(unit)").font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(visual.title))
        .accessibilityValue(Text(lines.compactMap { line -> String? in
            guard let first = line.first, let last = line.last, let from = first.value, let to = last.value else { return nil }
            return [first.series, "\(first.name) \(HubVisual.number(from, unit: visual.unit))", "\(last.name) \(HubVisual.number(to, unit: visual.unit))"].compactMap { $0 }.joined(separator: ", ")
        }.joined(separator: "; ")))
    }

    private var labels: [String] { var seen: Set<String> = []; return visual.items.map(\.name).filter { seen.insert($0).inserted } }

    private func point(_ item: HubVisual.Item, _ names: [String], _ scale: HubChartScale, _ size: CGSize) -> CGPoint {
        let place = names.firstIndex(of: item.name) ?? 0
        return CGPoint(x: names.count < 2 ? size.width / 2 : size.width * CGFloat(place) / CGFloat(names.count - 1), y: size.height * (1 - CGFloat(scale.place(item.value ?? 0))))
    }
}

/// Which colour is which.
private struct HubChartKey: View {
    let names: [String]

    static func color(_ index: Int) -> Color { [HubWorkspacePalette.accent, HubTint.blue, HubTint.warm, HubTint.lilac][index % 4] }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    Circle().fill(Self.color(index)).frame(width: 8, height: 8)
                    Text(name).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
