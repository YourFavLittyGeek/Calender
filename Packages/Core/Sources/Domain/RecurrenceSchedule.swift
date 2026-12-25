import Foundation

/// A rule together with its first occurrence in local wall-clock time.
public struct RecurrencePlan: Codable, Hashable, Sendable {
    public let start: LocalDateTime
    public let rule: RecurrenceRule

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

    public init(id: UUID = UUID(), effectiveFrom: LocalDay, plan: RecurrencePlan?) {
        self.id = id
        self.effectiveFrom = effectiveFrom
        self.plan = plan
    }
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
            if plan.start.day < version.effectiveFrom {
                throw DomainError.scheduleStartsBeforeEffectiveDay(start: plan.start.day, effectiveFrom: version.effectiveFrom)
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

    /// Adds a version, or replaces planned ones that have not begun. `plan` nil stops the series.
    mutating func change(
        to plan: RecurrencePlan?,
        effectiveFrom requestedDay: LocalDay,
        today: LocalDay,
        replacingUpcoming: Bool,
        records: inout [RecurrenceException],
        undatedCompletions: [Date]
    ) throws {
        guard requestedDay >= today else { throw DomainError.scheduleChangeInPast(effectiveFrom: requestedDay, today: today) }
        var day = requestedDay
        if let plan {
            try plan.rule.validateForSaving()
            if plan.rule.frequency == .custom { throw DomainError.unsupportedCustomRecurrence(key: plan.rule.customRuleKey) }
            guard plan.start.day >= day else {
                throw DomainError.scheduleStartsBeforeEffectiveDay(start: plan.start.day, effectiveFrom: day)
            }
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
        if versions.isEmpty, let plan {
            // Nothing had begun yet, so this becomes the first version.
            versions = [ScheduleVersion(id: upcoming[0].id, effectiveFrom: plan.start.day, plan: plan)]
        } else {
            versions.append(ScheduleVersion(effectiveFrom: day, plan: plan))
        }
        try validate()
    }

    mutating func pause(from firstDay: LocalDay, through lastDay: LocalDay?, today: LocalDay) throws {
        guard firstDay >= today else { throw DomainError.pauseInPast(day: firstDay, today: today) }
        pauses.append(PausePeriod(firstDay: firstDay, lastDay: lastDay))
        pauses.sort { $0.firstDay < $1.firstDay }
        try validate()
    }

    mutating func resume(on day: LocalDay, today: LocalDay) throws {
        guard day >= today else { throw DomainError.pauseInPast(day: day, today: today) }
        guard let index = pauses.firstIndex(where: { $0.contains(day) }) else { throw DomainError.notPaused(day: day) }
        let pause = pauses[index]
        if pause.firstDay == day {
            // It covers no day, so there is nothing to remember.
            pauses.remove(at: index)
        } else {
            pauses[index] = PausePeriod(id: pause.id, firstDay: pause.firstDay, lastDay: day.adding(days: -1))
        }
    }

    /// See `Routine.convertLegacyRecurrenceEnd(writtenIn:)`.
    mutating func convertLegacyEnds(writtenIn timeZone: TimeZone) {
        versions = versions.map { version in
            guard let plan = version.plan, let end = plan.rule.end else { return version }
            var rule = plan.rule
            rule.end = end.converted(start: plan.start, writtenIn: timeZone)
            return ScheduleVersion(id: version.id, effectiveFrom: version.effectiveFrom, plan: .init(start: plan.start, rule: rule))
        }
    }
}
