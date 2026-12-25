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
    /// It was completed on a paused day, so it does not count toward a streak. Open ones are left out on such days.
    public let isPaused: Bool
    /// The schedule version that produced it. Nil when expanding a bare rule.
    public let scheduleVersionID: UUID?

    public init(
        id: OccurrenceID,
        originalDate: Date,
        effectiveDate: Date,
        isRescheduled: Bool = false,
        isCompleted: Bool = false,
        isPaused: Bool = false,
        scheduleVersionID: UUID? = nil
    ) {
        self.id = id
        self.originalDate = originalDate
        self.effectiveDate = effectiveDate
        self.isRescheduled = isRescheduled
        self.isCompleted = isCompleted
        self.isPaused = isPaused
        self.scheduleVersionID = scheduleVersionID
    }
}

/// Expands recurrence rules. Rules work on local calendar days and wall-clock times; `calendar.timeZone` turns them
/// into instants, so a 9:00 occurrence stays at 9:00 across clock changes and travel.
///
/// A routine or task can have several schedule versions. Each day belongs to the version in effect on it, except that an
/// occurrence completed under an earlier version is never dropped.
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
        try resolve(
            timeline: Timeline(plan: RecurrencePlan(start: start, rule: rule), firstWeekday: firstWeekday, timeZone: calendar.timeZone),
            ownerID: ownerID,
            exceptions: exceptions,
            completionHistory: completionHistory,
            within: range,
            maximumOccurrences: maximumOccurrences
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

    /// Occurrences of a routine, each from the schedule version it belongs to. Deleted routines have none.
    public func occurrences(for routine: Routine, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        try occurrences(Subject(routine), within: range)
    }

    /// Occurrences of a recurring task. Non-recurring, archived and deleted tasks have none.
    public func occurrences(for task: TaskItem, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        try occurrences(Subject(task), within: range)
    }

    // MARK: - Streaks

    /// Counts consecutive completed occurrences, ending today, across schedule changes.
    /// A missed day ends the streak. Skipped occurrences and paused days are ignored, even if something was completed on
    /// a paused day, and today's occurrences stay pending until the day ends. Stopping keeps the streak reached.
    public func currentStreak(for routine: Routine, asOf referenceDate: Date) throws -> Int {
        guard let subject = Subject(routine) else { return 0 }
        let today = localDay(referenceDate)
        let timeline = try timeline(for: subject)
        let earliest = earliestDay(of: subject, timeline, before: today)
        var streak = 0
        var lastDay = today
        // Walk back a year at a time so that old routines cost no more than their streak.
        while lastDay >= earliest {
            let firstDay = max(earliest, lastDay.adding(days: -365))
            for occurrence in try resolve(subject, timeline, days: firstDay...lastDay).reversed() where !occurrence.isPaused {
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

    /// What the engine needs to know about a routine or a repeating task.
    struct Subject {
        let id: UUID
        let schedule: RecurrenceSchedule
        let records: [RecurrenceException]
        let completionHistory: [Date]

        init?(_ routine: Routine) {
            guard routine.deletedAt == nil else { return nil }
            id = routine.id
            schedule = routine.versionedSchedule
            records = routine.exceptions
            completionHistory = routine.completionHistory
        }

        init?(_ task: TaskItem) throws {
            guard task.recurrenceRule != nil, !task.isArchived, task.deletedAt == nil else { return nil }
            guard let schedule = task.schedule else { throw DomainError.missingRecurrenceStart(taskID: task.id) }
            id = task.id
            self.schedule = schedule
            records = task.exceptions
            completionHistory = []
        }
    }

    func timeline(for subject: Subject) throws -> Timeline {
        try Timeline(
            subject.schedule, records: subject.records, firstWeekday: firstWeekday, timeZone: calendar.timeZone
        )
    }

    /// The first day that can have an occurrence.
    func earliestDay(of subject: Subject, _ timeline: Timeline, before today: LocalDay) -> LocalDay {
        // An occurrence may have been moved to before the first day.
        let first = subject.records.compactMap(\.overrideStart?.day).reduce(subject.schedule.versions[0].effectiveFrom, min)
        // Nothing is known about days under an unsupported custom rule, so begin after them.
        return timeline.lastUnsupportedDay(before: today).map { max(first, $0.adding(days: 1)) } ?? first
    }

    func occurrences(_ subject: Subject?, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        guard let subject else { return [] }
        return try resolve(
            timeline: timeline(for: subject), ownerID: subject.id, exceptions: subject.records,
            completionHistory: subject.completionHistory, within: range
        )
    }

    /// Everything on these days.
    func resolve(_ subject: Subject, _ timeline: Timeline, days: ClosedRange<LocalDay>) throws -> [RecurrenceOccurrence] {
        try resolve(
            timeline: timeline, days: days, ownerID: subject.id, exceptions: subject.records,
            completionHistory: subject.completionHistory, maximumOccurrences: .max, isIncluded: { _ in true }
        )
    }

    private struct Candidate {
        let originalDay: LocalDay
        /// Where the rule put it.
        let original: LocalDateTime
        let effective: LocalDateTime
        let isRescheduled: Bool
        let isCompleted: Bool
        let versionID: UUID?
    }

    private func resolve(
        timeline: Timeline,
        ownerID: UUID?,
        exceptions: [RecurrenceException],
        completionHistory: [Date],
        within range: DateInterval,
        maximumOccurrences: Int = defaultMaximumOccurrences
    ) throws -> [RecurrenceOccurrence] {
        // One extra day on each side covers times that a clock change pushes across midnight.
        let firstDay = localDay(range.start).adding(days: -1)
        let lastDay = localDay(range.end).adding(days: 1)
        return try resolve(
            timeline: timeline, days: firstDay...lastDay, ownerID: ownerID, exceptions: exceptions,
            completionHistory: completionHistory, maximumOccurrences: maximumOccurrences, isIncluded: range.contains
        )
    }

    /// Resolves whole local days, so completions without identity match the same occurrence whatever the window.
    private func resolve(
        timeline: Timeline,
        days: ClosedRange<LocalDay>,
        ownerID: UUID?,
        exceptions: [RecurrenceException],
        completionHistory: [Date],
        maximumOccurrences: Int,
        isIncluded: (Date) -> Bool
    ) throws -> [RecurrenceOccurrence] {
        let timeZone = calendar.timeZone
        var recordByDay: [LocalDay: RecurrenceException] = [:]
        for exception in exceptions { recordByDay[exception.originalDay] = exception }
        var unmatchedCompletions: [LocalDay: Int] = [:]
        for date in completionHistory { unmatchedCompletions[localDay(date), default: 0] += 1 }

        var includedCount = 0
        var candidates: [Candidate] = []
        func append(_ candidate: Candidate) throws {
            // Nothing is expected on a paused day, and it must not use up the limit.
            let day = candidate.effective.day
            if !candidate.isCompleted, unmatchedCompletions[day] == nil, timeline.isPaused(day) { return }
            if isIncluded(candidate.effective.date(in: timeZone)) {
                includedCount += 1
                if includedCount > maximumOccurrences {
                    throw DomainError.recurrenceExpansionLimitExceeded(limit: maximumOccurrences)
                }
            }
            candidates.append(candidate)
        }

        // Occurrences that stay where the rule in effect puts them.
        for segment in timeline.segments {
            let first = max(days.lowerBound, segment.effectiveFrom)
            guard let plan = segment.plan, first <= days.upperBound, first <= segment.lastDay else { continue }
            let sequence = try timeline.sequence(for: segment, plan)
            guard var index = sequence.firstIndex(onOrAfter: first) else { continue }
            while let day = sequence.day(at: index), day <= days.upperBound, day <= segment.lastDay,
                  timeline.isBeforeEnd(day, of: plan) {
                index += 1
                let record = recordByDay[day]
                if let record {
                    if record.kind == .skipped { continue }
                    if record.kind == .rescheduled, record.overrideStart != nil { continue }
                    // Completed under an earlier version; added below.
                    if try timeline.producer(of: record)?.versionID != segment.versionID { continue }
                }
                let time = plan.start.on(day)
                try append(Candidate(
                    originalDay: day, original: time, effective: time, isRescheduled: false,
                    isCompleted: record?.isCompleted ?? false, versionID: segment.versionID
                ))
            }
        }
        // Occurrences moved into these days, wherever they came from, and those completed under a version that no longer
        // applies to their day.
        for record in recordByDay.values where record.kind != .skipped {
            let override = record.kind == .rescheduled ? record.overrideStart : nil
            guard days.contains(override?.day ?? record.originalDay),
                  let segment = try timeline.producer(of: record), let plan = segment.plan,
                  override != nil || segment.versionID != timeline.segment(on: record.originalDay)?.versionID,
                  try timeline.produces(record.originalDay, segment) else { continue }
            let original = plan.start.on(record.originalDay)
            try append(Candidate(
                originalDay: record.originalDay, original: original, effective: override ?? original,
                isRescheduled: override != nil, isCompleted: record.isCompleted, versionID: segment.versionID
            ))
        }

        // Unmoved first, so that completions without identity go to them first; then a fixed order.
        candidates.sort { ($0.isRescheduled ? 1 : 0, $0.originalDay) < ($1.isRescheduled ? 1 : 0, $1.originalDay) }

        var results: [RecurrenceOccurrence] = []
        for candidate in candidates {
            var isCompleted = candidate.isCompleted
            if let remaining = unmatchedCompletions[candidate.effective.day], remaining > 0 {
                unmatchedCompletions[candidate.effective.day] = remaining - 1
                isCompleted = true
            }
            let isPaused = timeline.isPaused(candidate.effective.day)
            if isPaused, !isCompleted { continue }
            let effectiveDate = candidate.effective.date(in: timeZone)
            guard isIncluded(effectiveDate) else { continue }
            results.append(RecurrenceOccurrence(
                id: OccurrenceID(ownerID: ownerID, originalDay: candidate.originalDay),
                originalDate: candidate.original.date(in: timeZone),
                effectiveDate: effectiveDate,
                isRescheduled: candidate.isRescheduled,
                isCompleted: isCompleted,
                isPaused: isPaused,
                scheduleVersionID: candidate.versionID
            ))
        }
        return results.sorted { ($0.effectiveDate, $0.id.originalDay) < ($1.effectiveDate, $1.id.originalDay) }
    }

    func localDay(_ date: Date) -> LocalDay {
        LocalDay(containing: date, in: calendar.timeZone)
    }
}
