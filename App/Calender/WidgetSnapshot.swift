import Foundation
import WidgetKit
import Domain
import Application

// MARK: - Widgets, app side
//
// Writes the WidgetSnapshot the home/lock widgets draw, into the
// App Group, on every model read — the same hook that rebuilds the
// notification schedule, syncs the Live Activity and reconciles
// write-back, so widgets can never show a state the rooms don't.
// Timelines reload only when the snapshot actually changed
// (generatedAt aside), so reads that change nothing cost no widget
// refresh budget.
//
// The snapshot is values only: no database access from the
// extension, titles/area names omitted entirely when Hide task
// titles is on. Widget completions queue PendingNotificationAction
// (shared type, one queue) and nudge via Darwin notification; the
// observer below drains that queue — and the focus queue, for the
// lamp widget's pause/play when no Live Activity mirror exists —
// through the same commands as swipe and notification actions.
// Undo stays in the app, as with notification actions.
//
// See docs/widgets-design.md. Drawing is in
// App/CalenderWidgets/CalenderWidgets.swift; shared types and
// intents in App/Shared/WidgetSnapshotShared.swift.

@MainActor
final class WidgetSnapshotWriter {
    static let shared = WidgetSnapshotWriter()

    private weak var model: AppModel?
    private var observingCommands = false

    private init() {}

