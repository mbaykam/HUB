import SwiftUI
import UIKit
import HubNative
import UniformTypeIdentifiers

// The planner: agenda, calendar and to-dos.
extension HubHomeView {
    func plannerEditorView(_ selection: PlannerEdit) -> some View {
        HubPlannerEditor(item: selection.item, kind: selection.kind, day: agendaDate, horizon: todoHorizon,
                         save: savePlannerItem, remove: removePlannerItem, openSource: { id in
                             plannerEditor = nil
                             plannerOpen = false
                             openChat(id)
                         })
    }

    func personalPlanner(_ planner: HubHomePlanner) -> some View {
        let openTodos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" }
        let nearCount = openTodos.filter { ($0.horizon ?? "near") == "near" }.count
        let laterCount = openTodos.filter { $0.horizon == "later" }.count
        let todayEvents = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" && $0.occurs(on: Date()) }.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                plannerSwitcher(todos: openTodos.count, events: todayEvents)
                Spacer(minLength: 0)
                Button {
                    hideKeyboard()
                    plannerEditor = PlannerEdit(item: nil, kind: plannerTab == .agenda ? .event : .todo)
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                        .hubGlassCircle()
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(plannerTab == .agenda ? "Add event" : "Add to-do with details")
                .disabled(!canEditPlanner)
            }
            if plannerTab == .agenda {
                agendaView(planner)
            } else {
                todoList(planner, nearCount: nearCount, laterCount: laterCount)
            }
            if model.plannerSaving { ProgressView().accessibilityLabel("Saving to planner") }
            if let error = model.plannerError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    /// Agenda | To-dos as a pill switcher, with what each holds today.
    func plannerSwitcher(todos: Int, events: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(PlannerTab.allCases, id: \.self) { tab in
                let selected = plannerTab == tab
                Button {
                    hideKeyboard()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { plannerTab = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab == .agenda ? "calendar" : "checklist").font(.footnote.weight(.semibold))
                        Text(tab.title).font(.subheadline.weight(.semibold))
                        let count = tab == .agenda ? events : todos
                        if count > 0 {
                            Text(count.formatted()).font(.caption2.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(selected ? HubWorkspacePalette.onAccent.opacity(0.18) : HubWorkspacePalette.border.opacity(0.1)))
                        }
                    }
                    .foregroundStyle(selected ? HubWorkspacePalette.onAccent : Color.primary.opacity(0.75))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background {
                        if selected {
                            Capsule().fill(accent).matchedGeometryEffect(id: "plannerTab", in: plannerNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(tab == .agenda ? "hub.planner.agenda" : "hub.planner.todos")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(HubWorkspacePalette.border.opacity(0.07)))
        .frame(minHeight: 44)
    }

    /// Home's short view of the day: what is on today and tomorrow, the next
    /// special day, and the to-dos for soon. The full week opens from here.
    func homeDay(_ planner: HubHomePlanner) -> some View {
        let open = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" }
        // What is ahead on the agenda (any event, birthdays and holidays), other than the day shown.
        let ahead = HubSpecialDays.upcoming(open, within: 90).filter { !Calendar.current.isDate($0.date, inSameDayAs: agendaDate) }
        let todos = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == "near" }
            .sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
        return VStack(alignment: .leading, spacing: 10) {
            homeCalendar(open)
            if !ahead.isEmpty { comingUp(Array(ahead.prefix(5))) }
            if !todos.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(todos.prefix(3).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 48) }
                        todoRow(item)
                    }
                }
                if todos.count > 3 {
                    Button("\(todos.count - 3) more to-dos") { plannerTab = .todos; plannerOpen = true }
                        .font(.footnote).foregroundStyle(accent).frame(minHeight: 36)
                }
            }
            quickTodo
            if let error = model.plannerError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    /// Home's calendar: a week or the whole month (one tap switches), swiped
    /// sideways through the weeks or months ahead, with the chosen day's plans
    /// underneath. Dots mark plans; a warm ring marks birthdays and holidays.
    func homeCalendar(_ open: [HubHomePlanner.Item]) -> some View {
        let calendar = Calendar.current
        let events = open.filter { $0.occurs(on: agendaDate) }.sorted {
            (HubSpecialDays.isSpecial($0) ? 0 : 1, $0.start ?? "") < (HubSpecialDays.isSpecial($1) ? 0 : 1, $1.start ?? "")
        }
        let holiday = HubSpecialDays.holiday(on: agendaDate)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(agendaDate.formatted(.dateTime.month(.wide).year())).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if !calendar.isDateInToday(agendaDate) {
                    Button("Today") { withAnimation(.easeInOut(duration: 0.2)) { agendaDate = Date() } }
                        .font(.caption.weight(.semibold)).foregroundStyle(accent).buttonStyle(.plain)
                        .frame(minHeight: 32)
                }
                HStack(spacing: 2) {
                    calendarModeButton("Week", month: false)
                    calendarModeButton("Month", month: true)
                }
                .padding(2)
                .background(Capsule().fill(HubWorkspacePalette.border.opacity(0.07)))
            }
            if calendarExpanded {
                HubMonthGrid(selection: $agendaDate,
                             busy: { day in open.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) } },
                             special: { day in isSpecialDay(day, open) }, accent: accent)
                    .accessibilityIdentifier("hub.home.month")
            } else {
                agendaWeek(busyDays: open, geometryID: "homeAgendaDay").accessibilityIdentifier("hub.home.week")
                    .background(GeometryReader { proxy in
                        // The week strip swipes between weeks, so the channel
                        // swipe does not start on it.
                        Color.clear
                            .onAppear { channels.noSwipeAreas["week"] = proxy.frame(in: .global) }
                            .onChange(of: proxy.frame(in: .global)) { channels.noSwipeAreas["week"] = $0 }
                            .onDisappear { channels.noSwipeAreas["week"] = nil }
                    })
            }
            // The chosen day's plans.
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(calendar.isDateInToday(agendaDate) ? String(localized: "Today")
                         : calendar.isDateInTomorrow(agendaDate) ? String(localized: "Tomorrow")
                         : agendaDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        hideKeyboard()
                        plannerEditor = PlannerEdit(item: nil, kind: .event)
                    } label: {
                        Label("Add", systemImage: "plus").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(accent).frame(minHeight: 32)
                    .disabled(!canEditPlanner)
                    .accessibilityLabel("Add an event on this day")
                }
                if let holiday {
                    Label(holiday.title, systemImage: "flag.fill").font(.caption.weight(.medium)).foregroundStyle(HubSpecialDays.tint)
                }
                if events.isEmpty && holiday == nil {
                    Text("Nothing planned.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(events) { item in eventRow(item) }
            }
        }
    }

    func calendarModeButton(_ title: LocalizedStringKey, month: Bool) -> some View {
        let selected = calendarExpanded == month
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { calendarExpanded = month }
        } label: {
            Text(title).font(.caption.weight(.semibold))
                .foregroundStyle(selected ? HubWorkspacePalette.onAccent : Color.secondary)
                .padding(.horizontal, 10).frame(minHeight: 28)
                .background { if selected { Capsule().fill(accent) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Weeks start on Monday, the way the week strip shows them.
    static var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    func weekDays(of date: Date) -> [Date] {
        let calendar = Self.weekCalendar
        let first = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    func isSpecialDay(_ day: Date, _ events: [HubHomePlanner.Item]) -> Bool {
        HubSpecialDays.holiday(on: day) != nil || events.contains { HubSpecialDays.isSpecial($0) && $0.occurs(on: day) }
    }

    /// The agenda: a week at a time (swipe for the next or previous one), each
    /// day with its plans, special days marked, and what is coming up.
    func agendaView(_ planner: HubHomePlanner) -> some View {
        let calendar = Calendar.current
        let open = planner.items.filter { !$0.deleted && $0.state == "open" && $0.kind == "event" }
        let upcoming = HubSpecialDays.upcoming(open, within: 90)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { calendarExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(agendaDate.formatted(.dateTime.month(.wide).year())).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                            .rotationEffect(.degrees(calendarExpanded ? 180 : 0))
                            .foregroundStyle(accent)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendarExpanded ? "Show the week" : "Show the month")
                Spacer()
                if !calendar.isDateInToday(agendaDate) {
                    Button("Today") { withAnimation { agendaDate = Date() } }
                        .font(.footnote.weight(.semibold)).buttonStyle(.plain).foregroundStyle(accent)
                        .padding(.horizontal, 8).frame(minHeight: 44)
                }
                weekStep(-1, icon: "chevron.left", label: calendarExpanded ? "Previous month" : "Previous week")
                weekStep(1, icon: "chevron.right", label: calendarExpanded ? "Next month" : "Next week")
            }
            if calendarExpanded {
                HubMonthGrid(selection: $agendaDate,
                             busy: { day in open.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) } },
                             special: { day in isSpecialDay(day, open) }, accent: accent)
            } else {
                agendaWeek(busyDays: open)
            }
            if !upcoming.isEmpty { comingUp(Array(upcoming.prefix(8))) }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(weekDays(of: agendaDate), id: \.self) { day in agendaDay(day, open: open) }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 70, abs(dx) > abs(value.translation.height) * 1.8 else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    agendaDate = Calendar.current.date(byAdding: .day, value: dx < 0 ? 7 : -7, to: agendaDate) ?? agendaDate
                }
                UISelectionFeedbackGenerator().selectionChanged()
            })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("This week")
        }
    }

    /// One day of the week list: its date, a holiday if it is one, and its plans.
    func agendaDay(_ day: Date, open: [HubHomePlanner.Item]) -> some View {
        let calendar = Calendar.current
        let events = open.filter { $0.occurs(on: day) }.sorted {
            (HubSpecialDays.isSpecial($0) ? 0 : 1, $0.start ?? "") < (HubSpecialDays.isSpecial($1) ? 0 : 1, $1.start ?? "")
        }
        let holiday = HubSpecialDays.holiday(on: day)
        let today = calendar.isDateInToday(day)
        let selected = calendar.isDate(day, inSameDayAs: agendaDate)
        let past = day < calendar.startOfDay(for: Date())
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { agendaDate = day }
            } label: {
                HStack(spacing: 6) {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(today ? accent : past ? Color.secondary : Color.primary)
                    if today {
                        Text("Today").font(.caption2.weight(.bold)).foregroundStyle(HubWorkspacePalette.onAccent)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(accent))
                    }
                    Spacer(minLength: 4)
                    if events.isEmpty && holiday == nil {
                        Text("Free").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let holiday {
                Label(holiday.title, systemImage: "flag.fill").font(.caption.weight(.medium))
                    .foregroundStyle(HubSpecialDays.tint)
            }
            ForEach(events) { item in eventRow(item) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(selected ? accent.opacity(0.07) : HubWorkspacePalette.border.opacity(0.03)))
        .opacity(past && !today ? 0.7 : 1)
    }

    /// Everything ahead on the agenda: events in the accent colour, birthdays
    /// and holidays in the warm one. A tap shows that day.
    func comingUp(_ days: [(date: Date, title: String, symbol: String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Coming up").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                let tone = day.symbol == "calendar" ? accent : HubSpecialDays.tint
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { agendaDate = day.date }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: day.symbol).font(.footnote).foregroundStyle(tone)
                            .frame(width: 28, height: 28).background(Circle().fill(tone.opacity(0.15)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(day.title).font(.subheadline).lineLimit(1)
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide)))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(HubSpecialDays.countdown(to: day.date)).font(.caption.weight(.semibold))
                            .foregroundStyle(Calendar.current.isDateInToday(day.date) ? HubSpecialDays.tint : .secondary)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HubWorkspacePalette.border.opacity(0.05)))
    }

    func weekStep(_ direction: Int, icon: String, label: LocalizedStringKey) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                agendaDate = calendarExpanded
                    ? Calendar.current.date(byAdding: .month, value: direction, to: agendaDate) ?? agendaDate
                    : Calendar.current.date(byAdding: .day, value: 7 * direction, to: agendaDate) ?? agendaDate
            }
        } label: {
            Image(systemName: icon).font(.footnote.weight(.semibold)).frame(width: 34, height: 34)
                .hubGlassCircle().frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    func eventRow(_ item: HubHomePlanner.Item) -> some View {
        let zone = item.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let start = HubPlannerDraft.parseInstant(item.start)
        let end = HubPlannerDraft.parseInstant(item.end)
        let special = HubSpecialDays.isSpecial(item)
        let tone = special ? HubSpecialDays.tint : Color(hue: HubBrainSimulation.unit(item.id) * 0.25 + 0.55, saturation: 0.55, brightness: 0.95)
        return Button {
            plannerEditor = PlannerEdit(item: item, kind: .event)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .trailing, spacing: 2) {
                    if special {
                        Image(systemName: HubSpecialDays.symbol(for: item)).font(.subheadline).foregroundStyle(tone)
                    } else if let start {
                        Text(start, style: .time).font(.subheadline.weight(.semibold).monospacedDigit())
                        if let end { Text(end, style: .time).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    } else {
                        Text("All day").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .environment(\.timeZone, zone)
                .frame(width: 58, alignment: .trailing)
                Capsule().fill(tone).frame(width: 4).frame(minHeight: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.weight(special ? .semibold : .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if let place = item.location, !place.isEmpty {
                        Label(place, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if item.repeats {
                    Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel(item.repeat == "yearly" ? "Every year" : item.repeat == "monthly" ? "Every month" : "Every week")
                }
            }
            .padding(10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tone.opacity(special ? 0.12 : 0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEditPlanner || item.version == nil)
        .contextMenu {
            Button { plannerEditor = PlannerEdit(item: item, kind: .event) } label: { Label("Edit", systemImage: "pencil") }
            if let place = item.location, !place.isEmpty {
                Button { HubMaps.directions(to: place) } label: { Label("Directions in Google Maps", systemImage: "map") }
            }
            Button(role: .destructive) { Task { _ = await removePlannerItem(item) } } label: { Label("Delete", systemImage: "trash") }
        }
        .overlay(alignment: .bottomTrailing) {
            if let place = item.location, !place.isEmpty {
                Button { HubMaps.directions(to: place) } label: {
                    Image(systemName: "map.fill").font(.caption).foregroundStyle(tone)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Directions to \(place) in Google Maps")
            }
        }
    }

    /// Home and the Your day page each draw a week; each keeps its own selection animation.
    func agendaWeek(busyDays events: [HubHomePlanner.Item], geometryID: String = "agendaDay") -> some View {
        let calendar = Calendar.current
        let days = weekDays(of: agendaDate)
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let selected = calendar.isDate(day, inSameDayAs: agendaDate)
                let today = calendar.isDateInToday(day)
                let busy = events.contains { !HubSpecialDays.isSpecial($0) && $0.occurs(on: day) }
                let special = isSpecialDay(day, events)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { agendaDate = day }
                } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.medium))
                            .foregroundStyle(selected ? HubWorkspacePalette.onAccent.opacity(0.8) : .secondary)
                        Text(day.formatted(.dateTime.day())).font(.callout.weight(selected || today ? .bold : .regular).monospacedDigit())
                            .foregroundStyle(selected ? HubWorkspacePalette.onAccent : today ? accent : .primary)
                        HStack(spacing: 3) {
                            Circle().fill(selected ? HubWorkspacePalette.onAccent : accent).frame(width: 4, height: 4).opacity(busy ? 1 : 0)
                            if special { Circle().fill(HubSpecialDays.tint).frame(width: 5, height: 5) }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent)
                                .matchedGeometryEffect(id: geometryID, in: plannerNamespace)
                        } else if special {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HubSpecialDays.tint.opacity(0.12))
                        } else if today {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (special ? ", special day" : "") + (busy ? ", has plans" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 50, abs(dx) > abs(value.translation.height) * 1.5 else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                agendaDate = Calendar.current.date(byAdding: .day, value: dx < 0 ? 7 : -7, to: agendaDate) ?? agendaDate
            }
        })
    }

    func todoList(_ planner: HubHomePlanner, nearCount: Int, laterCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                horizonChip(.near, count: nearCount)
                horizonChip(.later, count: laterCount)
                Spacer()
            }
            .onChange(of: todoHorizon) { _ in todoDraftID = UUID() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("To-do list")
            quickTodo
            let items = planner.items.filter {
                !$0.deleted && $0.state == "open" && $0.kind == "todo" && ($0.horizon ?? "near") == todoHorizon.rawValue
            }.sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
            if items.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: todoHorizon == .near ? "checkmark.seal" : "sparkles").font(.title3)
                        .foregroundStyle(accent.opacity(0.8))
                        .frame(width: 40, height: 40).background(Circle().fill(accent.opacity(0.12)))
                    Text(todoHorizon == .near ? "All clear. Add something you want to get done." : "Keep your longer-term plans here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 48) }
                        todoRow(item)
                    }
                }
            }
            let past = planner.items.filter { $0.deleted || $0.state == "done" }
                .sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            if !past.isEmpty {
                DisclosureGroup {
                    ForEach(past.prefix(50)) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.deleted ? "minus.circle" : "checkmark.circle.fill")
                                .foregroundStyle(item.deleted ? Color.secondary : Color.green.opacity(0.8))
                                .accessibilityLabel(item.deleted ? "Removed" : "Done")
                            Text(item.title).lineLimit(2).hubStrikethrough(!item.deleted).foregroundStyle(.secondary)
                            Spacer()
                            Button(item.deleted ? "Restore" : "Reopen") { restorePlannerItem(item) }
                                .font(.footnote.weight(.semibold))
                                .disabled(!canEditPlanner || item.version == nil)
                                .frame(minHeight: 44)
                            Button {
                                Task { _ = await purgePlannerItems(item) }
                            } label: {
                                Image(systemName: "trash").font(.footnote).foregroundStyle(.red.opacity(0.85)).frame(width: 40, height: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canEditPlanner || item.version == nil)
                            .accessibilityLabel("Delete \(item.title) for good")
                        }
                    }
                    Button(role: .destructive) { confirmClearPlanner = true } label: {
                        Label("Delete all for good", systemImage: "trash").font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                    .disabled(!canEditPlanner)
                    .confirmationDialog("Delete \(past.count) finished and removed items for good?", isPresented: $confirmClearPlanner,
                                        titleVisibility: .visible) {
                        Button("Delete all", role: .destructive) { Task { _ = await purgePlannerItems(nil) } }
                    } message: {
                        Text("Open to-dos and events stay. This cannot be undone.")
                    }
                } label: {
                    Text("Completed & removed · \(past.count)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
    }

    func horizonChip(_ horizon: HubHomePlanner.Horizon, count: Int) -> some View {
        let selected = todoHorizon == horizon
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { todoHorizon = horizon }
        } label: {
            HStack(spacing: 5) {
                Text(horizon == .near ? "Soon" : "Later").font(.footnote.weight(.semibold))
                if count > 0 { Text(count.formatted()).font(.caption2.weight(.bold).monospacedDigit()).opacity(0.7) }
            }
            .foregroundStyle(selected ? accent : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Capsule().fill(selected ? accent.opacity(0.16) : HubWorkspacePalette.border.opacity(0.05)))
            .overlay(Capsule().strokeBorder(selected ? accent.opacity(0.35) : .clear, lineWidth: 0.8))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.plannerSaving)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func todoRow(_ item: HubHomePlanner.Item) -> some View {
        let done = completingTodos.contains(item.id)
        return HStack(spacing: 6) {
            Button {
                guard !done else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { _ = completingTodos.insert(item.id) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    completeTodo(item)
                    completingTodos.remove(item.id)
                }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? Color.green : HubWorkspacePalette.muted)
                    .scaleEffect(done ? 1.12 : 1)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Complete \(item.title)")
            Button {
                plannerEditor = PlannerEdit(item: item, kind: .todo)
            } label: {
                HStack(spacing: 8) {
                    Text(item.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                        .hubStrikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
                    Spacer(minLength: 4)
                    if let due = item.date { dueChip(due) }
                    if item.sourceSessionId != nil {
                        Image(systemName: "bubble.left").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel("From a chat")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("hub.planner.todo.\(item.id)")
        }
        .buttonStyle(.plain)
        .disabled(!canEditPlanner || item.version == nil)
        .contextMenu {
            Button { plannerEditor = PlannerEdit(item: item, kind: .todo) } label: { Label("Edit", systemImage: "pencil") }
            Button { completeTodo(item) } label: { Label("Mark done", systemImage: "checkmark.circle") }
            Button(role: .destructive) { Task { _ = await removePlannerItem(item) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// "Today", "Tomorrow", "Overdue" or a short date for a to-do's day.
    func dueChip(_ day: String) -> some View {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        let date = parser.date(from: day)
        let calendar = Calendar.current
        let label: String, tone: Color
        if let date {
            if calendar.isDateInToday(date) { label = NSLocalizedString("Today", comment: "To-do due today"); tone = accent }
            else if calendar.isDateInTomorrow(date) { label = NSLocalizedString("Tomorrow", comment: "To-do due tomorrow"); tone = .secondary }
            else if date < calendar.startOfDay(for: Date()) { label = NSLocalizedString("Overdue", comment: "To-do past its day"); tone = .red }
            else { label = date.formatted(.dateTime.day().month(.abbreviated)); tone = .secondary }
        } else {
            label = day; tone = .secondary
        }
        return Text(label).font(.caption2.weight(.semibold)).foregroundStyle(tone)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(tone.opacity(0.12)))
    }

    var quickTodo: some View {
        let empty = todoDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(accent.opacity(0.85))
                .accessibilityHidden(true)
            TextField("What needs doing?", text: $todoDraft,
                      prompt: Text(todoHorizon == .near ? "Add a to-do" : "Add something for later").foregroundColor(HubWorkspacePalette.muted))
                .focused($todoFocused)
                .frame(minHeight: 44)
                .submitLabel(.done)
                .onSubmit(submitTodo)
                .onChange(of: todoDraft) { _ in todoDraftID = UUID() }
                .accessibilityLabel("What needs doing?")
            Button {
                if empty {
                    hideKeyboard()
                    plannerEditor = PlannerEdit(item: nil, kind: .todo)
                } else { submitTodo() }
            } label: {
                Image(systemName: empty ? "slider.horizontal.3" : "arrow.up")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(empty ? HubWorkspacePalette.muted : HubWorkspacePalette.onAccent)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(empty ? HubWorkspacePalette.border.opacity(0.08) : accent))
                    .frame(width: 44, height: 44)
                    .animation(.easeOut(duration: 0.15), value: empty)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(empty ? "Add with details" : "Add")
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HubWorkspacePalette.border.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            todoFocused ? accent.opacity(0.5) : HubWorkspacePalette.border.opacity(0.08), lineWidth: 0.8))
        .disabled(!canEditPlanner)
    }

    func submitTodo() {
        let title = todoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEditPlanner, !title.isEmpty else { return }
        let id = todoDraftID
        let horizon = todoHorizon
        todoFocused = false
        Task {
            if await addTodo(id, title, horizon), id == todoDraftID { todoDraft = "" }
        }
    }
}
