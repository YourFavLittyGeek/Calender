import Foundation
import Domain

/// A single generated occurrence of a recurring task or routine.
public struct RecurrenceOccurrence: Equatable, Hashable, Sendable {
    public let originalDate: Date
    public let effectiveDate: Date
    public let isRescheduled: Bool
    public let isCompleted: Bool

    public init(
        originalDate: Date,
        effectiveDate: Date,
        isRescheduled: Bool = false,
        isCompleted: Bool = false
    ) {
        self.originalDate = originalDate
        self.effectiveDate = effectiveDate
        self.isRescheduled = isRescheduled
        self.isCompleted = isCompleted
    }
}

/// Generates recurrence occurrences with DST safety, month-end anchoring, exception handling, and deduplication.
public struct RecurrenceEngine: Sendable {
    public let calendar: Calendar
    /// First weekday used to align calendar weeks for `selectedWeekdays` intervals. Defaults to Monday.
    public let firstWeekday: Weekday

    public init(calendar: Calendar = .autoupdatingCurrent, firstWeekday: Weekday = .monday) {
        self.calendar = calendar
        self.firstWeekday = firstWeekday
    }

    /// Generates occurrences for a `RecurrenceRule` starting at `startDate`, bounded by `range`.
    /// Note: `.skipped` exceptions still count toward `rule.occurrenceLimit`, matching RFC 5545 `COUNT` semantics.
    public func occurrences(
        for rule: RecurrenceRule,
        startDate: Date,
        within range: DateInterval,
        exceptions: [RecurrenceException] = [],
        completionHistory: [Date] = [],
        maxSafetyIterations: Int = 5_000
    ) throws -> [RecurrenceOccurrence] {
        try rule.validate()

        let effectiveEndDate: Date
        if let ruleEnd = rule.endDate {
            effectiveEndDate = min(ruleEnd, range.end)
        } else {
            effectiveEndDate = range.end
        }
        guard effectiveEndDate >= startDate else { return [] }

        let timeComponents = calendar.dateComponents([.hour, .minute, .second], from: startDate)
        let anchorDay = rule.anchorDayOfMonth ?? calendar.component(.day, from: startDate)

        // Index exceptions by startOfDay of originalDate for deterministic lookup.
        var exceptionByDay: [Date: RecurrenceException] = [:]
        for exception in exceptions {
            let key = calendar.startOfDay(for: exception.originalDate)
            exceptionByDay[key] = exception
        }

        let completedDays: Set<Date> = Set(completionHistory.map { calendar.startOfDay(for: $0) })

        var results: [RecurrenceOccurrence] = []
        var seenEffectiveDays: Set<Date> = []
        var generatedCount = 0

        func recordCandidate(_ candidate: Date) {
            let dayKey = calendar.startOfDay(for: candidate)
            if let exception = exceptionByDay[dayKey] {
                switch exception.kind {
                case .skipped:
                    return
                case .rescheduled:
                    guard let override = exception.overrideDate else { return }
                    let effectiveDay = calendar.startOfDay(for: override)
                    if range.contains(override) && seenEffectiveDays.insert(effectiveDay).inserted {
                        let isDone = completedDays.contains(effectiveDay) || exception.completedAt != nil
                        results.append(RecurrenceOccurrence(
                            originalDate: candidate,
                            effectiveDate: override,
                            isRescheduled: true,
                            isCompleted: isDone
                        ))
                    }
                    return
                case .completed:
                    if range.contains(candidate) && seenEffectiveDays.insert(dayKey).inserted {
                        results.append(RecurrenceOccurrence(
                            originalDate: candidate,
                            effectiveDate: candidate,
                            isRescheduled: false,
                            isCompleted: true
                        ))
                    }
                    return
                }
            }

            if range.contains(candidate) && seenEffectiveDays.insert(dayKey).inserted {
                let isDone = completedDays.contains(dayKey)
                results.append(RecurrenceOccurrence(
                    originalDate: candidate,
                    effectiveDate: candidate,
                    isRescheduled: false,
                    isCompleted: isDone
                ))
            }
        }

        switch rule.frequency {
        case .selectedWeekdays:
            let targetWeekdays = rule.weekdays ?? []
            guard !targetWeekdays.isEmpty else { return [] }
            let startWeek = calendar.startOfDay(for: startDate)
            var current = startDate
            var iterations = 0
            while current <= effectiveEndDate && iterations < maxSafetyIterations {
                iterations += 1
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }

                let weekdayRaw = calendar.component(.weekday, from: current)
                let daysSinceStart = calendar.dateComponents([.day], from: startWeek, to: calendar.startOfDay(for: current)).day ?? 0
                let weekIndex = daysSinceStart / 7
                if weekIndex % rule.interval == 0,
                   let wd = Weekday(rawValue: weekdayRaw),
                   targetWeekdays.contains(wd) {
                    generatedCount += 1
                    recordCandidate(current)
                }

                guard let next = advanceDayPreservingTime(current, by: 1, timeComponents: timeComponents) else { break }
                current = next
            }

        case .daily, .everyXDays, .custom:
            var current = startDate
            var iterations = 0
            while current <= effectiveEndDate && iterations < maxSafetyIterations {
                iterations += 1
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }
                generatedCount += 1
                recordCandidate(current)
                guard let next = advanceDayPreservingTime(current, by: rule.interval, timeComponents: timeComponents) else { break }
                current = next
            }

