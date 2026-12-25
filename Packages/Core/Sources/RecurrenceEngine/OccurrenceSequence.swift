import Domain

/// The days a rule produces, addressed by index and computed directly, so reaching a distant date needs no
/// iteration from the start. Ignores end dates and exceptions, which `RecurrenceEngine` applies.
struct OccurrenceSequence {
    private enum Pattern {
        case days(step: Int)
        case months(step: Int, anchorDay: Int, firstStep: Int)
        case monthlyPosition(MonthlyPosition, step: Int, firstStep: Int)
        /// `offsets` are the chosen weekdays, counted in days from `firstWeekStart`.
        case weekdays(offsets: [Int], weekInterval: Int, firstWeekStart: Int, skippedInFirstWeek: Int)
    }

    private let start: LocalDay
    private let limit: Int?
    private let pattern: Pattern

    /// `limit` is passed separately from the rule, because it belongs to the whole series. See `Timeline`.
    init(rule: RecurrenceRule, start: LocalDay, firstWeekday: Weekday, limit: Int?) throws {
        try rule.validate()
        self.start = start
        self.limit = limit

        func months(_ multiplier: Int) throws -> Pattern {
            if let position = rule.monthlyPosition {
                let inStartMonth = try position.day(inMonth: start.month, year: start.year)
                return .monthlyPosition(
                    position, step: Self.multiply(rule.interval, multiplier), firstStep: inStartMonth < start ? 1 : 0
                )
            }
            let anchorDay = rule.anchorDayOfMonth ?? start.day
            let anchorInStartMonth = min(anchorDay, LocalDay.daysInMonth(start.month, year: start.year))
            return .months(
                step: Self.multiply(rule.interval, multiplier),
                anchorDay: anchorDay,
                // An anchor earlier in the start month than the start itself is not an occurrence.
                firstStep: anchorInStartMonth < start.day ? 1 : 0
            )
        }

        switch rule.frequency {
        case .daily, .everyXDays:
            pattern = .days(step: rule.interval)
        case .weekly:
            pattern = .days(step: Self.multiply(rule.interval, 7))
        case .monthly:
            pattern = try months(1)
        case .quarterly:
            pattern = try months(3)
        case .yearly:
            pattern = try months(12)
        case .selectedWeekdays:
            func offset(_ weekday: Weekday) -> Int { (weekday.rawValue - firstWeekday.rawValue + 7) % 7 }
            let startOffset = offset(start.weekday)
            let offsets = (rule.weekdays ?? []).map(offset).sorted()
            pattern = .weekdays(
                offsets: offsets,
                weekInterval: rule.interval,
                firstWeekStart: start.daysSinceEpoch - startOffset,
                skippedInFirstWeek: offsets.filter { $0 < startOffset }.count
            )
        case .custom:
            throw DomainError.unsupportedCustomRecurrence(key: rule.customRuleKey)
        }
    }

    /// Returns nil past the occurrence limit or the supported date range.
    func day(at index: Int) -> LocalDay? {
        if let limit, index >= limit { return nil }
        switch pattern {
        case .days(let step):
            return LocalDay(daysSinceEpoch: Self.add(start.daysSinceEpoch, Self.multiply(index, step)))

        case .months(let step, let anchorDay, let firstStep):
            guard let (month, year) = month(afterSteps: index + firstStep, of: step) else { return nil }
            return try? LocalDay(year: year, month: month, day: min(anchorDay, LocalDay.daysInMonth(month, year: year)))
        case .monthlyPosition(let position, let step, let firstStep):
            guard let (month, year) = month(afterSteps: index + firstStep, of: step) else { return nil }
            return try? position.day(inMonth: month, year: year)

        case .weekdays(let offsets, let weekInterval, let firstWeekStart, let skipped):
            let position = index + skipped
            let weeks = Self.multiply(position / offsets.count, weekInterval)
            let weekStart = Self.add(firstWeekStart, Self.multiply(weeks, 7))
            return LocalDay(daysSinceEpoch: Self.add(weekStart, offsets[position % offsets.count]))
        }
    }

    private func month(afterSteps steps: Int, of step: Int) -> (month: Int, year: Int)? {
        let month = Self.add(start.year * 12 + start.month - 1, Self.multiply(steps, step))
        let year = month / 12
        return year <= 9999 ? (month % 12 + 1, year) : nil
    }

    /// Index of the first occurrence on or after `target`, or nil if there is none.
    func firstIndex(onOrAfter target: LocalDay) -> Int? {
        var index = max(0, lowerEstimate(for: target))
        while let day = day(at: index) {
            if day >= target { return index }
            index += 1
        }
        return nil
    }

    /// The index of `target`, or nil if it is not one of the days.
    func index(of target: LocalDay) -> Int? {
        firstIndex(onOrAfter: target).flatMap { day(at: $0) == target ? $0 : nil }
    }

    func contains(_ target: LocalDay) -> Bool {
        index(of: target) != nil
    }

    /// An index at or slightly before the answer, never after it.
    private func lowerEstimate(for target: LocalDay) -> Int {
        guard target > start else { return 0 }
        switch pattern {
        case .days(let step):
            return (target.daysSinceEpoch - start.daysSinceEpoch) / step
        case .months(let step, _, let firstStep), .monthlyPosition(_, let step, let firstStep):
            let elapsed = (target.year - start.year) * 12 + target.month - start.month
            return elapsed / step - firstStep
        case .weekdays(let offsets, let weekInterval, let firstWeekStart, let skipped):
            let cycle = Self.multiply(weekInterval, 7)
            return (target.daysSinceEpoch - firstWeekStart) / cycle * offsets.count - skipped
        }
    }

    // Saturating arithmetic: an absurd interval ends the sequence instead of crashing.
    private static func multiply(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        return overflow ? .max : value
    }

    private static func add(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : value
    }
}
