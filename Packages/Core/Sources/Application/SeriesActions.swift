import Foundation
import Domain
import RecurrenceEngine

public enum SeriesError: Error, Equatable, Sendable {
    /// Only daily, weekly and selected-weekday rules can move by a day without asking what is meant.
    case cannotShift(RecurrenceFrequency)
    /// Every few weeks on several days, one of which would move into another week.
    case shiftWouldSplitWeek
    /// Nothing open is left to move.
    case nothingAhead
}

/// A change to a past occurrence that waits for the user. Nothing has changed yet. Show it, then `save` it.
public struct PastChange: Sendable {
    /// Nil for a task, which has no streak.
    public let streakBefore: Int?
    public let streakAfter: Int?
    /// What is left of the limit. Nil without one.
    public let remainingBefore: Int?
    public let remainingAfter: Int?
    let edit: Edit
    let entry: ActivityLogEntry

    init<Value: Storable & RepeatingItem>(_ correction: ProposedCorrection<Value>, _ version: Version) {
        (streakBefore, streakAfter) = (correction.preview.before.streak, correction.preview.after.streak)
        remainingBefore = correction.preview.before.series.last?.remaining
        remainingAfter = correction.preview.after.series.last?.remaining
        edit = .update(Versioned(correction.item, version))
        entry = correction.entry
    }
}

public extension PlanningActions {
    /// What `occurrence` refuses with `occurrenceInPast`: works out the effect without changing anything.
    func proposePastChange(
        _ action: OccurrenceAction, of owner: RecordID, on day: LocalDay, at now: Moment
    ) async throws -> PastChange {
        let engine = RecurrenceEngine(calendar: now.calendar)
        switch owner.kind {
        case .routine:
            let item = try await found(Routine.self, owner.id)
            return try PastChange(engine.proposeCorrection(of: item.value, asOf: now.date) { try change(&$0, action, day, now) }, item.version)
        case .task:
            let item = try await found(TaskItem.self, owner.id)
            return try PastChange(engine.proposeCorrection(of: item.value, asOf: now.date) { try change(&$0, action, day, now) }, item.version)
        default:
            throw ActionError.notRepeating(owner)
        }
    }

    /// Call it only after the user has seen the effect and agreed. Refused if the item was changed since.
    @discardableResult
    func save(_ change: PastChange) async throws -> HistoryEntry {
        try await store.apply(ChangeSet(change.entry, edits: [change.edit]))
    }

    /// Moves the first open occurrence from `day` on, but never before today, and everything after it one day later.
    /// Earlier days stay as they were. The time of day is the one of the series, even if an occurrence was moved.
    @discardableResult
    func shiftSeriesOneDayLater(of owner: RecordID, from day: LocalDay, at now: Moment) async throws -> HistoryEntry {
        let engine = RecurrenceEngine(calendar: now.calendar)
        let search = DateInterval(
            start: max(day, now.today).start(in: now.timeZone), end: max(day, now.today).adding(days: 3_660).start(in: now.timeZone)
        )
        switch owner.kind {
        case .routine:
            let item = try await found(Routine.self, owner.id).value
            return try await shift(item, engine.occurrences(for: item, within: search), day, now)
        case .task:
            let item = try await found(TaskItem.self, owner.id).value
            return try await shift(item, engine.occurrences(for: item, within: search), day, now)
        default:
            throw ActionError.notRepeating(owner)
        }
    }

    private func shift<Value: Storable & RepeatingItem>(
        _ item: Value, _ occurrences: [RecurrenceOccurrence], _ day: LocalDay, _ now: Moment
    ) async throws -> HistoryEntry {
        guard let schedule = item.schedule else { throw ActionError.notRepeating(item.recordID) }
        let earliest = max(day, now.today)
        guard let first = occurrences.filter({ !$0.isCompleted && $0.id.originalDay >= earliest }).map(\.id.originalDay).min(),
              let version = schedule.version(on: first), let plan = version.plan else { throw SeriesError.nothingAhead }
        // A series that has not begun is itself what is planned, and is replaced. Any other planned change is not.
        let isLast = version.id == schedule.versions.last?.id && (schedule.versions.count == 1 || !version.startsNewSeries)

        var rule = plan.rule
        switch rule.frequency {
        case .daily, .everyXDays, .weekly:
            break
        case .selectedWeekdays:
            let days = rule.weekdays ?? []
            // Weeks begin on Monday, so Sunday would move into the next one.
            if rule.interval > 1, days.count > 1, days.contains(.sunday) { throw SeriesError.shiftWouldSplitWeek }
            rule.weekdays = Set(days.map { Weekday(rawValue: $0.rawValue % 7 + 1)! })
        case .monthly, .quarterly, .yearly, .custom:
            throw SeriesError.cannotShift(rule.frequency)
        }
        switch rule.end {
        case .onDay(let last): rule.end = .onDay(last.adding(days: 1))
        case .legacyInstant(let date): rule.end = .legacyInstant(date + 86_400)
        case nil: break
        }
        rule.occurrenceLimit = nil // Keeps the one of the series.
        let start = plan.start.on(first.adding(days: 1))
        return try await edit(Value.self, [item.id], action: "scheduleChanged", at: now) { [rule] in
            try $0.changeSchedule(to: rule, start: start, effectiveFrom: first, today: now.today, replacingUpcoming: isLast, at: now.date)
        }
    }

    private func found<Value: Storable>(_ type: Value.Type, _ id: UUID) async throws -> Versioned<Value> {
        guard let item = try await store.find(type, id) else { throw ActionError.notFound(RecordID(Value.kind, id)) }
        return item
    }

    private func change<Value: RepeatingItem>(
        _ item: inout Value, _ action: OccurrenceAction, _ day: LocalDay, _ now: Moment
    ) throws -> ActivityLogEntry {
        switch action {
        case .complete: try item.confirmPastCompletion(on: day, completedAt: now.date, today: now.today, at: now.date)
        case .skip: try item.confirmPastSkip(on: day, today: now.today, at: now.date)
        case .undo: try item.confirmPastUndo(on: day, today: now.today, at: now.date)
        case .move(let start): try item.confirmPastMove(on: day, to: start, today: now.today, at: now.date)
        }
    }
}
