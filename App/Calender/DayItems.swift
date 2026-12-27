import Foundation
import Domain
import Application

/// One thing on a day, for the Calendar's list, the Day page and Ask.
enum DayItem: Identifiable {
    case task(TaskRow)
    /// A task at its booked time: completable like any task.
    case timedTask(TaskRow, ScheduledWorkBlock)
    case block(ScheduledWorkBlock)
    case event(CalendarEventSnapshot)
    case occurrence(CalendarOccurrence)
    case appleEvent(AppleCalendarEvent)

    var id: String {
        switch self {
        case .task(let row): "task-\(row.id)"
        case .timedTask(_, let block), .block(let block): "block-\(block.id)"
        case .event(let event): "event-\(event.id)"
        case .occurrence(let occurrence): "occurrence-\(occurrence.id)"
        case .appleEvent(let event): "apple-\(event.id)"
        }
    }

    var isCompleted: Bool {
        switch self {
        case .task(let row), .timedTask(let row, _): row.task.isCompleted
        case .occurrence(let occurrence): occurrence.isCompleted
        case .block, .event, .appleEvent: false
        }
    }

    /// What completing this item completes; nil for events.
    var completableID: String? {
        switch self {
        case .task(let row), .timedTask(let row, _): "task-\(row.id)"
        case .occurrence: id
        case .block, .event, .appleEvent: nil
        }
    }
}

extension AppModel {
    /// Everything on a day: timed items first in time order, then untimed. A task shown at
    /// its booked time is not repeated. An all-day (or multi-day) block belongs to
    /// every day it covers.
    func dayItems(on day: LocalDay) -> [DayItem] {
        var timed: [(Date, DayItem)] = []
        var untimed: [DayItem] = []
        let blockedTaskIDs = Set(
            workBlocks
                .filter { $0.covers(day) }
                .compactMap(\.taskID)
        )
        for row in allTasks
        where row.task.plannedDay == day || row.task.deadline?.day == day {
            if blockedTaskIDs.contains(row.id) { continue }
            untimed.append(.task(row))
        }
        for block in workBlocks where block.covers(day) {
            // A repeating task is completed by its occurrence, not here.
            let item: DayItem = if let row = taskRow(block.taskID), row.task.schedule == nil {
                .timedTask(row, block)
            } else {
                .block(block)
            }
            if block.isAllDaySpan {
                untimed.append(item)
            } else {
                timed.append((
                    max(block.startDate, day.start(in: .current)),
                    item
                ))
            }
        }
        for event in events {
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
        for occurrence in occurrences(on: day) {
            timed.append((occurrence.effectiveDate, .occurrence(occurrence)))
        }
        for event in appleEvents(on: day) {
            if event.isAllDay {
                untimed.append(.appleEvent(event))
            } else {
                timed.append((
                    max(event.start, day.start(in: .current)),
                    .appleEvent(event)
                ))
            }
        }
        return timed.sorted { $0.0 < $1.0 }.map(\.1) + untimed
    }
}
