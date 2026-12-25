import Foundation

/// The parts of a repeating item that must change together. Only this package can change them.
public struct RecurrenceState: Sendable {
    public internal(set) var schedule: RecurrenceSchedule
    public internal(set) var records: [RecurrenceException]
    let undatedCompletions: [Date]
}

/// Something that repeats: a routine or a repeating task.
///
/// Days are the occurrence's `originalDay`, which stays the same when it is moved. `today` is always passed in, because
/// it depends on where the user is. A failed operation changes nothing.
///
/// These operations cannot tell whether the rule produces the given day; `RecurrenceEngine.occurrences` can.
public protocol RepeatingItem {
    var id: UUID { get }
    /// Nil for a task that does not repeat.
    var schedule: RecurrenceSchedule? { get }
    /// What happened to single occurrences.
    var exceptions: [RecurrenceException] { get }
    /// Applies `change` and sets `updatedAt`, or leaves everything as it was if it throws.
    mutating func updateRecurrence(at date: Date, _ change: (inout RecurrenceState) throws -> Void) throws
}

// MARK: - One occurrence

public extension RepeatingItem {
    /// Completes only this occurrence. Completing it again keeps the first completion time.
    mutating func completeOccurrence(on day: LocalDay, at date: Date) throws {
        guard record(on: day)?.isCompleted != true else { return }
        try changeOccurrence(on: day, at: date) { records, owner, version in
            records.recordCompletion(ownerID: owner, originalDay: day, at: date, scheduleVersionID: version)
        }
    }

    /// Leaves this occurrence out on purpose. It neither adds to a streak nor breaks it.
    mutating func skipOccurrence(on day: LocalDay, at date: Date) throws {
        try changeOccurrence(on: day, at: date) { records, owner, version in
            records.recordSkip(ownerID: owner, originalDay: day, scheduleVersionID: version)
        }
    }

    /// Moves this occurrence. Moving it again replaces the earlier move.
    mutating func moveOccurrence(on day: LocalDay, to start: LocalDateTime, at date: Date) throws {
        try changeOccurrence(on: day, at: date) { records, owner, version in
            records.recordReschedule(ownerID: owner, originalDay: day, to: start, scheduleVersionID: version)
        }
    }

    /// Undoes the last action on this occurrence. A moved occurrence that was then completed or skipped stays moved;
    /// undoing once more returns it to its original day.
    mutating func undoOccurrence(on day: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { state in
            guard let index = state.records.lastIndex(where: { $0.originalDay == day }) else {
                throw DomainError.noOccurrenceRecord(originalDay: day)
            }
            let record = state.records[index]
            if record.overrideStart != nil, record.kind == .skipped || record.isCompleted {
                state.records[index].kind = .rescheduled
                state.records[index].completedAt = nil
            } else {
                // Older data can hold several records for one day. The last one counts, so none may resurface.
                state.records.removeAll { $0.originalDay == day }
            }
        }
    }

    private func record(on day: LocalDay) -> RecurrenceException? {
        exceptions.last { $0.originalDay == day }
    }

    /// A completed or skipped occurrence must be undone first, so that no action silently erases another.
    private mutating func changeOccurrence(
        on day: LocalDay, at date: Date, _ change: (inout [RecurrenceException], UUID, UUID?) -> Void
    ) throws {
        let record = record(on: day), owner = id
        if record?.isCompleted == true { throw DomainError.occurrenceAlreadyCompleted(originalDay: day) }
        if record?.kind == .skipped { throw DomainError.occurrenceSkipped(originalDay: day) }
        try updateRecurrence(at: date) { state in
            let version = state.schedule.version(on: day)
            guard record != nil || version?.plan != nil else { throw DomainError.noOccurrence(originalDay: day) }
            // The version that produces this occurrence now, which may differ from when it was moved.
            let own = record.flatMap { state.schedule.isMovedWithinOwnVersion($0) ? $0.scheduleVersionID : nil }
            change(&state.records, owner, own ?? version?.id)
        }
    }
}

// MARK: - The series

public extension RepeatingItem {
    func isPaused(on day: LocalDay) -> Bool { schedule?.isPaused(on: day) ?? false }

    /// Uses another rule from `effectiveFrom` on, by default from today. Earlier days keep the schedule they had.
    ///
    /// - A day before today is refused: it would rewrite what has already happened.
    /// - `start` must be on or after `effectiveFrom`. Days between the two have no occurrences.
    /// - An occurrence completed under the old schedule stays, even if its day is on or after `effectiveFrom`.
    /// - If another change is already planned for that day or later, this throws `conflictingScheduleChange` unless
    ///   `replacingUpcoming` is true. Only changes that have not begun can be replaced.
    mutating func changeSchedule(
        to rule: RecurrenceRule,
        start: LocalDateTime,
        effectiveFrom: LocalDay? = nil,
        today: LocalDay,
        replacingUpcoming: Bool = false,
        at date: Date
    ) throws {
        try updateRecurrence(at: date) { state in
            try state.schedule.change(
                to: RecurrencePlan(start: start, rule: rule),
                effectiveFrom: effectiveFrom ?? today,
                today: today,
                replacingUpcoming: replacingUpcoming,
                records: &state.records,
                undatedCompletions: state.undatedCompletions
            )
        }
    }

    /// Ends the series: `firstDay` is the first day without occurrences, by default today. Everything before it, and
    /// everything completed, is kept. Planned schedule changes from that day on are dropped. An occurrence that was
    /// moved from before `firstDay` to after it stays open. `changeSchedule` starts the series again.
    mutating func stopRepeating(from firstDay: LocalDay? = nil, today: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { state in
            try state.schedule.change(
                to: nil,
                effectiveFrom: firstDay ?? today,
                today: today,
                replacingUpcoming: true,
                records: &state.records,
                undatedCompletions: state.undatedCompletions
            )
        }
    }

    /// Pauses from `firstDay` through `lastDay`, both included, or until `resume` if there is no last day.
    /// Cannot begin before today: skip single days in the past instead. Overlapping pauses are refused.
    mutating func pause(from firstDay: LocalDay, through lastDay: LocalDay? = nil, today: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { try $0.schedule.pause(from: firstDay, through: lastDay, today: today) }
    }

    /// Ends the pause that covers `day`, which becomes the first active day. The days before it stay paused.
    mutating func resume(on day: LocalDay, today: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { try $0.schedule.resume(on: day, today: today) }
    }
}

// MARK: - Checks

extension RepeatingItem {
    /// Records that belong to another item, repeat a day, or name an unknown version.
    func validateRecords() throws {
        var days: Set<LocalDay> = []
        let versions = schedule.map { Set($0.versions.map(\.id)) }
        for record in exceptions {
            if record.ownerID != id { throw DomainError.foreignOccurrenceRecord(ownerID: record.ownerID) }
            if !days.insert(record.originalDay).inserted {
                throw DomainError.duplicateOccurrenceRecord(originalDay: record.originalDay)
            }
            if let version = record.scheduleVersionID, let versions, !versions.contains(version) {
                throw DomainError.unknownScheduleVersion(version)
            }
        }
    }
}
