import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Widgets in the Glow design
//
// Drawn instead of the Paper widgets when the snapshot says that Settings →
// Design is Glow. The widget is the raised card; the date, a ring, a checkbox
// and an area are sunken in it; only what matters is lit. The same snapshot,
// links and intents as in CalenderWidgets.swift.
//
// A tinted or clear Home Screen keeps only how opaque a color is. A sunken
// surface would then be a solid block, so it becomes a faint one.

extension WidgetSnapshot {
    /// "1 of 4 done"
    var doneText: String { "\(doneCount) of \(totalCount) done" }
}

extension CalenderWidgetEntry {
    var isGlow: Bool { snapshot?.isGlow == true }
}

extension LiveDateEntry {
    var isGlow: Bool { snapshot?.isGlow == true }
}

// MARK: Pieces

struct GlowWidgetBackground: View {
    var body: some View {
        ContainerRelativeShape()
            .fill(
                LinearGradient(
                    colors: [GlowColor.raisedLit, GlowColor.raisedDeep],
                    startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.75, y: 1)
                )
                .shadow(.inner(color: GlowColor.rim, radius: 0.5, x: 1, y: 1))
                .shadow(.inner(color: GlowColor.rimDeep, radius: 0.5, x: -1, y: -1))
            )
    }
}

struct GlowHollow: View {
    var radius: CGFloat
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if mode == .fullColor {
            GlowSunken(radius: radius)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.14))
        }
    }
}

private struct GlowTick: View {
    let isDone: Bool
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if mode == .fullColor {
            GlowCheckbox(isDone: isDone)
        } else {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(Color.white.opacity(isDone ? 1 : 0.2))
                .frame(width: 23, height: 23)
        }
    }
}

/// The day's number in its window, as large as the room allows.
private struct GlowDateWindow: View {
    let date: Date
    var side: CGFloat

    var body: some View {
        GlowHollow(radius: side * 0.24)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Text("\(Calendar.current.component(.day, from: date))")
                    .font(.outfit(side * 0.6, .extraLight))
                    .tracking(-side * 0.025)
                    .foregroundStyle(GlowColor.link)
                    .shadow(color: GlowColor.halo.opacity(0.7), radius: side * 0.09)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(side * 0.08)
                    .widgetAccentable()
            }
            .frame(maxWidth: side, maxHeight: side)
    }
}

private struct GlowWidgetLine: View {
    /// 0...1.
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                GlowHollow(radius: 4)
                if progress > 0 {
                    Capsule()
                        .fill(LinearGradient(
                            colors: [GlowColor.litBottom, GlowColor.litTop], startPoint: .leading, endPoint: .trailing
                        ))
                        .shadow(color: GlowColor.halo, radius: 3)
                        .frame(width: max(7, geometry.size.width * min(1, progress)))
                        .widgetAccentable()
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}

/// One task: ticking it is the button. Without an item it is done already.
private struct GlowWidgetRow: View {
    var item: WidgetItem?
    var doneTitle = ""

