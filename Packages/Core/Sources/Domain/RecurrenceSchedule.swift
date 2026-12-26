import Foundation

/// A rule together with its first occurrence in local wall-clock time.
public struct RecurrencePlan: Codable, Hashable, Sendable {
    public let start: LocalDateTime
    public internal(set) var rule: RecurrenceRule

    public init(start: LocalDateTime, rule: RecurrenceRule) {
        self.start = start
        self.rule = rule
    }
}

/// What an item repeats by from one day on, until the next version begins.
public struct ScheduleVersion: Identifiable, Codable, Hashable, Sendable {
    /// The first version has its owner's ID, so older data always gets the same one.
    public let id: UUID
    public let effectiveFrom: LocalDay
    /// Nil means that the item does not repeat from this day on.
    public let plan: RecurrencePlan?
    /// Whether counting toward `occurrenceLimit` starts again here. Always the case for an item's first version, where
    /// this is not set.
    public let startsNewSeries: Bool

    public init(id: UUID = UUID(), effectiveFrom: LocalDay, plan: RecurrencePlan?, startsNewSeries: Bool = false) {
        self.id = id
        self.effectiveFrom = effectiveFrom
        self.plan = plan
        self.startsNewSeries = startsNewSeries
    }

    private enum CodingKeys: String, CodingKey { case id, effectiveFrom, plan, startsNewSeries }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            effectiveFrom: try container.decode(LocalDay.self, forKey: .effectiveFrom),
            plan: try container.decodeIfPresent(RecurrencePlan.self, forKey: .plan),
            startsNewSeries: try container.decodeIfPresent(Bool.self, forKey: .startsNewSeries) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(effectiveFrom, forKey: .effectiveFrom)
        try container.encodeIfPresent(plan, forKey: .plan)
        if startsNewSeries { try container.encode(true, forKey: .startsNewSeries) }
    }
}

/// Consecutive schedule versions that count together toward one occurrence limit.
public struct RecurrenceSeries: Identifiable, Hashable, Sendable {
    /// The ID of its first version.
    public let id: UUID
    public let versionIDs: [UUID]
    /// Total for the whole series, however often its schedule changes. Nil means unlimited.
    public let occurrenceLimit: Int?
}

/// When a new schedule would begin, and why. Show this before the user confirms the change.
public struct ScheduleChangeStart: Equatable, Sendable {
    public enum Reason: String, Sendable {
        /// Begins today. An open occurrence today is replaced by whatever the new schedule has today.
        case today
        /// Something was already completed today, so today keeps the old schedule and the new one begins tomorrow.
        case todayAlreadyCompleted
        /// Begins on the later day that was asked for. Until then the old schedule applies.
        case laterDay
    }

    public let day: LocalDay
    public let reason: Reason
}

/// Days on which nothing is expected. Both ends are included; no last day means paused until further notice.
public struct PausePeriod: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let firstDay: LocalDay
    public let lastDay: LocalDay?

    public init(id: UUID = UUID(), firstDay: LocalDay, lastDay: LocalDay? = nil) {
        self.id = id
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    public func contains(_ day: LocalDay) -> Bool {
        day >= firstDay && lastDay.map { day <= $0 } ?? true
    }
}

/// Every schedule an item has had, in order, and its pauses.
///
/// A version applies from its `effectiveFrom` until the day before the next one begins, so exactly one applies to any
/// day. If two begin on the same day the later one applies, and the earlier is kept for occurrences completed under it.
public struct RecurrenceSchedule: Equatable, Sendable {
    /// Never empty.
    public private(set) var versions: [ScheduleVersion]
    /// In date order, without overlaps.
    public private(set) var pauses: [PausePeriod]

    package init(versions: [ScheduleVersion], pauses: [PausePeriod]) {
        self.versions = versions
        self.pauses = pauses
    }

    /// The version in effect on `day`, or nil before the first one.
    public func version(on day: LocalDay) -> ScheduleVersion? {
        versions.last { $0.effectiveFrom <= day }
    }

    public func isPaused(on day: LocalDay) -> Bool {
        pauses.contains { $0.contains(day) }
    }

    /// Every series, in order. Changing or stopping the schedule continues a series; only `startNewSeries` begins one.
    public var series: [RecurrenceSeries] {
        var groups: [[ScheduleVersion]] = []
        for version in versions {
            if groups.isEmpty || version.startsNewSeries { groups.append([]) }
            groups[groups.count - 1].append(version)
        }
        return groups.map { group in
            RecurrenceSeries(
                id: group[0].id,
                versionIDs: group.map(\.id),
                occurrenceLimit: group.lazy.compactMap(\.plan).first?.rule.occurrenceLimit
            )
        }
    }

