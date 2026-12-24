import Foundation
import Domain

/// Permanent identity of an occurrence. Unaffected by moving it, completing it or changing time zone.
public struct OccurrenceID: Hashable, Sendable {
    public let ownerID: UUID?
    public let originalDay: LocalDay

    public init(ownerID: UUID?, originalDay: LocalDay) {
        self.ownerID = ownerID
        self.originalDay = originalDay
    }
}

/// A single generated occurrence of a recurring task or routine.
public struct RecurrenceOccurrence: Identifiable, Equatable, Hashable, Sendable {
    public let id: OccurrenceID
    /// When the rule placed the occurrence, in the engine's time zone.
    public let originalDate: Date
    /// When it takes place after any move, in the engine's time zone.
    public let effectiveDate: Date
    public let isRescheduled: Bool
    public let isCompleted: Bool

    public init(
        id: OccurrenceID,
        originalDate: Date,
        effectiveDate: Date,
        isRescheduled: Bool = false,
        isCompleted: Bool = false
    ) {
        self.id = id
        self.originalDate = originalDate
        self.effectiveDate = effectiveDate
        self.isRescheduled = isRescheduled
        self.isCompleted = isCompleted
    }
}

/// Expands recurrence rules. Rules work on local calendar days and wall-clock times; `calendar.timeZone` turns them
/// into instants, so a 9:00 occurrence stays at 9:00 across clock changes and travel.
public struct RecurrenceEngine: Sendable {
    /// Only the time zone is used. Rules always follow the Gregorian calendar.
    public let calendar: Calendar
    /// First weekday used to align calendar weeks for `selectedWeekdays` intervals. Defaults to Monday.
    public let firstWeekday: Weekday

    public static let defaultMaximumOccurrences = 10_000

    public init(calendar: Calendar = .autoupdatingCurrent, firstWeekday: Weekday = .monday) {
        self.calendar = calendar
        self.firstWeekday = firstWeekday
    }

    // MARK: - Expansion

    /// Returns every occurrence whose effective date is within `range`, including both ends, in date order.
    ///
    /// - An occurrence moved onto a day that already has one does not replace it; both are returned.
    /// - Skipped occurrences are omitted but still count toward `rule.occurrenceLimit`, as `COUNT` does in RFC 5545.
    /// - `completionHistory` holds completions without identity. Each one completes a single occurrence on its day,
    ///   preferring an unmoved one.
    /// - Throws `recurrenceExpansionLimitExceeded` rather than returning part of the answer.
    public func occurrences(
        for rule: RecurrenceRule,
        start: LocalDateTime,
        within range: DateInterval,
        ownerID: UUID? = nil,
        exceptions: [RecurrenceException] = [],
        completionHistory: [Date] = [],
        maximumOccurrences: Int = defaultMaximumOccurrences
    ) throws -> [RecurrenceOccurrence] {
        // One extra day on each side covers times that a clock change pushes across midnight.
        let firstDay = localDay(range.start).adding(days: -1)
        let lastDay = localDay(range.end).adding(days: 1)
        return try resolve(
            rule: rule,
            start: start,
            days: firstDay...lastDay,
            ownerID: ownerID,
            exceptions: exceptions,
            completionHistory: completionHistory,
            maximumOccurrences: maximumOccurrences,
            isIncluded: range.contains
        )
    }

    /// Convenience for a start given as an instant, read as wall-clock time in the engine's time zone.
    public func occurrences(
        for rule: RecurrenceRule,
        startDate: Date,
        within range: DateInterval,
        exceptions: [RecurrenceException] = [],
        completionHistory: [Date] = [],
        maximumOccurrences: Int = defaultMaximumOccurrences
    ) throws -> [RecurrenceOccurrence] {
        try occurrences(
            for: rule,
            start: LocalDateTime(startDate, in: calendar.timeZone),
            within: range,
            exceptions: exceptions,
            completionHistory: completionHistory,
            maximumOccurrences: maximumOccurrences
        )
    }

    /// Occurrences of a routine. Paused and deleted routines have none.
    public func occurrences(for routine: Routine, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        guard routine.isActive && routine.deletedAt == nil else { return [] }
        return try occurrences(
            for: routine.recurrenceRule,
            start: routine.start,
            within: range,
            ownerID: routine.id,
            exceptions: routine.exceptions,
            completionHistory: routine.completionHistory
        )
    }

    /// Occurrences of a recurring task. Non-recurring, archived and deleted tasks have none.
    public func occurrences(for task: TaskItem, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        guard let rule = task.recurrenceRule, !task.isArchived, task.deletedAt == nil else { return [] }
        guard let start = task.recurrenceStart else { throw DomainError.missingRecurrenceStart(taskID: task.id) }
        return try occurrences(
            for: rule, start: start, within: range, ownerID: task.id, exceptions: task.exceptions
        )
    }

    // MARK: - Streaks