    var body: some View {
        HStack(spacing: 10) {
            if let item {
                Button(intent: CompleteWidgetItemIntent(item: item)) {
                    GlowTick(isDone: false).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Complete \(item.title ?? "task")")
                Text(item.title ?? "Task")
                    .foregroundStyle(GlowColor.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let time = item.timeText {
                    Text(time)
                        .font(.outfit(13, relativeTo: .caption))
                        .foregroundStyle(item.isOverdue ? Color.overdue : GlowColor.quiet)
                        .fixedSize()
                }
            } else {
                GlowTick(isDone: true).widgetAccentable()
                Text(doneTitle)
                    .strikethrough()
                    .foregroundStyle(GlowColor.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("\(doneTitle), done")
            }
        }
        .font(.outfit(15.5, relativeTo: .subheadline))
        .lineLimit(1)
        .frame(minHeight: 28)
    }
}

/// What a widget says when there is nothing of today to show.
private struct GlowWidgetNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.outfit(15.5, relativeTo: .subheadline))
            .foregroundStyle(GlowColor.quiet)
            .lineLimit(2)
    }
}

// MARK: Today

struct GlowTodayWidget: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemMedium { medium } else { small }
        }
        .widgetURL(WidgetLink.today)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var progress: Double { entry.live?.doneFraction ?? 0 }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                GlowDateWindow(date: entry.date, side: 62)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.outfit(27, .extraLight))
                        .foregroundStyle(GlowColor.ink)
                    if let live = entry.live {
                        Text(live.doneText)
                            .font(.outfit(12))
                            .foregroundStyle(GlowColor.quiet)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            GlowWidgetLine(progress: progress).padding(.top, 10)
            Spacer(minLength: 6)
            if let next = entry.live?.nextItem {
                nextRow(next)
            } else {
                GlowWidgetNote(text: entry.live == nil ? "Open Calender" : "All done")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func nextRow(_ item: WidgetItem) -> some View {
        HStack(spacing: 9) {
            Button(intent: CompleteWidgetItemIntent(item: item)) {
                GlowTick(isDone: false).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(item.title ?? "task")")
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title ?? "Task")
                    .font(.outfit(14.5, relativeTo: .subheadline))
                    .foregroundStyle(GlowColor.ink)
                HStack(spacing: 4) {
                    Text(item.timeText ?? "Today")
                        .font(.outfit(12, relativeTo: .caption))
                        .foregroundStyle(item.isOverdue ? Color.overdue : GlowColor.quiet)
                    Spacer(minLength: 0)
                    Button(intent: ScheduleWidgetItemIntent(item: item)) {
                        Image(systemName: "sunrise")
                            .font(TypeScale.icon(15))
                            .foregroundStyle(GlowColor.quiet)
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schedule \(item.title ?? "task") tomorrow")
                }
            }
            .lineLimit(1)
        }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(spacing: 0) {
                GlowDateWindow(date: entry.date, side: 112)
                Spacer(minLength: 8)
                GlowWidgetLine(progress: progress)
            }
            .frame(maxWidth: 112)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.date.formatted(.dateTime.weekday(.wide)))
                        .font(.outfit(28, .extraLight))
                        .foregroundStyle(GlowColor.ink)
                    Spacer(minLength: 0)
                    if let live = entry.live {
                        Text(live.doneText)
                            .font(.outfit(12))
                            .foregroundStyle(GlowColor.quiet)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if let live = entry.live { rows(live) } else { GlowWidgetNote(text: "Open Calender") }
            }
        }
    }

    /// Three rows: what is open, then what was finished last.
    @ViewBuilder
    private func rows(_ live: WidgetSnapshot) -> some View {
        let open = Array(live.items.prefix(3))
        let done = Array((live.doneTitles ?? []).prefix(3 - open.count).enumerated())
        if open.isEmpty && done.isEmpty {
            GlowWidgetNote(text: live.totalCount == 0 ? "Nothing planned" : "All done")
        }
        ForEach(open) { item in
            GlowWidgetRow(item: item)
        }
        ForEach(done, id: \.offset) { _, title in
            GlowWidgetRow(doneTitle: title)
        }
    }
}

// MARK: Live date

struct GlowDateWidget: View {
    let entry: LiveDateEntry

