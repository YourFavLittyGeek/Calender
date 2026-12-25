import Foundation
import Domain

/// A schedule prepared for expansion: which rule applies on which days.
struct Timeline {
    struct Segment {
        let versionID: UUID?
        let seriesID: UUID?
        let effectiveFrom: LocalDay
        /// Before `effectiveFrom` if a later version begins on the same day.
        let lastDay: LocalDay
        let plan: RecurrencePlan?
        /// How many of its rule's days, counted from the start, can be occurrences.
        var limit: Int?
    }

    private(set) var segments: [Segment]
    private let schedule: RecurrenceSchedule?
    private let firstWeekday: Weekday
    private let timeZone: TimeZone

    init(
        _ schedule: RecurrenceSchedule, records: [RecurrenceException], firstWeekday: Weekday, timeZone: TimeZone
    ) throws {
        let versions = schedule.versions
        let series = schedule.series.flatMap { series in series.versionIDs.map { _ in series } }
        segments = versions.indices.map { index in
            let next = index + 1 < versions.count ? versions[index + 1].effectiveFrom : nil
            return Segment(
                versionID: versions[index].id,
                seriesID: series[index].id,
                effectiveFrom: versions[index].effectiveFrom,
                lastDay: next?.adding(days: -1) ?? Self.endOfTime,
                plan: versions[index].plan,
                limit: nil
            )
        }
        self.schedule = schedule
        self.firstWeekday = firstWeekday
        self.timeZone = timeZone
        if series.contains(where: { $0.occurrenceLimit != nil }) {
            try applyLimits(series.map(\.occurrenceLimit), records: records)
        }
    }

    /// A bare rule, without a history.
    init(plan: RecurrencePlan, firstWeekday: Weekday, timeZone: TimeZone) {
        segments = [Segment(
            versionID: nil, seriesID: nil, effectiveFrom: plan.start.day, lastDay: Self.endOfTime, plan: plan,
            limit: plan.rule.occurrenceLimit
        )]
        schedule = nil
        self.firstWeekday = firstWeekday
        self.timeZone = timeZone
    }

    /// Gives each version what the earlier ones of its series left of the limit.
    ///
    /// An occurrence that stays with an earlier version, although a later one now applies to its day, counts there. The
    /// later version has none on that day, so its rule must not count that day either.
    private mutating func applyLimits(_ limits: [Int?], records: [RecurrenceException]) throws {
        var lastRecords: [LocalDay: RecurrenceException] = [:]
        for record in records { lastRecords[record.originalDay] = record }
        var used: [UUID: Int] = [:]
        var takenDays: [LocalDay] = []
        for position in segments.indices {
            let segment = segments[position]
            guard let plan = segment.plan, let versionID = segment.versionID, let seriesID = segment.seriesID else { continue }
            let own = lastRecords.values.filter { $0.scheduleVersionID == versionID }
            guard plan.rule.frequency != .custom else {
                // Its days are unknown, except for those with something completed.
                used[seriesID, default: 0] += own.filter(\.isCompleted).count
                continue
            }
            let days = try OccurrenceSequence(rule: plan.rule, start: plan.start.day, firstWeekday: firstWeekday, limit: nil)
            let first = days.firstIndex(onOrAfter: segment.effectiveFrom) ?? 0
            let taken = takenDays.filter { $0 >= segment.effectiveFrom && $0 <= segment.lastDay }.compactMap(days.index(of:))
            if let total = limits[position] {
                let remaining = max(0, total - used[seriesID, default: 0])
                var end = first + remaining
                // Each day taken before the end makes room for one more after it.
                while case let next = first + remaining + taken.filter({ $0 < end }).count, next != end { end = next }
                segments[position].limit = end
            }
            guard position + 1 < segments.count else { break }

            let lastDay = min(segment.lastDay, lastAllowedDay(of: plan))
            let following = days.firstIndex(onOrAfter: lastDay.adding(days: 1)) ?? .max
            let end = max(first, min(following, segments[position].limit ?? .max))
            used[seriesID, default: 0] += end - first - taken.filter { $0 < end }.count
            for record in own where self.segment(on: record.originalDay)?.versionID != versionID {
                guard try producer(of: record)?.versionID == versionID else { continue }
                used[seriesID, default: 0] += 1
                takenDays.append(record.originalDay)
            }
        }
    }

    private func lastAllowedDay(of plan: RecurrencePlan) -> LocalDay {
        switch plan.rule.end {
        case .onDay(let day): return day
        case .legacyInstant(let instant):
            let day = LocalDay(containing: instant, in: timeZone)
            return isBeforeEnd(day, of: plan) ? day : day.adding(days: -1)
        case nil: return Self.endOfTime
        }
    }

    /// 9999-12-31, the last supported day.
    private static let endOfTime = LocalDay(daysSinceEpoch: 0)!.adding(days: .max)

    func isPaused(_ day: LocalDay) -> Bool {
        schedule?.isPaused(on: day) ?? false
    }

    func segment(on day: LocalDay) -> Segment? {
        segments.last { $0.effectiveFrom <= day }
    }

    func sequence(for segment: Segment, _ plan: RecurrencePlan) throws -> OccurrenceSequence {
        try OccurrenceSequence(rule: plan.rule, start: plan.start.day, firstWeekday: firstWeekday, limit: segment.limit)
    }

    func isBeforeEnd(_ day: LocalDay, of plan: RecurrencePlan) -> Bool {
        switch plan.rule.end {
        case .onDay(let lastDay): return day <= lastDay
        case .legacyInstant(let instant): return plan.start.on(day).date(in: timeZone) <= instant
        case nil: return true
        }
    }

    /// Whether this version's rule has an occurrence on `day`, even if another version now applies to it.
    func produces(_ day: LocalDay, _ segment: Segment) throws -> Bool {
        guard let plan = segment.plan, day >= segment.effectiveFrom, plan.rule.frequency != .custom else { return false }
        return try sequence(for: segment, plan).contains(day) && isBeforeEnd(day, of: plan)
    }

    /// The version whose occurrence this record describes: normally the one in effect on its day.
    ///
    /// The version it was recorded under is kept instead if the occurrence was completed, or if it had been moved to
    /// before that version ended. Either way it is part of the past, which a later change must not rewrite.
    func producer(of record: RecurrenceException) throws -> Segment? {
        let current = segment(on: record.originalDay)
        guard let id = record.scheduleVersionID, id != current?.versionID,
              let own = segments.first(where: { $0.versionID == id }) else { return current }
        guard record.isCompleted || schedule?.isMovedWithinOwnVersion(record) ?? false,
              try produces(record.originalDay, own) else { return current }
        return own
    }

    /// The last day before `day` that belongs to a rule this version cannot expand, unless that rule still applies.
    func lastUnsupportedDay(before day: LocalDay) -> LocalDay? {
        segments.last { $0.plan?.rule.frequency == .custom && $0.lastDay < day && $0.lastDay >= $0.effectiveFrom }?.lastDay
    }
}