    /// Whether a rule applies on `day` or will apply later. False once the series was stopped.
    public func repeats(onOrAfter day: LocalDay) -> Bool {
        versions.indices.contains { index in
            versions[index].plan != nil && (index + 1 == versions.count || versions[index + 1].effectiveFrom > day)
        }
    }

    public func validate() throws {
        guard !versions.isEmpty, Set(versions.map(\.id)).count == versions.count,
              zip(versions, versions.dropFirst()).allSatisfy({ $0.effectiveFrom <= $1.effectiveFrom }) else {
            throw DomainError.invalidScheduleHistory
        }
        for version in versions {
            guard let plan = version.plan else { continue }
            try plan.rule.validate()
            // One day earlier is right if today was already completed when the change was made. The start still sets the
            // rhythm, such as every second day, but has no occurrence itself.
            if plan.start.day < version.effectiveFrom.adding(days: -1) {
                throw DomainError.scheduleStartsBeforeEffectiveDay(start: plan.start.day, effectiveFrom: version.effectiveFrom)
            }
        }
        for version in versions where version.startsNewSeries && version.plan == nil {
            throw DomainError.invalidScheduleHistory
        }
        let limits = Dictionary(uniqueKeysWithValues: series.flatMap { series in series.versionIDs.map { ($0, series.occurrenceLimit) } })
        for version in versions {
            if let plan = version.plan, let limit = limits[version.id], plan.rule.occurrenceLimit != limit {
                throw DomainError.occurrenceLimitBelongsToSeries(limit: limit)
            }
        }
        for pause in pauses {
            if let lastDay = pause.lastDay, lastDay < pause.firstDay {
                throw DomainError.invalidDayRange(first: pause.firstDay, last: lastDay)
            }
        }
        for (earlier, later) in zip(pauses, pauses.dropFirst()) {
            guard let lastDay = earlier.lastDay, lastDay < later.firstDay else {
                throw DomainError.overlappingPause(firstDay: earlier.firstDay)
            }
        }
    }

    /// Whether an occurrence was moved to before the version it was recorded under ended. It then stays with that
    /// version, even if a later one now applies to its original day.
    package func isMovedWithinOwnVersion(_ record: RecurrenceException) -> Bool {
        guard record.kind == .rescheduled, let movedTo = record.overrideStart?.day,
              let index = versions.firstIndex(where: { $0.id == record.scheduleVersionID }) else { return false }
        return index + 1 == versions.count || movedTo < versions[index + 1].effectiveFrom
    }

    // MARK: Changes

    /// The first change that has not begun and that a change from `day` on would replace. Its plan is nil if it ends the
    /// series. The beginning of a series that has not begun is not a change.
    public func plannedChange(onOrAfter day: LocalDay, today: LocalDay) -> ScheduleVersion? {
        versions.dropFirst().first { $0.effectiveFrom > today && $0.effectiveFrom >= day }
    }

    /// See `ScheduleChangeStart`. An occurrence is today's if it was planned for today or moved to today.
    func changeStart(requested: LocalDay?, today: LocalDay, records: [RecurrenceException]) -> ScheduleChangeStart {
        if let requested, requested != today { return ScheduleChangeStart(day: requested, reason: .laterDay) }
        let isDone = records.contains { record in
            record.isCompleted
                && (record.originalDay == today || (record.kind == .rescheduled && record.overrideStart?.day == today))
        }
        return isDone
            ? ScheduleChangeStart(day: today.adding(days: 1), reason: .todayAlreadyCompleted)
            : ScheduleChangeStart(day: today, reason: .today)
    }