    /// Counts consecutive completed occurrences, ending today.
    /// A missed day ends the streak. Skipped occurrences are ignored, and today's stay pending until the day ends.
    public func currentStreak(for routine: Routine, asOf referenceDate: Date) throws -> Int {
        guard routine.isActive && routine.deletedAt == nil else { return 0 }
        let today = localDay(referenceDate)
        // An occurrence may have been moved to before the routine's first day.
        let earliest = routine.exceptions.compactMap(\.overrideStart?.day).reduce(routine.start.day, min)

        var streak = 0
        var lastDay = today
        // Walk back a year at a time so that old routines cost no more than their streak.
        while lastDay >= earliest {
            let firstDay = max(earliest, lastDay.adding(days: -365))
            let occurrences = try resolve(
                rule: routine.recurrenceRule,
                start: routine.start,
                days: firstDay...lastDay,
                ownerID: routine.id,
                exceptions: routine.exceptions,
                completionHistory: routine.completionHistory,
                maximumOccurrences: .max,
                isIncluded: { _ in true }
            )
            for occurrence in occurrences.reversed() {
                if occurrence.isCompleted {
                    streak += 1
                } else if localDay(occurrence.effectiveDate) < today {
                    return streak
                }
            }
            guard firstDay > earliest else { break }
            lastDay = firstDay.adding(days: -1)
        }
        return streak
    }

    // MARK: - Implementation

    private struct Candidate {
        let originalDay: LocalDay
        let effective: LocalDateTime
        let isRescheduled: Bool
        let isCompleted: Bool
    }

    /// Resolves whole local days, so completions without identity match the same occurrence whatever the window.
    private func resolve(
        rule: RecurrenceRule,
        start: LocalDateTime,
        days: ClosedRange<LocalDay>,
        ownerID: UUID?,
        exceptions: [RecurrenceException],
        completionHistory: [Date],
        maximumOccurrences: Int,
        isIncluded: (Date) -> Bool
    ) throws -> [RecurrenceOccurrence] {
        let timeZone = calendar.timeZone
        let sequence = try OccurrenceSequence(rule: rule, start: start.day, firstWeekday: firstWeekday)

        func isBeforeRuleEnd(_ day: LocalDay) -> Bool {
            switch rule.end {
            case .onDay(let lastDay): return day <= lastDay
            case .legacyInstant(let instant): return start.on(day).date(in: timeZone) <= instant
            case nil: return true
            }
        }

        var exceptionByDay: [LocalDay: RecurrenceException] = [:]
        for exception in exceptions { exceptionByDay[exception.originalDay] = exception }

        var includedCount = 0
        var candidates: [Candidate] = []
        func append(_ candidate: Candidate) throws {
            if isIncluded(candidate.effective.date(in: timeZone)) {
                includedCount += 1
                if includedCount > maximumOccurrences {
                    throw DomainError.recurrenceExpansionLimitExceeded(limit: maximumOccurrences)
                }
            }
            candidates.append(candidate)
        }

        // Occurrences that stay where the rule put them.
        if var index = sequence.firstIndex(onOrAfter: days.lowerBound) {
            while let day = sequence.day(at: index), day <= days.upperBound, isBeforeRuleEnd(day) {
                index += 1
                let exception = exceptionByDay[day]
                if exception?.kind == .skipped { continue }
                if exception?.kind == .rescheduled, exception?.overrideStart != nil { continue }
                try append(Candidate(
                    originalDay: day,
                    effective: start.on(day),
                    isRescheduled: false,
                    isCompleted: exception?.isCompleted ?? false
                ))
            }
        }

        // Occurrences moved into these days, wherever they came from.
        for exception in exceptionByDay.values where exception.kind == .rescheduled {
            guard let override = exception.overrideStart, days.contains(override.day),
                  sequence.contains(exception.originalDay), isBeforeRuleEnd(exception.originalDay) else { continue }
            try append(Candidate(
                originalDay: exception.originalDay,
                effective: override,
                isRescheduled: true,
                isCompleted: exception.isCompleted
            ))
        }

        var unmatchedCompletions: [LocalDay: Int] = [:]
        for date in completionHistory { unmatchedCompletions[localDay(date), default: 0] += 1 }

        // Unmoved first, so that completions without identity go to them first; then a fixed order.
        candidates.sort { ($0.isRescheduled ? 1 : 0, $0.originalDay) < ($1.isRescheduled ? 1 : 0, $1.originalDay) }

        var results: [RecurrenceOccurrence] = []
        for candidate in candidates {
            var isCompleted = candidate.isCompleted
            if let remaining = unmatchedCompletions[candidate.effective.day], remaining > 0 {
                unmatchedCompletions[candidate.effective.day] = remaining - 1
                isCompleted = true
            }
            let effectiveDate = candidate.effective.date(in: timeZone)
            guard isIncluded(effectiveDate) else { continue }
            results.append(RecurrenceOccurrence(
                id: OccurrenceID(ownerID: ownerID, originalDay: candidate.originalDay),
                originalDate: start.on(candidate.originalDay).date(in: timeZone),
                effectiveDate: effectiveDate,
                isRescheduled: candidate.isRescheduled,
                isCompleted: isCompleted
            ))
        }
        return results.sorted { ($0.effectiveDate, $0.id.originalDay) < ($1.effectiveDate, $1.id.originalDay) }
    }

    private func localDay(_ date: Date) -> LocalDay {
        LocalDay(containing: date, in: calendar.timeZone)
    }
}
