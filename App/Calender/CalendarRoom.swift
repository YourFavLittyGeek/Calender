import SwiftUI
import Domain
import Application

/// The calendar: an odometer hero for the visible period, a spiral-bound
/// desk pad you can flip by dragging its top edge or with the chevrons,
/// month grid with area dots and milestone badges, a week timeline with
/// hatched off-hours and conflict marks, and an unscheduled tray whose
/// suggested slots come from the real scheduling engine.
struct CalendarRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Mode: String, CaseIterable {
        case month = "Month"
        case week = "Week"
    }

    /// Settings → Default calendar mode; changes are remembered for
    /// "Last used".
    @State private var mode = AppSettings.calendarMode.mode
    private var preferences = AppPreferences()
    @State private var visibleMonth = LocalDay(containing: Date(), in: .current).firstOfMonth
    @State private var selectedDay = LocalDay(containing: Date(), in: .current)
    @State private var showsAllMonth = false
    /// Vertical drag on the pad, for the page-peel transform.
    @State private var peel: CGFloat = 0
    @Namespace private var segmentNamespace

    var body: some View {
        RoomFrame(title: "Calendar") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    hero
                    pad
                    dayList
                    unscheduledTray
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: mode) { _, newMode in
            UserDefaults.standard.set(newMode.rawValue, forKey: AppSettings.lastCalendarModeKey)
        }
    }

    // MARK: Hero

    private var periodRange: (start: LocalDay, end: LocalDay) {
        switch mode {
        case .month:
            let start = visibleMonth
            return (start, start.addingMonths(1).adding(days: -1))
        case .week:
            let start = selectedDay.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday)
            return (start, start.adding(days: 6))
        }
    }

    private var periodTaskCount: Int {
        let range = periodRange
        var ids = Set<UUID>()
        for row in model.allTasks {
            let task = row.task
            if let planned = task.plannedDay, planned >= range.start, planned <= range.end {
                ids.insert(task.id)
            }
            if let deadline = task.deadline, deadline.day >= range.start, deadline.day <= range.end {
                ids.insert(task.id)
            }
        }
        return ids.count
    }

    private var periodHours: Double {
        let range = periodRange
        let start = range.start.start(in: .current)
        let end = range.end.adding(days: 1).start(in: .current)
        let seconds = model.workBlocks
            .filter { $0.startDate >= start && $0.startDate < end }
            .reduce(0.0) { $0 + $1.duration }
        return seconds / 3600
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                OdometerNumber(value: Double(periodTaskCount))
                    .font(.system(.title, design: .monospaced).weight(.semibold))
                Text("tasks")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.secondary)
                OdometerNumber(
                    value: periodHours,
                    fractionDigits: periodHours.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
                )
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .foregroundStyle(.secondary)
                Text("h planned")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Today") { goToToday() }
                    .accessibilityLabel("Go to today")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                segmentedControl
                Spacer(minLength: 0)
                Text(periodLabel)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
    }

    private var periodLabel: String {
        switch mode {
        case .month: visibleMonth.monthText
        case .week:
            "\(periodRange.start.shortText) – \(periodRange.end.shortText)"
        }
    }

    private var segmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases, id: \.self) { item in
                Button {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        mode = item
                        if item == .month {
                            visibleMonth = selectedDay.firstOfMonth
                        }
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(mode == item ? .semibold : .medium))
                        .foregroundStyle(mode == item ? Color.page : Color.primary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 34)
                        .background {
                            if mode == item {
                                Capsule()
                                    .fill(Color.primary)
                                    .matchedGeometryEffect(id: "calendar-mode", in: segmentNamespace)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.card, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 1) }
    }

    // MARK: The pad

    private var pad: some View {
        ZStack {
            // Stacked pages behind the pad.
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.cardHover)
                .offset(y: 14)
                .scaleEffect(x: 0.965, y: 1)
                .opacity(0.55)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.cardHover)
                .offset(y: 7)
                .scaleEffect(x: 0.982, y: 1)
                .opacity(0.8)

            VStack(spacing: 12) {
                padHeader
                weekdayHeader
                if mode == .month {
                    monthGrid
                } else {
                    weekStrip
                    timeline
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 22)
            .padding(.bottom, 16)
            .background(Color.elevated, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: 1)
            }
            .overlay(alignment: .top) { spiralRings }
            .shadow(color: .black.opacity(0.14), radius: 16 + abs(peel) / 6, x: 0, y: 8)
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : Double(max(-16, min(16, peel / 9)))),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.55
            )
            .offset(y: reduceMotion ? 0 : peel * 0.22)
            .scaleEffect(reduceMotion ? 1 : 1 - min(abs(peel), 140) / 2600)
            .opacity(1 - min(abs(peel), 220) / 900)
        }
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    /// Spiral rings through punched holes along the top edge.
    private var spiralRings: some View {
        HStack(spacing: 0) {
            ForEach(0..<9, id: \.self) { _ in
                VStack(spacing: 2) {
                    Capsule()
                        .strokeBorder(Color.hairlineStrong, lineWidth: 2.5)
                        .frame(width: 9, height: 24)
                    Circle()
                        .fill(Color.page)
                        .overlay { Circle().strokeBorder(Color.hairline, lineWidth: 1) }
                        .frame(width: 8, height: 8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 18)
        .offset(y: -13)
        .accessibilityHidden(true)
    }

    private var padHeader: some View {
        HStack(spacing: 8) {
            Button {
                flip(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mode == .month ? "Previous month" : "Previous week")

            Text(mode == .month ? visibleMonth.monthText : periodLabel)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)

            Button {
                flip(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mode == .month ? "Next month" : "Next week")
        }
        .contentShape(Rectangle())
        .gesture(pageDrag)
        .accessibilityHint("Drag up or down to flip the page")
    }

    /// Dragging the pad's top edge flips the page, with the peel transform
    /// following the finger. The chevrons do the same for anyone who
    /// cannot or does not want to drag.
    private var pageDrag: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                peel = value.translation.height
            }
            .onEnded { value in
                let predicted = value.predictedEndTranslation.height
                if predicted < -70 {
                    flip(1)
                } else if predicted > 70 {
                    flip(-1)
                } else {
                    withAnimation(Motion.page(reduceMotion: reduceMotion)) { peel = 0 }
                }
            }
    }

    private func flip(_ direction: Int) {
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            peel = 0
            switch mode {
            case .month:
                visibleMonth = visibleMonth.addingMonths(direction)
                if selectedDay.firstOfMonth != visibleMonth {
                    selectedDay = model.todayDay.firstOfMonth == visibleMonth
                        ? model.todayDay
                        : visibleMonth
                }
            case .week:
                selectedDay = selectedDay.adding(days: 7 * direction)
                visibleMonth = selectedDay.firstOfMonth
            }
            showsAllMonth = false
        }
    }

    private func goToToday() {
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            selectedDay = model.todayDay
            visibleMonth = model.todayDay.firstOfMonth
            showsAllMonth = false
        }
    }

    private var weekdayHeader: some View {
        // Monday-first names, rotated to the Settings first weekday.
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let offset = (preferences.resolvedFirstWeekday.rawValue + 5) % 7
        let ordered = Array(names[offset...] + names[..<offset])
        return HStack(spacing: 4) {
            ForEach(ordered, id: \.self) { name in
                Text(name.uppercased())
                    .font(.caption2.monospaced().weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Month grid

    private var monthDays: [LocalDay] {
        let first = visibleMonth.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday)
        return (0..<42).map { first.adding(days: $0) }
    }

    private var monthGrid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7),
            spacing: 4
        ) {
            ForEach(monthDays, id: \.self) { day in
                dayCell(day, inMonth: day.month == visibleMonth.month)
            }
        }
        .animation(Motion.page(reduceMotion: reduceMotion), value: visibleMonth)
    }

    private var weekStrip: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                dayCell(selectedDay.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday).adding(days: offset), inMonth: true)
            }
        }
        .animation(Motion.page(reduceMotion: reduceMotion), value: selectedDay.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday))
    }

    private func dayCell(_ day: LocalDay, inMonth: Bool) -> some View {
        let isSelected = day == selectedDay
        let isToday = day == model.todayDay
        let dots = dotColors(on: day)
        let hasMilestone = model.milestones.contains { $0.targetDay == day }
        return Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                selectedDay = day
                if day.firstOfMonth != visibleMonth, mode == .month {
                    visibleMonth = day.firstOfMonth
                }
                showsAllMonth = false
            }
        } label: {
            VStack(spacing: 3) {
                if hasMilestone {
                    // The mockup's milestone badge replaces the numeral,
                    // with the date kept in a corner chip.
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.milestone)
                            .frame(width: 28, height: 28)
                            .overlay {
                                Image(systemName: "diamond.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.page)
                            }
                        Text("\(day.day)")
                            .font(.caption2.monospaced().weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 3)
                            .background(Color.elevated, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(Color.hairline, lineWidth: 1)
                            }
                            .offset(x: 4, y: 4)
                    }
                } else {
                    Text("\(day.day)")
                        .font(.body.weight(isToday || isSelected ? .bold : .regular))
                        .monospacedDigit()
                }
                HStack(spacing: 3) {
                    ForEach(Array(dots.prefix(3).enumerated()), id: \.offset) { _, color in
                        Circle().fill(color).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 7)
            }
            .foregroundStyle(isSelected ? Color.page : Color.primary)
            .opacity(inMonth ? 1 : 0.35)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary)
                        .matchedGeometryEffect(id: "calendar-selected-day", in: segmentNamespace)
                } else if isToday {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(day, dots: dots.count, milestone: hasMilestone))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func dayAccessibilityLabel(_ day: LocalDay, dots: Int, milestone: Bool) -> String {
        var parts = [day.text]
        if day == model.todayDay { parts.append("today") }
        if dots > 0 { parts.append("\(dots) areas with items") }
        if milestone { parts.append("milestone") }
        return parts.joined(separator: ", ")
    }

    /// Area colors present on a day: from tasks planned or due, blocks,
    /// occurrences and milestones' projects.
    private func dotColors(on day: LocalDay) -> [Color] {
        var hexes: [String] = []
        func add(_ hex: String?) {
            if let hex, !hexes.contains(hex) { hexes.append(hex) }
        }
        for row in model.allTasks where row.task.plannedDay == day || row.task.deadline?.day == day {
            add(model.category(row.task.categoryID)?.colorHex
                ?? model.project(row.task.projectID)?.colorHex)
        }
        for block in model.workBlocks where LocalDay(containing: block.startDate, in: .current) == day {
            add(model.project(block.projectID)?.colorHex
                ?? model.category(model.taskRow(block.taskID)?.task.categoryID)?.colorHex)
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == day {
            add(colorHex(for: occurrence))
        }
        return hexes.map(Color.fill(hex:))
    }

    private func colorHex(for occurrence: CalendarOccurrence) -> String? {
        switch occurrence.owner.kind {
        case .routine:
            let routine = model.routines.first { $0.id == occurrence.owner.id }
            return model.category(routine?.categoryID)?.colorHex
        case .task:
            let row = model.taskRow(occurrence.owner.id)
            return model.category(row?.task.categoryID)?.colorHex
                ?? model.project(row?.task.projectID)?.colorHex
        default:
            return nil
        }
    }

    // MARK: Week timeline

    private struct TimelineItem: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let colorHex: String?
        let isDone: Bool
    }

    private var timelineItems: [TimelineItem] {
        var items: [TimelineItem] = []
        for block in model.workBlocks
        where LocalDay(containing: block.startDate, in: .current) == selectedDay {
            items.append(TimelineItem(
                id: "block-\(block.id)", title: block.title,
                start: block.startDate, end: block.endDate,
                colorHex: model.project(block.projectID)?.colorHex
                    ?? model.category(model.taskRow(block.taskID)?.task.categoryID)?.colorHex,
                isDone: model.taskRow(block.taskID)?.task.isCompleted ?? false
            ))
        }
        for event in model.events {
            if case .timed(let start, let end) = event.timing,
               LocalDay(containing: start, in: .current) == selectedDay {
                items.append(TimelineItem(
                    id: "event-\(event.id)", title: event.title,
                    start: start, end: end, colorHex: nil, isDone: false
                ))
            }
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == selectedDay {
            items.append(TimelineItem(
                id: "occurrence-\(occurrence.id)", title: occurrence.title,
                start: occurrence.effectiveDate,
                end: occurrence.effectiveDate.addingTimeInterval(occurrence.estimatedDuration ?? 1800),
                colorHex: colorHex(for: occurrence),
                isDone: occurrence.isCompleted
            ))
        }
        return items.sorted { $0.start < $1.start }
    }

    private var timeline: some View {
        let items = timelineItems
        let working = model.workingWindow(on: selectedDay)
        let dayStart = selectedDay.start(in: .current)
        func minutes(_ date: Date) -> Int { Int(date.timeIntervalSince(dayStart) / 60) }
        // Settings → Timeline hours: all day shows the whole day;
        // working hours starts at the working window (8–18 until set)
        // and stretches to fit items outside it.
        let allDay = preferences.timelineHours == .allDay
        var startMinutes = allDay ? 0 : (working.map { minutes($0.start) } ?? 8 * 60)
        var endMinutes = allDay ? 24 * 60 : (working.map { minutes($0.end) } ?? 18 * 60)
        for item in items {
            startMinutes = min(startMinutes, minutes(item.start))
            endMinutes = max(endMinutes, minutes(item.end))
        }
        let startHour = max(0, startMinutes / 60)
        let endHour = min(24, max(startHour + 4, (endMinutes + 59) / 60))
        let hourHeight: CGFloat = 54
        let ghosts = ghostSuggestions

        return VStack(alignment: .leading, spacing: 8) {
            if working == nil {
                Text(model.workingHours.isEmpty
                    ? "No working hours set, so the whole day is hatched."
                    : "Not a working day.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(startHour..<endHour, id: \.self) { hour in
                        HStack(alignment: .top, spacing: 8) {
                            Text(hourLabel(hour))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                            ZStack(alignment: .topLeading) {
                                if !isWorkingHour(hour, working: working, dayStart: dayStart) {
                                    HatchPattern()
                                }
                                Rectangle()
                                    .fill(Color.hairline)
                                    .frame(height: 1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .frame(height: hourHeight, alignment: .top)
                    }
                }

                ForEach(items) { item in
                    timelineBlock(
                        item,
                        conflicts: items.contains {
                            $0.id != item.id && $0.start < item.end && item.start < $0.end
                        }
                    )
                    .padding(.leading, 56)
                    .offset(y: CGFloat(minutes(item.start) - startHour * 60) / 60 * hourHeight)
                    .frame(height: max(30, CGFloat(minutes(item.end) - minutes(item.start)) / 60 * hourHeight - 3))
                }

                ForEach(ghosts) { ghost in
                    Button {
                        Task { await model.acceptSuggestion(ghost.interval, for: ghost.task) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.caption)
                            Text("Suggested: \(ghost.task.title), \(ghost.interval.start.timeText)")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .background(Color.card.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schedule \(ghost.task.title) at \(ghost.interval.start.timeText)")
                    .padding(.leading, 56)
                    .offset(y: CGFloat(minutes(ghost.interval.start) - startHour * 60) / 60 * hourHeight)
                }

                if selectedDay == model.todayDay {
                    let nowMinutes = minutes(Date())
                    if nowMinutes >= startHour * 60, nowMinutes < endHour * 60 {
                        HStack(spacing: 6) {
                            Circle().fill(Color.overdue).frame(width: 7, height: 7)
                            Rectangle().fill(Color.overdue).frame(height: 1.5)
                        }
                        .padding(.leading, 50)
                        .offset(y: CGFloat(nowMinutes - startHour * 60) / 60 * hourHeight)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func isWorkingHour(_ hour: Int, working: DateInterval?, dayStart: Date) -> Bool {
        guard let working else { return false }
        let hourStart = dayStart.addingTimeInterval(TimeInterval(hour * 3600))
        return hourStart >= working.start && hourStart < working.end
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func timelineBlock(_ item: TimelineItem, conflicts: Bool) -> some View {
        let color = item.colorHex.map(Color.fill(hex:)) ?? .gray
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(item.isDone)
                    .lineLimit(1)
                Text(item.start.rangeText(to: item.end))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            if conflicts {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.overdue)
                    .accessibilityLabel("Overlaps something else")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    conflicts ? Color.overdue : Color.hairline,
                    style: StrokeStyle(lineWidth: conflicts ? 1.4 : 1, dash: conflicts ? [5, 4] : [])
                )
        }
        .accessibilityElement(children: .combine)
    }

    /// Suggested slots for the first unscheduled task that land on the
    /// selected day, drawn as dashed ghosts. Tapping books one.
    private struct Ghost: Identifiable {
        let task: TaskItem
        let interval: DateInterval
        var id: Date { interval.start }
    }

    private var ghostSuggestions: [Ghost] {
        guard let first = model.unscheduledTasks.first else { return [] }
        return model.suggestions(for: first.task)
            .filter { LocalDay(containing: $0.start, in: .current) == selectedDay }
            .prefix(preferences.suggestionsShown)
            .map { Ghost(task: first.task, interval: $0) }
    }

    // MARK: Selected day / whole month

    private enum DayItem: Identifiable {
        case task(TaskRow)
        case block(ScheduledWorkBlock)
        case event(CalendarEventSnapshot)
        case occurrence(CalendarOccurrence)
        case milestone(Milestone, Project?)

        var id: String {
            switch self {
            case .task(let row): "task-\(row.id)"
            case .block(let block): "block-\(block.id)"
            case .event(let event): "event-\(event.id)"
            case .occurrence(let occurrence): "occurrence-\(occurrence.id)"
            case .milestone(let milestone, _): "milestone-\(milestone.id)"
            }
        }
    }

    private func items(on day: LocalDay) -> [DayItem] {
        var timed: [(Date, DayItem)] = []
        var untimed: [DayItem] = []
        // A task with a block this day is shown by its block, unless it is
        // also due this day.
        let blockedTaskIDs = Set(
            model.workBlocks
                .filter { LocalDay(containing: $0.startDate, in: .current) == day }
                .compactMap(\.taskID)
        )
        for row in model.allTasks where row.task.plannedDay == day || row.task.deadline?.day == day {
            if blockedTaskIDs.contains(row.id), row.task.deadline?.day != day { continue }
            untimed.append(.task(row))
        }
        for block in model.workBlocks where LocalDay(containing: block.startDate, in: .current) == day {
            timed.append((block.startDate, .block(block)))
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    timed.append((start, .event(event)))
                }
            case .allDay(let first, let last):
                if day >= first, day <= last {
                    untimed.append(.event(event))
                }
            }
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == day {
            timed.append((occurrence.effectiveDate, .occurrence(occurrence)))
        }
        for milestone in model.milestones where milestone.targetDay == day {
            untimed.append(.milestone(milestone, model.project(milestone.projectID)))
        }
        return timed.sorted { $0.0 < $1.0 }.map(\.1) + untimed
    }

    @ViewBuilder
    private var dayList: some View {
        if showsAllMonth, mode == .month {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeader(title: visibleMonth.monthText)
                    Button("Show selected day") {
                        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                            showsAllMonth = false
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                }
                ForEach(monthDays.filter { $0.month == visibleMonth.month && !items(on: $0).isEmpty }, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: day.shortText, detail: "\(items(on: day).count)")
                        ForEach(items(on: day)) { item in
                            dayItemView(item)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionHeader(
                        title: selectedDay == model.todayDay ? "Today" : selectedDay.shortText,
                        detail: "\(items(on: selectedDay).count)"
                    )
                    if mode == .month {
                        Button("Show all of \(visibleMonth.monthText)") {
                            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                                showsAllMonth = true
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .buttonStyle(.plain)
                    }
                }
                if items(on: selectedDay).isEmpty {
                    Text("Nothing on this day.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(items(on: selectedDay)) { item in
                        dayItemView(item)
                    }
                }
            }
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: selectedDay)
        }
    }

    @ViewBuilder
    private func dayItemView(_ item: DayItem) -> some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence)
        case .block(let block):
            plainDayCard(
                title: block.title,
                detail: block.startDate.rangeText(to: block.endDate),
                symbol: "clock",
                colorHex: model.project(block.projectID)?.colorHex
            )
        case .event(let event):
            plainDayCard(
                title: event.title,
                detail: eventDetail(event),
                symbol: "calendar",
                colorHex: nil
            )
        case .milestone(let milestone, let project):
            plainDayCard(
                title: milestone.title,
                detail: project.map { "Milestone · \($0.title)" } ?? "Milestone",
                symbol: "diamond.fill",
                colorHex: nil,
                isMilestone: true,
                isDone: milestone.isCompleted
            )
        }
    }

    private func eventDetail(_ event: CalendarEventSnapshot) -> String {
        if case .timed(let start, let end) = event.timing {
            return start.rangeText(to: end)
        }
        return "All day"
    }

    private func plainDayCard(
        title: String, detail: String, symbol: String,
        colorHex: String?, isMilestone: Bool = false, isDone: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(
                    isMilestone ? Color.milestone
                        : colorHex.map(Color.text(hex:)) ?? .secondary
                )
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? .secondary : .primary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .cardSurface(radius: 18)
        .accessibilityElement(children: .combine)
    }

    // MARK: Unscheduled tray

    private var unscheduledTray: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Unscheduled", detail: "\(model.unscheduledTasks.count)")
            if model.unscheduledTasks.isEmpty {
                Text("Everything open has a time. ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if model.workingHours.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Suggestions need your working hours, so slots land inside them and clear of everything else.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Use Monday–Friday, 9–5") {
                        Task { await model.useDefaultWorkingHours() }
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(radius: 18)
            }
            ForEach(Array(model.unscheduledTasks.prefix(5))) { row in
                trayRow(row)
            }
            if model.unscheduledTasks.count > 5 {
                Text("And \(model.unscheduledTasks.count - 5) more in Areas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func trayRow(_ row: TaskRow) -> some View {
        let suggestions = model.workingHours.isEmpty ? [] : model.suggestions(for: row.task)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(row.task.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let estimate = row.task.estimatedDuration {
                    TagPill(text: durationText(estimate), systemImage: "clock")
                }
                Spacer(minLength: 0)
            }
            if model.workingHours.isEmpty {
                EmptyView()
            } else if suggestions.isEmpty {
                Text("No free slot in working hours before its deadline, or in the next week.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(suggestions.prefix(preferences.suggestionsShown).enumerated()), id: \.offset) { _, slot in
                            Button {
                                Task { await model.acceptSuggestion(slot, for: row.task) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "sparkles").font(.caption)
                                    Text(slotLabel(slot))
                                        .font(.subheadline.weight(.medium))
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background(Color.pill, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(
                                        Color.primary.opacity(0.45),
                                        style: StrokeStyle(lineWidth: 1.1, dash: [5, 4])
                                    )
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Schedule \(row.task.title) \(slotLabel(slot))")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: 18)
    }

    private func slotLabel(_ slot: DateInterval) -> String {
        let day = LocalDay(containing: slot.start, in: .current)
        let dayText = day == model.todayDay ? "Today" : day.shortText
        return "\(dayText) \(slot.start.timeText)"
    }
}
