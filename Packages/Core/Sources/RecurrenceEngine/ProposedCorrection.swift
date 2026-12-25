import Foundation
import Domain

/// A correction of the past that waits for the user. Nothing has changed yet.
public struct ProposedCorrection<Item: RepeatingItem & Sendable>: Sendable {
    /// Save it, together with `entry`, once the user has agreed.
    public let item: Item
    /// The streak and the limit before and after.
    public let preview: RecurrenceChangePreview
    /// Names the correction and its effect.
    public let entry: ActivityLogEntry
}

public extension RecurrenceEngine {
    /// Tries one `confirmPast…` operation on a copy and works out what it would do:
    ///
    ///     let proposal = try engine.proposeCorrection(of: routine, asOf: now) {
    ///         try $0.confirmPastSkip(on: day, today: today, at: now)
    ///     }
    ///
    /// Refuses a day without an occurrence (`noOccurrence`), which the operations alone cannot notice, and an occurrence
    /// beyond the limit of its series (`occurrenceLimitReached`).
    func proposeCorrection(
        of routine: Routine, asOf date: Date, _ change: (inout Routine) throws -> ActivityLogEntry
    ) throws -> ProposedCorrection<Routine> {
        var proposed = routine
        let entry = try change(&proposed)
        return try check(routine, proposed, Subject(routine), entry, preview(from: routine, to: proposed, asOf: date))
    }

    func proposeCorrection(
        of task: TaskItem, asOf date: Date, _ change: (inout TaskItem) throws -> ActivityLogEntry
    ) throws -> ProposedCorrection<TaskItem> {
        var proposed = task
        let entry = try change(&proposed)
        return try check(task, proposed, Subject(task), entry, preview(from: task, to: proposed, asOf: date))
    }
}

private extension RecurrenceEngine {
    func check<Item: RepeatingItem>(
        _ item: Item, _ proposed: Item, _ subject: Subject?, _ entry: ActivityLogEntry, _ preview: RecurrenceChangePreview
    ) throws -> ProposedCorrection<Item> {
        // An archived task or a deleted item has no occurrences.
        guard let subject else { throw DomainError.notRepeating(id: item.id) }
        let timeline = try timeline(for: subject)
        func lastRecords(_ item: Item) -> [LocalDay: RecurrenceException] {
            Dictionary(item.exceptions.map { ($0.originalDay, $0) }, uniquingKeysWith: { $1 })
        }
        let before = lastRecords(item)
        let changed = lastRecords(proposed).values.filter { $0 != before[$0.originalDay] }
        for day in changed.map(\.originalDay) {
            let record = before[day]
            // Undoing is always possible, even if the schedule has no such day any more.
            if let record, record.isCompleted || record.kind == .skipped { continue }
            let segment = try record.map(timeline.producer(of:)) ?? timeline.segment(on: day)
            guard let segment, try timeline.produces(day, segment) else { throw DomainError.noOccurrence(originalDay: day) }
        }
        if !changed.isEmpty {
            for (old, new) in zip(preview.before.series, preview.after.series) {
                if let limit = new.occurrenceLimit, new.used > max(limit, old.used) {
                    throw DomainError.occurrenceLimitReached(limit: limit)
                }
            }
        }

        var entry = entry
        if let old = preview.before.streak, let new = preview.after.streak, old != new {
            entry.summary += " Streak \(old) → \(new)."
        }
        for (old, new) in zip(preview.before.series, preview.after.series) where old.remaining != new.remaining {
            entry.summary += " Left of the limit: \(old.remaining ?? 0) → \(new.remaining ?? 0)."
        }
        return ProposedCorrection(item: proposed, preview: preview, entry: entry)
    }
}
