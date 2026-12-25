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
        /// Completed days after that end. There are none unless the limit is used up, so later versions need not know them.
        var keptDays: Set<LocalDay> = []
    }

    private(set) var segments: [Segment]
    private let schedule: RecurrenceSchedule?
    private let firstWeekday: Weekday
    private let timeZone: TimeZone

    init(
        _ schedule: RecurrenceSchedule, records: [RecurrenceException], undatedCompletions: [LocalDay],
        firstWeekday: Weekday, timeZone: TimeZone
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
            try applyLimits(series.map(\.occurrenceLimit), records: records, undatedCompletions: undatedCompletions)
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
    /// Completed, skipped and missed occurrences use one each, wherever they were moved to. An open one on a paused day
    /// uses none, so a series lasts longer by what was paused. What was completed is always kept: if a pause is removed
    /// later, the series can end before a day that was completed in the meantime.
    ///
    /// An occurrence that stays with an earlier version, although a later one now applies to its day, counts there. The
    /// later version has none on that day.
    private mutating func applyLimits(
        _ limits: [Int?], records: [RecurrenceException], undatedCompletions: [LocalDay]
    ) throws {
        var lastRecords: [LocalDay: RecurrenceException] = [:]
        for record in records { lastRecords[record.originalDay] = record }
        var completed = try days(completedBy: undatedCompletions, records: lastRecords)
        completed.formUnion(lastRecords.values.filter(\.isCompleted).map(\.originalDay))
        var used: [UUID: Int] = [:]
        var takenDays: Set<LocalDay> = []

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
            func index(after day: LocalDay) -> Int { days.firstIndex(onOrAfter: day.adding(days: 1)) ?? .max }
            func isInEffect(_ day: LocalDay) -> Bool { day >= segment.effectiveFrom && day <= segment.lastDay }

            var count = LimitCount()
            for pause in schedule?.pauses ?? [] {
                guard let first = days.firstIndex(onOrAfter: pause.firstDay) else { continue }
                let end = pause.lastDay.map(index(after:)) ?? .max
                if first < end { count.pauses.append(first..<end) }
            }
            func usesOne(_ day: LocalDay) -> Bool {
                let record = lastRecords[day]
                return completed.contains(day) || record?.kind == .skipped || !isPaused(record?.effectiveDay ?? day)
            }
            var completedHere: [(index: Int, day: LocalDay)] = []
            for day in completed.union(lastRecords.keys) where day >= segment.effectiveFrom {
                guard isInEffect(day) ? !takenDays.contains(day) : lastRecords[day]?.scheduleVersionID == versionID,
                      let index = days.index(of: day) else { continue }
                count.exceptions[index] = usesOne(day)
                if completed.contains(day), isBeforeEnd(day, of: plan) { completedHere.append((index, day)) }
            }
            for day in takenDays where isInEffect(day) {
                if let index = days.index(of: day) { count.exceptions[index] = false }
            }

            let first = days.firstIndex(onOrAfter: segment.effectiveFrom) ?? 0
            var end = Int.max
            if let total = limits[position] {
                end = count.end(from: first, count: total - used[seriesID, default: 0])
                segments[position].limit = end
                segments[position].keptDays = Set(completedHere.filter { $0.index >= end }.map(\.day))
            }
            guard position + 1 < segments.count else { break }

            end = max(first, min(end, index(after: min(segment.lastDay, lastAllowedDay(of: plan)))))
            used[seriesID, default: 0] += count.count(first..<end)
            for record in own where self.segment(on: record.originalDay)?.versionID != versionID {
                guard try producer(of: record)?.versionID == versionID else { continue }
                if usesOne(record.originalDay) { used[seriesID, default: 0] += 1 }
                takenDays.insert(record.originalDay)
            }
        }
    }

    /// The original days of what these completions stand for. They name only a day, so they complete one occurrence each
    /// on it, unmoved ones first, as in `RecurrenceEngine`.
    private func days(completedBy completions: [LocalDay], records: [LocalDay: RecurrenceException]) throws -> Set<LocalDay> {
        var result: Set<LocalDay> = []
        for (day, completions) in Dictionary(grouping: completions, by: { $0 }) {
            var left = completions.count
            let isMovedOrSkipped = records[day].map { $0.kind == .skipped || $0.effectiveDay != day } ?? false
            if !isMovedOrSkipped, let segment = segment(on: day), try produces(day, segment) {
                result.insert(day)
                left -= 1
            }
            let movedHere = records.values.filter { $0.kind == .rescheduled && $0.originalDay != day && $0.effectiveDay == day }
            result.formUnion(movedHere.map(\.originalDay).sorted().prefix(left))
        }
        return result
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

    /// Every day from `first` through `last` on which this version applies and has an occurrence, without regard to records.
    func forEachDay(of segment: Segment, from first: LocalDay, through last: LocalDay, _ body: (LocalDay) throws -> Void) throws {
        guard let plan = segment.plan else { return }
        let first = max(first, segment.effectiveFrom), last = min(last, segment.lastDay)
        guard first <= last else { return }
        let sequence = try sequence(for: segment, plan)
        if var index = sequence.firstIndex(onOrAfter: first) {
            while let day = sequence.day(at: index), day <= last, isBeforeEnd(day, of: plan) {
                try body(day)
                index += 1
            }
        }
        for day in segment.keptDays where day >= first && day <= last { try body(day) }
    }

    /// Whether this version's rule has an occurrence on `day`, even if another version now applies to it.
    func produces(_ day: LocalDay, _ segment: Segment) throws -> Bool {
        guard let plan = segment.plan, day >= segment.effectiveFrom, plan.rule.frequency != .custom else { return false }
        return try (segment.keptDays.contains(day) || sequence(for: segment, plan).contains(day)) && isBeforeEnd(day, of: plan)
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
