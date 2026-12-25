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
    /// `ActivityLogEntry.entityType` for this kind of item.
    static var entityType: String { get }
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

    /// When `changeSchedule` with the same arguments would begin, and why. Show it before the user confirms.
    /// Does not check the day: a day before today is refused by the change itself.
    func scheduleChangeStart(effectiveFrom: LocalDay? = nil, today: LocalDay) -> ScheduleChangeStart? {
        schedule?.changeStart(requested: effectiveFrom, today: today, records: exceptions)
    }

    /// Uses another rule from `effectiveFrom` on, by default from today. Earlier days keep the schedule they had.
    ///
    /// - If something was already completed today, today keeps the old schedule and the new one begins tomorrow.
    ///   `scheduleChangeStart` tells which, and `RecurrenceEngine.preview` what changes.
    /// - The series continues, and with it the count toward its occurrence limit. The new rule's limit must be nil, which
    ///   keeps the present one, or the same.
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
        try change(to: rule, start: start, effectiveFrom: effectiveFrom, today: today,
                   replacingUpcoming: replacingUpcoming, startsNewSeries: false, at: date)
    }

    /// Like `changeSchedule`, but **counting starts again at zero**, and the rule's own `occurrenceLimit` applies, or none.
    /// Everything done in the earlier series is kept, and so is the streak. What was left of its limit is given up.
    /// Use it only if the user asked to start over.
    mutating func startNewSeries(
        with rule: RecurrenceRule,
        start: LocalDateTime,
        effectiveFrom: LocalDay? = nil,
        today: LocalDay,
        replacingUpcoming: Bool = false,
        at date: Date
    ) throws {
        try change(to: rule, start: start, effectiveFrom: effectiveFrom, today: today,
                   replacingUpcoming: replacingUpcoming, startsNewSeries: true, at: date)
    }

    private mutating func change(
        to rule: RecurrenceRule, start: LocalDateTime, effectiveFrom: LocalDay?, today: LocalDay,
        replacingUpcoming: Bool, startsNewSeries: Bool, at date: Date
    ) throws {
        try updateRecurrence(at: date) { state in
            try state.schedule.change(
                to: RecurrencePlan(start: start, rule: rule),
                effectiveFrom: effectiveFrom ?? today,
                today: today,
                replacingUpcoming: replacingUpcoming,
                startsNewSeries: startsNewSeries,
                records: &state.records,
                undatedCompletions: state.undatedCompletions
            )
        }
    }

    /// Ends the series: `firstDay` is the first day without occurrences, by default today. Everything before it, and
    /// everything completed, is kept. Planned schedule changes from that day on are dropped. An occurrence that was
    /// moved from before `firstDay` to after it stays open. `changeSchedule` continues the series.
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
    /// Overlapping pauses are refused. A pause that began before today throws `pauseInPast`; see `confirmPastPause`.
    mutating func pause(from firstDay: LocalDay, through lastDay: LocalDay? = nil, today: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { try $0.schedule.pause(from: firstDay, through: lastDay, today: today, isConfirmed: false) }
    }

    /// Ends the pause that covers `day`, which becomes the first active day. The days before it stay paused.
    /// A day before today throws `pauseInPast`; see `confirmPastResume`.
    mutating func resume(on day: LocalDay, today: LocalDay, at date: Date) throws {
        try updateRecurrence(at: date) { try $0.schedule.resume(on: day, today: today, isConfirmed: false) }
    }

    /// Records a pause that began before today. Call it only after the user has seen the effect on the streak, from
    /// `RecurrenceEngine.preview`, and agreed.
    ///
    /// No occurrence record is changed: what was completed stays completed, under the same schedule version. Only days
    /// that count as missed or as part of a streak can change.
    ///
    /// - Returns: The entry for the activity history. Save it together with the item.
    mutating func confirmPastPause(
        from firstDay: LocalDay, through lastDay: LocalDay? = nil, today: LocalDay, at date: Date
    ) throws -> ActivityLogEntry {
        guard firstDay < today else { throw DomainError.notInPast(day: firstDay, today: today) }
        try updateRecurrence(at: date) {
            try $0.schedule.pause(from: firstDay, through: lastDay, today: today, isConfirmed: true)
        }
        return pastChange(
            "pausedInPast", "Paused from \(firstDay) \(Self.ending(lastDay)), recorded on \(today).", at: date
        )
    }

    /// Ends a pause on a day before today, or removes it if that is its first day. The days from `day` on count again, and
    /// may be missed. Otherwise like `confirmPastPause`.
    mutating func confirmPastResume(on day: LocalDay, today: LocalDay, at date: Date) throws -> ActivityLogEntry {
        guard day < today else { throw DomainError.notInPast(day: day, today: today) }
        var pause: PausePeriod?
        try updateRecurrence(at: date) { pause = try $0.schedule.resume(on: day, today: today, isConfirmed: true) }
        let before = pause.map { "from \($0.firstDay) \(Self.ending($0.lastDay))" } ?? ""
        return pastChange("resumedInPast", "Resumed on \(day), recorded on \(today). The pause was \(before).", at: date)
    }

    private static func ending(_ day: LocalDay?) -> String { day.map { "through \($0)" } ?? "with no end" }

    private func pastChange(_ action: String, _ summary: String, at date: Date) -> ActivityLogEntry {
        ActivityLogEntry(entityType: Self.entityType, entityID: id, action: action, summary: summary, timestamp: date)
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
