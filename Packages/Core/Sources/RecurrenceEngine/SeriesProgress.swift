import Foundation
import Domain

/// How far a series has come. A series can span several schedule versions.
public struct SeriesProgress: Equatable, Sendable {
    public let seriesID: UUID
    /// Total for the whole series. Nil means unlimited.
    public let occurrenceLimit: Int?
    /// Includes occurrences completed ahead of time or on a paused day.
    public let completed: Int
    public let skipped: Int
    /// Before today, and neither completed nor skipped.
    public let missed: Int
    /// Before today, and left out because of a pause.
    public let paused: Int

    /// What is left of the limit: everything except the four above. Nil means unlimited. An end date, a stop or a pause
    /// can prevent some of these from ever taking place.
    public var remaining: Int? {
        occurrenceLimit.map { max(0, $0 - completed - skipped - missed - paused) }
    }
}

/// What a change would do, to show before the user confirms it. Nothing is changed by looking at it.
public struct RecurrenceChangePreview: Equatable, Sendable {
    public struct State: Equatable, Sendable {
        /// Nil for a task, which has no streak.
        public let streak: Int?
        /// One for each series, oldest first.
        public let series: [SeriesProgress]
        /// All occurrences that take place today.
        public let today: [RecurrenceOccurrence]
    }

    public let before: State
    public let after: State
    /// The first day of the new schedule, or the first without occurrences after a stop. Nil if the schedule is the same.
    public let newScheduleBegins: LocalDay?

    public var changesStreak: Bool { before.streak != after.streak }
}

public extension RecurrenceEngine {
    /// Progress of each series, oldest first.
    func seriesProgress(for routine: Routine, asOf date: Date) throws -> [SeriesProgress] {
        try progress(Subject(routine), today: localDay(date))
    }

    func seriesProgress(for task: TaskItem, asOf date: Date) throws -> [SeriesProgress] {
        try progress(Subject(task), today: localDay(date))
    }

    /// Compares a routine with a changed copy of it. To confirm the change, save the copy.
    func preview(from current: Routine, to proposed: Routine, asOf date: Date) throws -> RecurrenceChangePreview {
        func state(_ routine: Routine) throws -> RecurrenceChangePreview.State {
            try self.state(Subject(routine), streak: currentStreak(for: routine, asOf: date), today: localDay(date))
        }
        return try RecurrenceChangePreview(
            before: state(current), after: state(proposed), newScheduleBegins: Self.newVersionDay(current, proposed)
        )
    }

    func preview(from current: TaskItem, to proposed: TaskItem, asOf date: Date) throws -> RecurrenceChangePreview {
        try RecurrenceChangePreview(
            before: state(Subject(current), streak: nil, today: localDay(date)),
            after: state(Subject(proposed), streak: nil, today: localDay(date)),
            newScheduleBegins: Self.newVersionDay(current, proposed)
        )
    }
}

private extension RecurrenceEngine {
    static func newVersionDay(_ current: some RepeatingItem, _ proposed: some RepeatingItem) -> LocalDay? {
        guard let last = proposed.schedule?.versions.last, last != current.schedule?.versions.last else { return nil }
        return last.effectiveFrom
    }

    func state(_ subject: Subject?, streak: Int?, today: LocalDay) throws -> RecurrenceChangePreview.State {
        try RecurrenceChangePreview.State(
            streak: streak,
            series: progress(subject, today: today),
            today: subject.map { try resolve($0, timeline(for: $0), days: today...today) } ?? []
        )
    }

    func progress(_ subject: Subject?, today: LocalDay) throws -> [SeriesProgress] {
        guard let subject else { return [] }
        let timeline = try timeline(for: subject)
        var records: [LocalDay: RecurrenceException] = [:]
        for record in subject.records { records[record.originalDay] = record }

        // Older completions name no occurrence, so ask the engine which ones they stand for.
        var completed = Set(records.values.filter(\.isCompleted).map(\.originalDay))
        if !subject.completionHistory.isEmpty {
            let last = subject.completionHistory.map(localDay).reduce(today, max)
            let first = min(last, earliestDay(of: subject, timeline, before: today))
            completed.formUnion(try resolve(subject, timeline, days: first...last).filter(\.isCompleted).map(\.id.originalDay))
        }

        return try subject.schedule.series.map { series in
            var counts = (completed: 0, skipped: 0, missed: 0, paused: 0)
            for segment in timeline.segments where series.versionIDs.contains(where: { $0 == segment.versionID }) {
                for day in try timeline.days(of: segment, before: today, records: records) {
                    let effectiveDay = records[day]?.overrideStart?.day ?? day
                    if completed.contains(day) {
                        counts.completed += 1
                    } else if records[day]?.kind == .skipped {
                        counts.skipped += 1
                    } else if effectiveDay < today {
                        if timeline.isPaused(effectiveDay) { counts.paused += 1 } else { counts.missed += 1 }
                    }
                }
            }
            return SeriesProgress(
                seriesID: series.id, occurrenceLimit: series.occurrenceLimit,
                completed: counts.completed, skipped: counts.skipped, missed: counts.missed, paused: counts.paused
            )
        }
    }
}

private extension Timeline {
    /// Original days of a version's occurrences: all before `today`, and later ones that have a record.
    func days(of segment: Segment, before today: LocalDay, records: [LocalDay: RecurrenceException]) throws -> Set<LocalDay> {
        guard let plan = segment.plan else { return [] }
        guard plan.rule.frequency != .custom else {
            return Set(records.values.filter { $0.isCompleted && $0.scheduleVersionID == segment.versionID }.map(\.originalDay))
        }
        var days = Set(try records.values.filter {
            try producer(of: $0)?.versionID == segment.versionID && produces($0.originalDay, segment)
        }.map(\.originalDay))
        let sequence = try sequence(for: segment, plan)
        guard var index = sequence.firstIndex(onOrAfter: segment.effectiveFrom) else { return days }
        while let day = sequence.day(at: index), day < today, day <= segment.lastDay, isBeforeEnd(day, of: plan) {
            if records[day] == nil { days.insert(day) }
            index += 1
        }
        return days
    }
}