    var body: some View {
        VStack(spacing: 6) {
            GlowDateWindow(date: entry.date, side: 98)
            Spacer(minLength: 0)
            Text(entry.date.formatted(.dateTime.weekday(.wide)))
                .font(.outfit(24, .extraLight))
                .foregroundStyle(GlowColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(WidgetLink.today)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
    }
}

// MARK: Areas

struct GlowAreasWidget: View {
    let entry: CalenderWidgetEntry

    /// The five with the most to do, in the order of the app.
    private var areas: [WidgetArea] {
        let all = entry.live?.areas ?? []
        guard all.count > 5 else { return all }
        let busiest = all.sorted { $0.openCount > $1.openCount }.prefix(5).map(\.id)
        return all.filter { busiest.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Areas")
                    .font(.outfit(26, .extraLight))
                    .foregroundStyle(GlowColor.ink)
                Spacer(minLength: 0)
                Text(next)
                    .font(.outfit(12, relativeTo: .caption))
                    .foregroundStyle(GlowColor.quiet)
            }
            .lineLimit(1)
            HStack(spacing: 8) {
                ForEach(areas) { area in
                    Link(destination: WidgetLink.area(area.id)) { tile(area) }
                        .accessibilityLabel("\(area.name ?? "Area"), \(area.openCount) open tasks")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .widgetURL(WidgetLink.areas)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var next: String {
        guard let live = entry.live else { return "Open Calender" }
        guard let item = live.nextItem else { return "All done" }
        let title = item.title ?? "Task"
        guard let time = item.timeText else { return "Next: \(title)" }
        return "Next: \(title), \(time)"
    }

    private func tile(_ area: WidgetArea) -> some View {
        VStack(spacing: 6) {
            Image(systemName: area.iconName)
                .font(TypeScale.icon(20))
                .foregroundStyle(Color.fill(hex: area.colorHex))
                .frame(height: 25)
            if let name = area.name {
                Text(name)
                    .font(.outfit(12))
                    .foregroundStyle(GlowColor.ink)
                    .minimumScaleFactor(0.65)
            }
            Text(area.openCount == 0 ? " " : "\(area.openCount)")
                .font(.outfit(12))
                .foregroundStyle(GlowColor.quiet)
        }
        .lineLimit(1)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { GlowHollow(radius: 20) }
    }
}

// MARK: Calendar

struct GlowCalendarWidget: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.date.formatted(.dateTime.month(.wide)))
                    .font(.outfit(31, .extraLight))
                    .foregroundStyle(GlowColor.ink)
                Spacer(minLength: 8)
                if let live = entry.live {
                    Text("\(live.openCount) open")
                        .font(.outfit(12.5))
                        .foregroundStyle(GlowColor.quiet)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 3)
            if let live = entry.live {
                month(live)
                rows(live)
            } else {
                GlowWidgetNote(text: "Open Calender")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16)
        .widgetURL(WidgetLink.calendar)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func month(_ live: WidgetSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(weekdays(live).enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .font(.outfit(10.5))
                        .foregroundStyle(GlowColor.quiet)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
            ForEach(Array(weeks(live).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(week) { day in
                        cell(day, isPast: isPast(day, live))
                            .zIndex(day.isToday ? -1 : 0)
                    }
                }
                .zIndex(week.contains { $0.isToday } ? -1 : 0)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 9)
        .background { GlowHollow(radius: 24) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Only the weeks that hold a day of this month.
    private func weeks(_ live: WidgetSnapshot) -> [[WidgetMonthDay]] {
        let all = stride(from: 0, to: live.monthDays.count, by: 7).map { start in
            Array(live.monthDays[start..<min(start + 7, live.monthDays.count)])
        }
        return all.filter { week in week.contains { $0.inMonth } }
    }

    /// The names in the order of the grid, which starts as Settings says.
    private func weekdays(_ live: WidgetSnapshot) -> [String] {
        guard let today = live.monthDays.first(where: \.isToday) else { return live.weekdayInitials }
        let calendar = Calendar.current
        let names = calendar.shortWeekdaySymbols
        let first = calendar.component(.weekday, from: live.dayStart) - 1 - today.index % 7 + 7
        return (0..<7).map { names[(first + $0) % 7] }
    }

    private func isPast(_ day: WidgetMonthDay, _ live: WidgetSnapshot) -> Bool {
        guard let today = live.monthDays.first(where: \.isToday) else { return false }
        return day.index < today.index
    }

    @ViewBuilder
    private func cell(_ day: WidgetMonthDay, isPast: Bool) -> some View {
        if day.inMonth {
            Text("\(day.dayNumber)")
                .font(.outfit(15, day.isToday ? .medium : .regular))
                .foregroundStyle(color(day, isPast: isPast))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { if day.isToday { light } }
                .overlay(alignment: .bottom) {
                    if day.count > 0 && !day.isToday {
                        Circle()
                            .fill(day.tileColorHex.map { Color.fill(hex: $0) } ?? GlowColor.quiet)
                            .frame(width: 5, height: 5)
                    }
                }
                .accessibilityLabel(label(day))
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func color(_ day: WidgetMonthDay, isPast: Bool) -> Color {
        if day.isToday { return mode == .fullColor ? GlowColor.onLight : GlowColor.ink }
        return isPast ? GlowColor.dim : GlowColor.ink
    }

    private func label(_ day: WidgetMonthDay) -> String {
        var text = "\(day.dayNumber)"
        if day.isToday { text += ", today" }
        if day.count > 0 { text += ", \(day.count) planned" }
        return text
    }

    @ViewBuilder
    private var light: some View {
        if mode == .fullColor {
            GlowLight().scaleEffect(0.83)
        } else {
            Circle().fill(Color.white.opacity(0.25)).frame(width: 32, height: 32)
        }
    }

    /// The next task of today, then what comes after today.
    private func rows(_ live: WidgetSnapshot) -> some View {
        let later = Array(live.upcoming.prefix(2))
        let shown = Array((Array(live.items.prefix(max(1, 2 - later.count))) + later).prefix(2))
        return VStack(spacing: 3) {
            if shown.isEmpty {
                GlowWidgetNote(text: "Nothing coming up")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(shown) { item in
                GlowWidgetRow(item: item)
            }
        }
        .frame(height: 60, alignment: .top)
    }
}

// MARK: Focus

/// The ring of a Focus session. While it runs, iOS moves it by itself.
struct GlowTimerRing: View {
    let end: Date?
    let isPaused: Bool
    let remaining: TimeInterval
    let planned: TimeInterval
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            GlowHollow(radius: 200)
            Group {
                if let end, !isPaused, planned > 0 {
                    ProgressView(
                        timerInterval: end.addingTimeInterval(-planned)...end, countsDown: false
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                    .tint(GlowColor.litTop)
                } else if isPaused, planned > 0 {
                    Circle()
                        .trim(from: 0, to: min(1, max(0.001, 1 - remaining / planned)))
                        .stroke(GlowColor.litTop, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .opacity(0.5)
                }
            }
            .shadow(color: GlowColor.halo, radius: lineWidth)
            .padding(lineWidth * 1.6)
            .widgetAccentable()
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct GlowFocusWidget: View {
    let entry: CalenderWidgetEntry

    private var focus: WidgetFocus? { entry.live?.focus }

    var body: some View {
        VStack(spacing: 0) {
            GlowTimerRing(
                end: focus?.endDate, isPaused: focus?.isPaused ?? false,
                remaining: focus?.pausedRemaining ?? 0, planned: focus?.plannedDuration ?? 0
            )
            .overlay { time.padding(.horizontal, 14) }
            .frame(maxWidth: 100, maxHeight: 100)
            Spacer(minLength: 4)
            controls.frame(height: 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(WidgetLink.focus)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var time: some View {
        Group {
            if let focus, focus.isActive, !focus.isPaused, let end = focus.endDate {
                Text(timerInterval: min(entry.date, end)...end, countsDown: true)
            } else if let focus, focus.isActive {
                Text(Self.text(focus.pausedRemaining))
            } else {
                Text("\(focus?.startMinutes ?? 25):00")
            }
        }
        .font(.outfit(26, .extraLight))
        .monospacedDigit()
        .foregroundStyle(GlowColor.ink)
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder
    private var controls: some View {
        if let focus, focus.isActive {
            HStack(spacing: 0) {
                Button(intent: ToggleWidgetFocusIntent()) { icon(focus.isPaused ? "play" : "pause") }
                    .accessibilityLabel(focus.isPaused ? "Resume focus" : "Pause focus")
                Button(intent: ExtendWidgetFocusIntent()) { icon("plus") }
                    .accessibilityLabel("Extend \(focus.extendMinutes ?? 5) minutes")
                Button(intent: FinishWidgetFocusIntent()) { icon("checkmark") }
                    .accessibilityLabel("Finish focus")
            }
            .buttonStyle(.plain)
        } else if let focus, let taskID = focus.nextTaskID {
            Button(intent: StartWidgetFocusIntent(taskID: taskID)) {
                HStack(spacing: 7) {
                    Image(systemName: "play").font(TypeScale.icon(13))
                    Text(focus.nextTaskTitle ?? "Next task")
                        .font(.outfit(14.5, relativeTo: .subheadline))
                        .lineLimit(1)
                }
                .foregroundStyle(GlowColor.link)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start focus")
        } else {
            GlowWidgetNote(text: focus == nil ? "Open Calender" : "Nothing open")
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(TypeScale.icon(17))
            .foregroundStyle(GlowColor.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    static func text(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: Lock Screen

/// iOS chooses the colors here.
struct GlowLockWidget: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: ring
            case .accessoryInline: inline
            default: rectangular
            }
        }
        .widgetURL(WidgetLink.today)
    }

    private var left: String {
        guard let live = entry.live else { return "–" }
        return "\(live.openCount)"
    }

    private var ring: some View {
        Gauge(value: entry.live?.doneFraction ?? 0) {
            Text("left")
        } currentValueLabel: {
            Text(left).font(.outfit(20))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel(entry.live.map { "\($0.doneText), \($0.openCount) left" } ?? "Open Calender")
    }

    private var inline: some View {
        let day = entry.date.formatted(.dateTime.weekday(.abbreviated).day())
        return Text(entry.live.map { "\($0.openCount) left, \(day)" } ?? day)
    }

    private var rectangular: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.outfit(16, .medium, relativeTo: .subheadline))
                Text(detail).font(.outfit(13, relativeTo: .caption)).opacity(0.75)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let next = entry.live?.nextItem {
                Button(intent: CompleteWidgetItemIntent(item: next)) { icon("checkmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Complete \(next.title ?? "task")")
                Button(intent: ScheduleWidgetItemIntent(item: next)) { icon("sunrise") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schedule \(next.title ?? "task") tomorrow")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(TypeScale.icon(17))
            .frame(width: 32, height: 40)
            .contentShape(Rectangle())
    }

    private var title: String {
        guard let live = entry.live else { return "Open Calender" }
        guard let next = live.nextItem else { return live.totalCount == 0 ? "Nothing planned" : "All done" }
        return next.title ?? "Next task"
    }

    private var detail: String {
        guard let live = entry.live else { return entry.date.formatted(.dateTime.weekday(.wide).day()) }
        guard live.nextItem != nil else { return live.doneText }
        guard let time = live.nextItem?.timeText else { return "\(live.openCount) left" }
        return "\(time), \(live.openCount) left"
    }
}
