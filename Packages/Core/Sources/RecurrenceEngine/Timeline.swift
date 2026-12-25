import Foundation
import Domain

/// A schedule prepared for expansion: which rule applies on which days.
struct Timeline {
    struct Segment {
        let versionID: UUID?
        let effectiveFrom: LocalDay
        /// Before `effectiveFrom` if a later version begins on the same day.
        let lastDay: LocalDay
        let plan: RecurrencePlan?
    }

    let segments: [Segment]
    private let pauses: [PausePeriod]
    private let firstWeekday: Weekday

    init(_ schedule: RecurrenceSchedule, firstWeekday: Weekday) {
        let versions = schedule.versions
        segments = versions.indices.map { index in
            let next = index + 1 < versions.count ? versions[index + 1].effectiveFrom : nil
            return Segment(
                versionID: versions[index].id,
                effectiveFrom: versions[index].effectiveFrom,
                lastDay: next?.adding(days: -1) ?? Self.endOfTime,
                plan: versions[index].plan
            )
        }
        pauses = schedule.pauses
        self.firstWeekday = firstWeekday
    }

    /// A bare rule, without a history.
    init(plan: RecurrencePlan, firstWeekday: Weekday) {
        segments = [Segment(versionID: nil, effectiveFrom: plan.start.day, lastDay: Self.endOfTime, plan: plan)]
        pauses = []
        self.firstWeekday = firstWeekday
    }

    /// 9999-12-31, the last supported day.
    private static let endOfTime = LocalDay(daysSinceEpoch: 0)!.adding(days: .max)

    func isPaused(_ day: LocalDay) -> Bool {
        pauses.contains { $0.contains(day) }
    }

    func segment(on day: LocalDay) -> Segment? {
        segments.last { $0.effectiveFrom <= day }
    }

    func sequence(for plan: RecurrencePlan) throws -> OccurrenceSequence {
        try OccurrenceSequence(rule: plan.rule, start: plan.start.day, firstWeekday: firstWeekday)
    }

    func isBeforeEnd(_ day: LocalDay, of plan: RecurrencePlan, in timeZone: TimeZone) -> Bool {
        switch plan.rule.end {
        case .onDay(let lastDay): return day <= lastDay
        case .legacyInstant(let instant): return plan.start.on(day).date(in: timeZone) <= instant
        case nil: return true
        }
    }

    func produces(_ day: LocalDay, _ plan: RecurrencePlan, in timeZone: TimeZone) throws -> Bool {
        guard plan.rule.frequency != .custom else { return false }
        return try sequence(for: plan).contains(day) && isBeforeEnd(day, of: plan, in: timeZone)
    }

    /// The version whose occurrence this record describes: normally the one in effect on its day.
    ///
    /// The version it was recorded under is kept instead if the occurrence was completed, or if it had been moved to
    /// before that version ended. Either way it is part of the past, which a later change must not rewrite.
    func producer(of record: RecurrenceException, in timeZone: TimeZone) throws -> Segment? {
        let current = segment(on: record.originalDay)
        guard let id = record.scheduleVersionID, id != current?.versionID,
              let own = segments.first(where: { $0.versionID == id }), let plan = own.plan else { return current }
        let wasMovedBack = record.kind == .rescheduled && record.overrideStart.map { $0.day <= own.lastDay } ?? false
        guard record.isCompleted || wasMovedBack, try produces(record.originalDay, plan, in: timeZone) else { return current }
        return own
    }

    /// The last day before `day` that belongs to a rule this version cannot expand, unless that rule still applies.
    func lastUnsupportedDay(before day: LocalDay) -> LocalDay? {
        segments.last { $0.plan?.rule.frequency == .custom && $0.lastDay < day && $0.lastDay >= $0.effectiveFrom }?.lastDay
    }
}