        case .weekly:
            var current = startDate
            var iterations = 0
            while current <= effectiveEndDate && iterations < maxSafetyIterations {
                iterations += 1
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }
                generatedCount += 1
                recordCandidate(current)
                guard let next = advanceDayPreservingTime(current, by: 7 * rule.interval, timeComponents: timeComponents) else { break }
                current = next
            }

        case .monthly:
            var step = 0
            while step < maxSafetyIterations {
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }
                guard let candidate = dateByAddingMonths(
                    step * rule.interval,
                    to: startDate,
                    anchorDay: anchorDay,
                    timeComponents: timeComponents
                ) else { break }
                if candidate > effectiveEndDate { break }
                generatedCount += 1
                recordCandidate(candidate)
                step += 1
            }

        case .quarterly:
            var step = 0
            while step < maxSafetyIterations {
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }
                guard let candidate = dateByAddingMonths(
                    step * 3 * rule.interval,
                    to: startDate,
                    anchorDay: anchorDay,
                    timeComponents: timeComponents
                ) else { break }
                if candidate > effectiveEndDate { break }
                generatedCount += 1
                recordCandidate(candidate)
                step += 1
            }

        case .yearly:
            var step = 0
            while step < maxSafetyIterations {
                if let limit = rule.occurrenceLimit, generatedCount >= limit { break }
                guard let candidate = dateByAddingYears(
                    step * rule.interval,
                    to: startDate,
                    anchorDay: anchorDay,
                    timeComponents: timeComponents
                ) else { break }
                if candidate > effectiveEndDate { break }
                generatedCount += 1
                recordCandidate(candidate)
                step += 1
            }
        }

        return results.sorted { $0.effectiveDate < $1.effectiveDate }
    }

    /// Convenience helper for `Routine` occurrences.
    public func occurrences(for routine: Routine, within range: DateInterval) throws -> [RecurrenceOccurrence] {
        guard routine.isActive && routine.deletedAt == nil else { return [] }
        return try occurrences(
            for: routine.recurrenceRule,
            startDate: routine.startDate,
            within: range,
            exceptions: routine.exceptions,
            completionHistory: routine.completionHistory
        )
    }

    /// Computes the current streak of consecutive completed occurrences up to `referenceDate`.
    public func currentStreak(for routine: Routine, asOf referenceDate: Date) throws -> Int {
        guard routine.startDate <= referenceDate else { return 0 }
        let range = DateInterval(start: routine.startDate, end: referenceDate)
        let occs = try occurrences(for: routine, within: range)
        var streak = 0
        for occ in occs.reversed() {
            if occ.isCompleted {
                streak += 1
            } else {
                break
            }
        }
        return streak
    }

    // MARK: - DST-safe & month-end-safe helpers

    private func startOfWeek(for date: Date) -> Date {
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: dayStart)
        let offset = (weekday - firstWeekday.rawValue + 7) % 7
        guard offset > 0 else { return dayStart }
        return calendar.date(byAdding: .day, value: -offset, to: dayStart) ?? dayStart
    }

    private func advanceDayPreservingTime(
        _ date: Date,
        by days: Int,
        timeComponents: DateComponents
    ) -> Date? {
        guard let nextDay = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date)) else {
            return nil
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: nextDay)
        comps.hour = timeComponents.hour
        comps.minute = timeComponents.minute
        comps.second = timeComponents.second
        return calendar.date(from: comps)
    }

    private func dateByAddingMonths(
        _ months: Int,
        to startDate: Date,
        anchorDay: Int,
        timeComponents: DateComponents
    ) -> Date? {
        var base = calendar.dateComponents([.year, .month], from: startDate)
        base.day = 1
        guard let firstOfStartMonth = calendar.date(from: base),
              let firstOfTargetMonth = calendar.date(byAdding: .month, value: months, to: firstOfStartMonth),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfTargetMonth) else {
            return nil
        }
        let clampedDay = min(anchorDay, dayRange.count)
        var comps = calendar.dateComponents([.year, .month], from: firstOfTargetMonth)
        comps.day = clampedDay
        comps.hour = timeComponents.hour
        comps.minute = timeComponents.minute
        comps.second = timeComponents.second
        return calendar.date(from: comps)
    }

    private func dateByAddingYears(
        _ years: Int,
        to startDate: Date,
        anchorDay: Int,
        timeComponents: DateComponents
    ) -> Date? {
        return dateByAddingMonths(years * 12, to: startDate, anchorDay: anchorDay, timeComponents: timeComponents)
    }
}