    /// Adds a version, or replaces planned ones that have not begun. `plan` nil stops the series.
    mutating func change(
        to requestedPlan: RecurrencePlan?,
        effectiveFrom requestedDay: LocalDay,
        today: LocalDay,
        replacingUpcoming: Bool,
        startsNewSeries: Bool = false,
        records: inout [RecurrenceException],
        undatedCompletions: [Date]
    ) throws {
        guard requestedDay >= today else { throw DomainError.scheduleChangeInPast(effectiveFrom: requestedDay, today: today) }
        var day = requestedDay
        var plan = requestedPlan
        if let plan {
            try plan.rule.validateForSaving()
            if plan.rule.frequency == .custom { throw DomainError.unsupportedCustomRecurrence(key: plan.rule.customRuleKey) }
            guard plan.start.day >= day else {
                throw DomainError.scheduleStartsBeforeEffectiveDay(start: plan.start.day, effectiveFrom: day)
            }
            day = changeStart(requested: day, today: today, records: records).day
        } else {
            guard repeats(onOrAfter: day) else { throw DomainError.alreadyStopped }
            // A series that has not begun is stopped on its first day.
            day = max(day, versions[0].effectiveFrom)
        }
        // These completions have no occurrence, only an instant. Its day is at the latest the one at UTC+14.
        let latestZone = TimeZone(secondsFromGMT: 14 * 3_600)!
        if undatedCompletions.contains(where: { LocalDay(containing: $0, in: latestZone) >= day }) {
            throw DomainError.scheduleChangeWouldHideCompletion
        }

        // Fix which version each record belongs to while that is still certain.
        for index in records.indices where records[index].scheduleVersionID == nil {
            records[index].scheduleVersionID = version(on: records[index].originalDay)?.id
        }
        let upcoming = versions.enumerated().filter { index, version in
            version.effectiveFrom > today && version.effectiveFrom >= day && (plan != nil || index > 0)
        }.map(\.element)
        if let first = upcoming.first {
            guard replacingUpcoming else { throw DomainError.conflictingScheduleChange(existing: first.effectiveFrom) }
            let removed = Set(upcoming.map(\.id))
            for index in records.indices where records[index].scheduleVersionID.map(removed.contains) ?? false {
                if records[index].isCompleted { throw DomainError.scheduleChangeWouldHideCompletion }
                records[index].scheduleVersionID = nil
            }
            versions.removeAll { removed.contains($0.id) }
        }
        if let rule = plan?.rule, !startsNewSeries {
            // The count goes on, so the limit does too.
            let limit = versions.isEmpty ? upcoming[0].plan?.rule.occurrenceLimit : series.last?.occurrenceLimit
            guard rule.occurrenceLimit == nil || rule.occurrenceLimit == limit else {
                throw DomainError.occurrenceLimitBelongsToSeries(limit: limit)
            }
            plan?.rule.occurrenceLimit = limit
        }
        if versions.isEmpty, let plan {
            // Nothing had begun yet, so this becomes the first version.
            versions = [ScheduleVersion(id: upcoming[0].id, effectiveFrom: plan.start.day, plan: plan)]
        } else {
            versions.append(ScheduleVersion(effectiveFrom: day, plan: plan, startsNewSeries: startsNewSeries))
        }
        try validate()
    }

    mutating func pause(from firstDay: LocalDay, through lastDay: LocalDay?, today: LocalDay, isConfirmed: Bool) throws {
        guard firstDay >= today || isConfirmed else { throw DomainError.pauseInPast(day: firstDay, today: today) }
        pauses.append(PausePeriod(firstDay: firstDay, lastDay: lastDay))
        pauses.sort { $0.firstDay < $1.firstDay }
        try validate()
    }

    @discardableResult
    mutating func resume(on day: LocalDay, today: LocalDay, isConfirmed: Bool) throws -> PausePeriod {
        guard day >= today || isConfirmed else { throw DomainError.pauseInPast(day: day, today: today) }
        guard let index = pauses.firstIndex(where: { $0.contains(day) }) else { throw DomainError.notPaused(day: day) }
        let pause = pauses[index]
        if pause.firstDay == day {
            // It covers no day, so there is nothing to remember.
            pauses.remove(at: index)
        } else {
            pauses[index] = PausePeriod(id: pause.id, firstDay: pause.firstDay, lastDay: day.adding(days: -1))
        }
        return pause
    }

    /// Returns the pause as it was. Refused if no day before today would change.
    mutating func changePause(
        _ id: UUID, from firstDay: LocalDay, through lastDay: LocalDay?, today: LocalDay
    ) throws -> PausePeriod {
        guard let index = pauses.firstIndex(where: { $0.id == id }) else { throw DomainError.unknownPause(id: id) }
        let old = pauses[index]
        let new = PausePeriod(id: id, firstDay: firstDay, lastDay: lastDay)
        guard new != old else { throw DomainError.pauseUnchanged(id: id) }
        // The first day that becomes paused or active.
        let changed = firstDay != old.firstDay
            ? min(firstDay, old.firstDay) : [lastDay, old.lastDay].compactMap { $0 }.min()!.adding(days: 1)
        guard changed < today else { throw DomainError.notInPast(day: changed, today: today) }
        pauses[index] = new
        pauses.sort { $0.firstDay < $1.firstDay }
        try validate()
        return old
    }

    /// See `Routine.convertLegacyRecurrenceEnd(writtenIn:)`.
    mutating func convertLegacyEnds(writtenIn timeZone: TimeZone) {
        versions = versions.map { version in
            guard let plan = version.plan, let end = plan.rule.end else { return version }
            var rule = plan.rule
            rule.end = end.converted(start: plan.start, writtenIn: timeZone)
            return ScheduleVersion(
                id: version.id, effectiveFrom: version.effectiveFrom, plan: .init(start: plan.start, rule: rule),
                startsNewSeries: version.startsNewSeries
            )
        }
    }
}
