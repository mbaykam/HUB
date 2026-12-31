import SwiftUI
import HubNative

// Home's Schedule tile: the next things at a time, and whether one failed.
extension HubHomeView {
    var scheduleTile: some View {
        let size = shownSize(.schedule), list = schedule.list
        return tile(.schedule, height: size == .small ? 162 : 104, action: { tasksOpen = true }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    HubTileLabel(title: "Schedule")
                    Spacer(minLength: 0)
                    if let failing = list?.failing.count, failing > 0 { failed(failing, short: size == .small) }
                }
                if let next = list?.next.first, size == .small {
                    Spacer(minLength: 0)
                    if let date = next.date { Text(when(next, date)).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
                    Text(name(next)).font(.body).lineLimit(2).multilineTextAlignment(.leading)
                } else if let next = list?.next, !next.isEmpty {
                    ForEach(next.prefix(size == .large ? 7 : 3)) { item in
                        HubTileRow(title: name(item), value: item.date.map { when(item, $0) } ?? "")
                    }
                } else {
                    Spacer(minLength: 0)
                    if list != nil { Text("Nothing planned").font(.subheadline).foregroundStyle(.secondary) }
                    else if schedule.failed { Text("Could not load it").font(.subheadline).foregroundStyle(.secondary) }
                    else if model.connection == .connected { ProgressView() }
                }
            }
        }
    }

    private func failed(_ count: Int, short: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(short ? "\(count)" : "\(count) failed")
        }
        .font(.subheadline).foregroundStyle(HubTint.warm).lineLimit(1)
        .accessibilityLabel("\(count) failed")
    }

    private func name(_ item: HubScheduleList.Coming) -> String {
        switch item {
        case .job(let job): return job.name
        case .birthday(let birthday): return birthday.title
        }
    }

    private func when(_ item: HubScheduleList.Coming, _ date: Date) -> String {
        if case .birthday = item { return HubScheduleWords.day(date, time: false) }
        return HubScheduleWords.day(date)
    }
}
