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

/// These refuse to change the past with `occurrenceInPast`: an occurrence that took place before today, or would after
/// the change. See `confirmPastCompletion` and the operations after it.
public extension RepeatingItem {
    /// Completes only this occurrence. Completing it again keeps the first completion time.
    mutating func completeOccurrence(on day: LocalDay, today: LocalDay, at date: Date) throws {
        guard record(on: day)?.isCompleted != true else { return }
        try complete(day, completedAt: date, period: .notPast(today), at: date)
    }

    /// Leaves this occurrence out on purpose. It neither adds to a streak nor breaks it, but uses up one of a limit.
    /// Refused on a paused day, where nothing is expected.
    mutating func skipOccurrence(on day: LocalDay, today: LocalDay, at date: Date) throws {
        try skip(day, period: .notPast(today), at: date)
    }

    /// Moves this occurrence. Moving it again replaces the earlier move.
    mutating func moveOccurrence(on day: LocalDay, to start: LocalDateTime, today: LocalDay, at date: Date) throws {
        try move(day, to: start, period: .notPast(today), at: date)
    }

    /// Undoes the last action on this occurrence. A moved occurrence that was then completed or skipped stays moved;
    /// undoing once more returns it to its original day.
    mutating func undoOccurrence(on day: LocalDay, today: LocalDay, at date: Date) throws {
        try undo(day, period: .notPast(today), at: date)
    }
}

/// Corrections of the past. Use them through `RecurrenceEngine.proposeCorrection`, which also checks that the occurrence
/// exists and shows the effect on the streak and the limit. Save the result only after the user has agreed.
///
/// Each changes one occurrence and returns an entry for the activity history, to be saved together with the item.
/// An occurrence that is not in the past is refused with `notInPast`.
public extension RepeatingItem {
    /// - Parameters:
    ///   - completedAt: When it was done, as far as the user knows. Not in the future.
    ///   - date: When this correction is made.
    mutating func confirmPastCompletion(
        on day: LocalDay, completedAt: Date, today: LocalDay, at date: Date
    ) throws -> ActivityLogEntry {
        guard date.timeIntervalSince(completedAt) >= 0 else { throw DomainError.completionInFuture(completedAt) }
        let before = stateText(of: day)
        try complete(day, completedAt: completedAt, period: .past(today), at: date)
        return correction("completedInPast", day, before: before, today: today, at: date)
    }

    mutating func confirmPastSkip(on day: LocalDay, today: LocalDay, at date: Date) throws -> ActivityLogEntry {
        let before = stateText(of: day)
        try skip(day, period: .past(today), at: date)
        return correction("skippedInPast", day, before: before, today: today, at: date)
    }

    /// Moves an occurrence from a past day, or to one.
    mutating func confirmPastMove(
        on day: LocalDay, to start: LocalDateTime, today: LocalDay, at date: Date
    ) throws -> ActivityLogEntry {
        let before = stateText(of: day)
        try move(day, to: start, period: .past(today), at: date)
        return correction("movedInPast", day, before: before, today: today, at: date)
    }

    /// The entry keeps the completion time that is removed.
    mutating func confirmPastUndo(on day: LocalDay, today: LocalDay, at date: Date) throws -> ActivityLogEntry {
        let before = stateText(of: day)
        try undo(day, period: .past(today), at: date)
        return correction("undoneInPast", day, before: before, today: today, at: date)
    }
}

/// Whether an operation may change the past. Each kind refuses what belongs to the other.
private enum Period {
    case notPast(_ today: LocalDay)
    case past(_ today: LocalDay)

    /// `days` are where the occurrence takes place, before and after the change.
    func check(_ days: LocalDay...) throws {
        let day = days.min()!
        switch self {
        case .notPast(let today) where day < today: throw DomainError.occurrenceInPast(day: day, today: today)
        case .past(let today) where day >= today: throw DomainError.notInPast(day: day, today: today)
        default: break
        }
    }
}

private extension RepeatingItem {
    func record(on day: LocalDay) -> RecurrenceException? {
        exceptions.last { $0.originalDay == day }
    }

    func effectiveDay(_ day: LocalDay) -> LocalDay { record(on: day)?.effectiveDay ?? day }

    mutating func complete(_ day: LocalDay, completedAt: Date, period: Period, at date: Date) throws {
        try changeOccurrence(on: day, to: effectiveDay(day), period: period, at: date) { records, owner, version in
            records.recordCompletion(ownerID: owner, originalDay: day, at: completedAt, scheduleVersionID: version)
        }
    }