    /// Called once the model exists (AppModel.open), so a widget tap
    /// can apply at once while the app process is alive instead of
    /// waiting for the next foreground.
    func attach(_ model: AppModel) {
        self.model = model
        guard !observingCommands else { return }
        observingCommands = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let writer = Unmanaged<WidgetSnapshotWriter>
                    .fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in
                    await NotificationManager.shared.drainPendingActions()
                    await writer.model?.drainPendingCaptures()
                    await FocusActivityController.shared.drainCommands()
                    _ = writer // keep the observer's owner explicit
                }
            },
            WidgetSharedStore.commandNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    /// Rebuild and store the snapshot from what the model now
    /// shows; reload widget timelines if anything visible changed.
    func write(from model: AppModel) {
        let snapshot = Self.snapshot(from: model)
        if var previous = WidgetSharedStore.snapshot {
            previous.generatedAt = snapshot.generatedAt
            if previous == snapshot { return }
        }
        WidgetSharedStore.snapshot = snapshot
        // The watch draws a subset of this same snapshot.
        WatchSyncManager.shared.send(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
        // Control Center tiles read the same snapshot.
        ControlCenter.shared.reloadAllControls()
    }

    // MARK: Building the snapshot

    private static func snapshot(from model: AppModel) -> WidgetSnapshot {
        let hideTitles = AppSettings.notificationPreferences.hideTitles
        let today = model.todayDay
        let lists = model.today

        let done = lists?.done.count ?? 0
        let overdue = lists?.overdue.count ?? 0
        let total = done + (lists?.toDo.count ?? 0) + overdue

        let items = todayItems(from: model, hideTitles: hideTitles)
        let upcoming = upcomingItems(from: model, hideTitles: hideTitles)
        let (monthDays, initials) = monthGrid(from: model)

        return WidgetSnapshot(
            generatedAt: Date(),
            dayStart: today.start(in: .current),
            hideTitles: hideTitles,
            doneCount: done,
            totalCount: total,
            overdueCount: overdue,
            items: items,
            upcoming: upcoming,
            areas: model.categories.map { category in
                WidgetArea(
                    id: category.id.uuidString,
                    name: hideTitles ? nil : category.name,
                    colorHex: category.colorHex,
                    iconName: category.iconName,
                    openCount: openCount(in: category.id, model: model)
                )
            },
            monthDays: monthDays,
            weekdayInitials: initials,
            monthName: today.start(in: .current)
                .formatted(.dateTime.month(.wide)),
            year: today.year,
            focus: focusState(from: model, items: items, hideTitles: hideTitles),
            isGlow: AppSettings.design == .glow,
            doneTitles: hideTitles ? [] : doneTitles(from: model)
        )
    }

    private static func doneTitles(from model: AppModel) -> [String] {
        let done = model.today?.done ?? []
        let newest = done.sorted {
            ($0.task.completedAt ?? .distantPast) > ($1.task.completedAt ?? .distantPast)
        }
        return newest.prefix(3).map(\.task.title)
    }

    /// AreasRoom's spine count: open tasks in the area, directly or
    /// through a project.
    private static func openCount(in categoryID: UUID, model: AppModel) -> Int {
        model.allTasks.filter { row in
            !row.task.isCompleted
                && (row.task.categoryID == categoryID
                    || model.project(row.task.projectID)?.categoryID == categoryID)
        }.count
    }

    /// Today's open rows in Today order: overdue first, then timed
    /// schedule entries (occurrences, and work blocks as their
    /// task — the check completes the task, as a notification
    /// Complete does), then the to-do list. Each record once.
    private static func todayItems(
        from model: AppModel, hideTitles: Bool
    ) -> [WidgetItem] {
        guard let lists = model.today else { return [] }
        var items: [WidgetItem] = []
        var seen = Set<String>()
        func add(_ item: WidgetItem) {
            if seen.insert(item.id).inserted { items.append(item) }
        }

        for entry in lists.overdue {
            switch entry {
            case .task(let row):
                add(taskItem(row, model: model, hideTitles: hideTitles,
                             timeText: "Overdue", startDate: nil,
                             isOverdue: true))
            case .occurrence(let row):
                add(occurrenceItem(CalendarOccurrence(row), model: model,
                                   hideTitles: hideTitles,
                                   timeText: "Overdue", isOverdue: true))
            }
        }
        for entry in lists.schedule {
            switch entry {
            case .occurrence(let row) where !row.occurrence.isCompleted:
                let occurrence = CalendarOccurrence(row)
                add(occurrenceItem(
                    occurrence, model: model, hideTitles: hideTitles,
                    timeText: timeText(for: occurrence.effectiveDate,
                                       model: model),
                    isOverdue: false
                ))
            case .block(let block, let isDone) where !isDone:
                if let row = model.taskRow(block.taskID),
                   !row.task.isCompleted {
                    add(taskItem(
                        row, model: model, hideTitles: hideTitles,
                        timeText: block.startDate.formatted(
                            date: .omitted, time: .shortened
                        ),
                        startDate: block.startDate, isOverdue: false
                    ))
                }
            case .event, .occurrence, .block:
                break // Events are not completable; done rows leave.
            }
        }
        for row in lists.toDo {
            add(taskItem(
                row, model: model, hideTitles: hideTitles,
                timeText: timeText(for: row, model: model),
                startDate: startDate(for: row),
                isOverdue: false
            ))
        }
        return Array(items.prefix(8))
    }

    /// Open rows after today for the large pad: planned/deadline
    /// tasks and occurrences, soonest first.
    private static func upcomingItems(
        from model: AppModel, hideTitles: Bool
    ) -> [WidgetItem] {
        let today = model.todayDay
        var dated: [(day: LocalDay, item: WidgetItem)] = []

        for row in model.openTasks where row.task.schedule == nil {
            let day = [row.task.plannedDay, row.task.deadline?.day]
                .compactMap { $0 }.min()
            guard let day, day > today else { continue }
            dated.append((day, taskItem(
                row, model: model, hideTitles: hideTitles,
                timeText: dayText(day, start: startDate(for: row)),
                startDate: startDate(for: row), isOverdue: false
            )))
        }
        for row in model.occurrenceRows
        where !row.isCompleted && !row.isPaused {
            let day = LocalDay(containing: row.effectiveDate, in: .current)
            guard day > today else { continue }
            dated.append((day, occurrenceItem(
                row, model: model, hideTitles: hideTitles,
                timeText: dayText(
                    day,
                    start: hasTime(row.effectiveDate, model: model)
                        ? row.effectiveDate : nil
                ),
                isOverdue: false
            )))
        }
        return dated
            .sorted { ($0.day, $0.item.startDate ?? .distantFuture)
                < ($1.day, $1.item.startDate ?? .distantFuture) }
            .prefix(6)
            .map(\.item)
    }

    private static func taskItem(
        _ row: TaskRow, model: AppModel, hideTitles: Bool,
        timeText: String?, startDate: Date?, isOverdue: Bool
    ) -> WidgetItem {
        let task = row.task
        let category = model.category(task.categoryID)
            ?? model.project(task.projectID).flatMap {
                model.category($0.categoryID)
            }
        return WidgetItem(
            id: "task-\(task.id.uuidString)",
            kind: .task,
            recordID: task.id.uuidString,
            ownerKind: nil,
            originalDay: nil,
            title: hideTitles ? nil : task.title,
            timeText: timeText,
            startDate: startDate,
            colorHex: category?.colorHex
                ?? model.project(task.projectID)?.colorHex,
            iconName: category?.iconName ?? "checkmark.circle",
            isOverdue: isOverdue,
            areaID: category?.id.uuidString
        )
    }

    private static func occurrenceItem(
        _ row: CalendarOccurrence, model: AppModel, hideTitles: Bool,
        timeText: String?, isOverdue: Bool
    ) -> WidgetItem {
        let category: Domain.Category?
        switch row.owner.kind {
        case .routine:
            let routine = model.routines.first { $0.id == row.owner.id }
            category = model.category(routine?.categoryID)
        case .task:
            let task = model.taskRow(row.owner.id)?.task
            category = model.category(task?.categoryID)
                ?? model.project(task?.projectID).flatMap {
                    model.category($0.categoryID)
                }
        default:
            category = nil
        }
        return WidgetItem(
            id: "occ-\(row.owner.id.uuidString)-\(row.originalDay)",
            kind: .occurrence,
            recordID: row.owner.id.uuidString,
            ownerKind: row.owner.kind.rawValue,
            originalDay: row.originalDay.description,
            title: hideTitles ? nil : row.title,
            timeText: timeText,
            startDate: hasTime(row.effectiveDate, model: model)
                ? row.effectiveDate : nil,
            colorHex: category?.colorHex,
            iconName: category?.iconName ?? "repeat",
            isOverdue: isOverdue,
            areaID: category?.id.uuidString
        )
    }

    /// An occurrence at exactly midnight has no real time (the
    /// notification scheduler treats it the same way).
    private static func hasTime(_ date: Date, model: AppModel) -> Bool {
        let day = LocalDay(containing: date, in: .current)
        return date != day.start(in: .current)
    }

    private static func timeText(
        for date: Date, model: AppModel
    ) -> String? {
        hasTime(date, model: model)
            ? date.formatted(date: .omitted, time: .shortened) : nil
    }

    private static func startDate(for row: TaskRow) -> Date? {
        if let block = row.nextBlock { return block.startDate }
        if case .moment(let date) = row.task.deadline?.due { return date }
        return nil
    }

    private static func timeText(
        for row: TaskRow, model: AppModel
    ) -> String? {
        guard let start = startDate(for: row),
              LocalDay(containing: start, in: .current) == model.todayDay
        else { return nil }
        return start.formatted(date: .omitted, time: .shortened)
    }

    private static func dayText(_ day: LocalDay, start: Date?) -> String {
        let weekday = day.start(in: .current)
            .formatted(.dateTime.weekday(.abbreviated))
        guard let start else { return weekday }
        return "\(weekday) \(start.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Month grid (large pad)

    /// 42 cells from the Settings first weekday, dominant tile per
    /// day by CalendarRoom's rule (the area with the most on
    /// that day; blocks, events and shown Apple
    /// calendars count toward the tile, as on the pad).
    private static func monthGrid(
        from model: AppModel
    ) -> (days: [WidgetMonthDay], initials: [String]) {
        let today = model.todayDay
        let first = today.firstOfMonth
        let firstWeekday = AppSettings.resolvedFirstWeekday.rawValue
        let lead = (first.weekday.rawValue - firstWeekday + 7) % 7
        let gridStart = first.adding(days: -lead)

        let initials = (0..<7).map { offset -> String in
            let day = gridStart.adding(days: offset)
            let letter = day.start(in: .current)
                .formatted(.dateTime.weekday(.narrow))
            return letter
        }

        let days = (0..<42).map { index -> WidgetMonthDay in
            let day = gridStart.adding(days: index)
            let tile = tile(on: day, model: model)
            return WidgetMonthDay(
                index: index,
                dayNumber: day.day,
                inMonth: day.month == today.month && day.year == today.year,
                isToday: day == today,
                tileIconName: tile?.icon,
                tileColorHex: tile?.hex,
                isMilestone: false,
                count: tile?.count ?? 0
            )
        }
        return (days, initials)
    }

    private static func tile(
        on day: LocalDay, model: AppModel
    ) -> (icon: String, hex: String?, count: Int)? {
        var counts: [String: (icon: String, hex: String?, count: Int)] = [:]
        func add(icon: String, hex: String?) {
            let key = hex ?? icon
            counts[key] = (icon, hex, (counts[key]?.count ?? 0) + 1)
        }
        for row in model.allTasks where !row.task.isCompleted
            && (row.task.plannedDay == day || row.task.deadline?.day == day) {
            if let category = model.category(row.task.categoryID) {
                add(icon: category.iconName, hex: category.colorHex)
            } else if let project = model.project(row.task.projectID) {
                add(icon: "folder", hex: project.colorHex)
            } else {
                add(icon: "checkmark.circle", hex: nil)
            }
        }
        for block in model.workBlocks
        where LocalDay(containing: block.startDate, in: .current) == day {
            if let category = model.category(
                model.taskRow(block.taskID)?.task.categoryID
            ) {
                add(icon: category.iconName, hex: category.colorHex)
            } else if let project = model.project(block.projectID) {
                add(icon: "folder", hex: project.colorHex)
            } else {
                add(icon: "clock", hex: nil)
            }
        }
        for row in model.occurrenceRows where !row.isCompleted
            && LocalDay(containing: row.effectiveDate, in: .current) == day {
            let category: Domain.Category?
            switch row.owner.kind {
            case .routine:
                let routine = model.routines.first { $0.id == row.owner.id }
                category = model.category(routine?.categoryID)
            case .task:
                category = model.category(
                    model.taskRow(row.owner.id)?.task.categoryID
                )
            default:
                category = nil
            }
            add(icon: category?.iconName ?? "repeat",
                hex: category?.colorHex)
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    add(icon: "calendar", hex: nil)
                }
            case .allDay(let first, let last):
                if day >= first, day <= last { add(icon: "calendar", hex: nil) }
            }
        }
        for event in model.appleEvents where event.days().contains(day) {
            add(icon: "calendar", hex: event.colorHex)
        }

        let count = counts.values.reduce(0) { $0 + $1.count }
        guard let best = counts.values.max(by: { $0.count < $1.count })
        else { return nil }
        return (best.icon, best.hex, count)
    }

    // MARK: Focus

    private static func focusState(
        from model: AppModel, items: [WidgetItem], hideTitles: Bool
    ) -> WidgetFocus {
        if let session = model.focusSession {
            let row = model.taskRow(session.taskID)
            let area = model.category(row?.task.categoryID)
            let project = model.project(row?.task.projectID)
            return WidgetFocus(
                sessionID: session.id.uuidString,
                taskTitle: hideTitles ? nil : (row?.task.title ?? "Focus"),
                areaColorHex: area?.colorHex ?? project?.colorHex,
                endDate: session.endsAt,
                isPaused: session.isPaused,
                pausedRemaining: session.remaining(at: Date()),
                plannedDuration: session.plannedDuration,
                nextTaskID: nil,
                nextTaskTitle: nil,
                startMinutes: AppSettings.focusMinutes(
                    estimate: row?.task.estimatedDuration
                ),
                extendMinutes: AppSettings.focusExtendMinutes
            )
        }
        // Idle: the play button starts the first open task, else a
        // repeating task that is due. A routine has no task to focus on.
        let next = items.nextToFocus
        let estimate = next.flatMap { item in
            model.taskRow(UUID(uuidString: item.recordID))?
                .task.estimatedDuration
        }
        return WidgetFocus(
            sessionID: nil,
            taskTitle: nil,
            areaColorHex: next?.colorHex,
            endDate: nil,
            isPaused: false,
            pausedRemaining: 0,
            plannedDuration: 0,
            nextTaskID: next?.recordID,
            nextTaskTitle: hideTitles ? nil : next?.title,
            startMinutes: AppSettings.focusMinutes(estimate: estimate),
            extendMinutes: AppSettings.focusExtendMinutes
        )
    }
}
