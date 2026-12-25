import Foundation
import Domain

/// Warning describing an overlap with an existing calendar event or scheduled work block.
public struct ScheduleConflict: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case calendarEvent
        case workBlock
    }

    public let kind: Kind
    public let sourceID: UUID
    public let title: String
    public let interval: DateInterval

    public init(kind: Kind, sourceID: UUID, title: String, interval: DateInterval) {
        self.kind = kind
        self.sourceID = sourceID
        self.title = title
        self.interval = interval
    }
}

/// A non-destructive scheduling suggestion that requires explicit user approval before committing.
public struct SuggestedSlot: Equatable, Sendable {
    public let interval: DateInterval
    public let taskID: UUID?
    public let conflicts: [ScheduleConflict]

    public var hasConflicts: Bool { !conflicts.isEmpty }

    public init(interval: DateInterval, taskID: UUID? = nil, conflicts: [ScheduleConflict] = []) {
        self.interval = interval
        self.taskID = taskID
        self.conflicts = conflicts
    }
}

/// Pure, testable scheduling engine respecting weekday working hours, time zones, and DST transitions.
/// All-day events take up their own local days in `calendar.timeZone`.
///
/// Events and work blocks can be edited into an invalid state. Anything that reads them throws for such a value, so that
/// it is neither ignored nor able to stop the app.
public struct SchedulingEngine: Sendable {
    public let calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    /// Computes working-hour windows across `range` using the provided `WorkingHoursRule` list.
    public func workingWindows(
        within range: DateInterval,
        rules: [WorkingHoursRule]
    ) -> [DateInterval] {
        var ruleByWeekday: [Weekday: WorkingHoursRule] = [:]
        for rule in rules {
            ruleByWeekday[rule.weekday] = rule
        }

        var windows: [DateInterval] = []
        var dayStart = calendar.startOfDay(for: range.start)

        while dayStart < range.end {
            let wdRaw = calendar.component(.weekday, from: dayStart)
            if let wd = Weekday(rawValue: wdRaw),
               let rule = ruleByWeekday[wd],
               rule.isWorkingDay {
                if let windowStart = dateByAddingMinutes(rule.startMinutes, toStartOfDay: dayStart),
                   let windowEnd = dateByAddingMinutes(rule.endMinutes, toStartOfDay: dayStart),
                   windowEnd > windowStart {
                    let window = DateInterval(start: windowStart, end: windowEnd)
                    if let clipped = window.intersection(with: range), clipped.duration > 0 {
                        windows.append(clipped)
                    }
                }
            }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            // Where a clock change skips midnight, adding a day alone would drift off the start of later days.
            dayStart = calendar.startOfDay(for: nextDay)
        }

        return windows
    }

    /// Returns merged busy intervals from visible busy calendar events and non-deleted work blocks.
    public func busyIntervals(
        within range: DateInterval,
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock]
    ) throws -> [DateInterval] {
        var raw: [DateInterval] = []

        for event in events where event.isBusy && event.syncState != .deletedRemotely {
            let interval = try event.interval(in: calendar.timeZone)
            if let clipped = interval.intersection(with: range), clipped.duration > 0 {
                raw.append(clipped)
            }
        }

        for block in workBlocks where block.deletedAt == nil {
            let interval = try block.interval()
            if let clipped = interval.intersection(with: range), clipped.duration > 0 {
                raw.append(clipped)
            }
        }

        return mergeIntervals(raw)
    }

    /// Calculates available free slots within working hours, excluding busy intervals.
    public func availableSlots(
        within range: DateInterval,
        workingHours: [WorkingHoursRule],
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock],
        minimumDuration: TimeInterval = 0
    ) throws -> [DateInterval] {
        let windows = workingWindows(within: range, rules: workingHours)
        let busy = try busyIntervals(within: range, events: events, workBlocks: workBlocks)

        var free: [DateInterval] = []
        for window in windows {
            var cursor = window.start
            for block in busy {
                guard block.end > cursor else { continue }
                if block.start >= window.end { break }
                if block.start > cursor {
                    let gap = DateInterval(start: cursor, end: min(block.start, window.end))
                    if gap.duration >= minimumDuration {
                        free.append(gap)
                    }
                }
                cursor = max(cursor, block.end)
                if cursor >= window.end { break }
            }
            if cursor < window.end {
                let tail = DateInterval(start: cursor, end: window.end)
                if tail.duration >= minimumDuration {
                    free.append(tail)
                }
            }
        }
        return free
    }

    /// Suggests up to `maxSuggestions` slots that fit `duration` without silently committing any schedule.
    public func suggestSlots(
        forTaskID taskID: UUID? = nil,
        duration: TimeInterval,
        within range: DateInterval,
        workingHours: [WorkingHoursRule],
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock],
        maxSuggestions: Int = 5
    ) throws -> [SuggestedSlot] {
        guard duration > 0 else {
            throw DomainError.invalidDuration(duration)
        }
        guard maxSuggestions > 0 else { return [] }

        let free = try availableSlots(
            within: range,
            workingHours: workingHours,
            events: events,
            workBlocks: workBlocks,
            minimumDuration: duration
        )

        var suggestions: [SuggestedSlot] = []
        for slot in free {
            var cursor = slot.start
            while cursor.addingTimeInterval(duration) <= slot.end && suggestions.count < maxSuggestions {
                let candidate = DateInterval(start: cursor, duration: duration)
                // Too short to represent at this date, so the loop would never move on.
                guard candidate.end > cursor else { throw DomainError.invalidDuration(duration) }
                suggestions.append(SuggestedSlot(interval: candidate, taskID: taskID, conflicts: []))
                cursor = candidate.end
            }
            if suggestions.count >= maxSuggestions { break }
        }
        return suggestions
    }

    /// Checks a proposed interval for overlaps against existing calendar events and work blocks.
    public func conflicts(
        for proposed: DateInterval,
        events: [CalendarEventSnapshot],
        workBlocks: [ScheduledWorkBlock]
    ) throws -> [ScheduleConflict] {
        var found: [ScheduleConflict] = []

        for event in events where event.isBusy && event.syncState != .deletedRemotely {
            let interval = try event.interval(in: calendar.timeZone)
            if let overlap = proposed.intersection(with: interval), overlap.duration > 0 {
                found.append(ScheduleConflict(
                    kind: .calendarEvent,
                    sourceID: event.id,
                    title: event.title,
                    interval: overlap
                ))
            }
        }

        for block in workBlocks where block.deletedAt == nil {
            let interval = try block.interval()
            if let overlap = proposed.intersection(with: interval), overlap.duration > 0 {
                found.append(ScheduleConflict(
                    kind: .workBlock,
                    sourceID: block.id,
                    title: block.title,
                    interval: overlap
                ))
            }
        }

        return found
    }

    // MARK: - Helpers

    private func dateByAddingMinutes(_ minutes: Int, toStartOfDay dayStart: Date) -> Date? {
        if minutes == 1440 {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return nil }
            return calendar.startOfDay(for: nextDay)
        }
        let hour = minutes / 60
        let minute = minutes % 60
        var comps = calendar.dateComponents([.year, .month, .day], from: dayStart)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    private func mergeIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
        let sorted = intervals.sorted { $0.start < $1.start }
        var merged: [DateInterval] = []
        for interval in sorted {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return merged
    }
}