    mutating func skip(_ day: LocalDay, period: Period, at date: Date) throws {
        let isPaused = isPaused(on: effectiveDay(day))
        try changeOccurrence(on: day, to: effectiveDay(day), period: period, at: date) { records, owner, version in
            if isPaused { throw DomainError.occurrencePaused(originalDay: day) }
            records.recordSkip(ownerID: owner, originalDay: day, scheduleVersionID: version)
        }
    }

    mutating func move(_ day: LocalDay, to start: LocalDateTime, period: Period, at date: Date) throws {
        try changeOccurrence(on: day, to: start.day, period: period, at: date) { records, owner, version in
            records.recordReschedule(ownerID: owner, originalDay: day, to: start, scheduleVersionID: version)
        }
    }

    mutating func undo(_ day: LocalDay, period: Period, at date: Date) throws {
        try updateRecurrence(at: date) { state in
            guard let index = state.records.lastIndex(where: { $0.originalDay == day }) else {
                throw DomainError.noOccurrenceRecord(originalDay: day)
            }
            let record = state.records[index]
            if record.overrideStart != nil, record.kind == .skipped || record.isCompleted {
                try period.check(record.effectiveDay)
                state.records[index].kind = .rescheduled
                state.records[index].completedAt = nil
            } else {
                try period.check(record.effectiveDay, day)
                // Older data can hold several records for one day. The last one counts, so none may resurface.
                state.records.removeAll { $0.originalDay == day }
            }
        }
    }

    /// A completed or skipped occurrence must be undone first, so that no action silently erases another.
    mutating func changeOccurrence(
        on day: LocalDay, to newDay: LocalDay, period: Period, at date: Date,
        _ change: (inout [RecurrenceException], UUID, UUID?) throws -> Void
    ) throws {
        let record = record(on: day), owner = id, currentDay = effectiveDay(day)
        if record?.isCompleted == true { throw DomainError.occurrenceAlreadyCompleted(originalDay: day) }
        if record?.kind == .skipped { throw DomainError.occurrenceSkipped(originalDay: day) }
        try updateRecurrence(at: date) { state in
            let version = state.schedule.version(on: day)
            guard record != nil || version?.plan != nil else { throw DomainError.noOccurrence(originalDay: day) }
            try period.check(currentDay, newDay)
            // The version that produces this occurrence now, which may differ from when it was moved.
            let own = record.flatMap { state.schedule.isMovedWithinOwnVersion($0) ? $0.scheduleVersionID : nil }
            try change(&state.records, owner, own ?? version?.id)
        }
    }

    /// Such as "completed at 2026-01-05T08:00:00Z, moved to 2026-01-06".
    func stateText(of day: LocalDay) -> String {
        guard let record = record(on: day) else { return "open" }
        var text = "open"
        if record.kind == .skipped {
            text = "skipped"
        } else if record.isCompleted {
            text = record.completedAt.map { "completed at \(ISO8601DateFormatter().string(from: $0))" } ?? "completed"
        }
        return text + (record.overrideStart.map { ", moved to \($0.day)" } ?? "")
    }

    func correction(_ action: String, _ day: LocalDay, before: String, today: LocalDay, at date: Date) -> ActivityLogEntry {
        pastChange(action, "Occurrence of \(day): \(before) → \(stateText(of: day)). Corrected on \(today).", at: date)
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

    /// Gives an existing pause other days, both included. It must change at least one day before today. Otherwise like
    /// `confirmPastPause`. To remove a pause, resume on its first day.
    mutating func confirmPastPauseChange(
        _ pauseID: UUID, from firstDay: LocalDay, through lastDay: LocalDay? = nil, today: LocalDay, at date: Date
    ) throws -> ActivityLogEntry {
        var old: PausePeriod?
        try updateRecurrence(at: date) {
            old = try $0.schedule.changePause(pauseID, from: firstDay, through: lastDay, today: today)
        }
        let before = old.map { "from \($0.firstDay) \(Self.ending($0.lastDay))" } ?? ""
        return pastChange(
            "pauseChangedInPast", "Pause \(before) → from \(firstDay) \(Self.ending(lastDay)). Corrected on \(today).", at: date
        )
    }

    private static func ending(_ day: LocalDay?) -> String { day.map { "through \($0)" } ?? "with no end" }

    fileprivate func pastChange(_ action: String, _ summary: String, at date: Date) -> ActivityLogEntry {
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
