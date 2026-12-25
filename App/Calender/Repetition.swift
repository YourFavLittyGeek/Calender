import Foundation
import Domain

/// A schedule while it is being entered.
struct ScheduleDraft: Equatable {
    enum MonthDay: Hashable, CaseIterable {
        /// The same number as the first day.
        case sameDay
        /// The same weekday in the same week, such as the second Tuesday.
        case sameWeekday
        case lastDay
        case lastBusinessDay
    }

    enum End: Hashable, CaseIterable { case never, onDay, afterTimes }

    /// Without `custom`, which no version can calculate yet.
    static let frequencies: [RecurrenceFrequency] = [.daily, .selectedWeekdays, .weekly, .monthly, .quarterly, .yearly]

    var frequency = RecurrenceFrequency.daily
    var interval = 1
    var weekdays: Set<Weekday> = []
    var monthDay = MonthDay.sameDay
    /// The first time. In an existing schedule, when the new one begins.
    var first: LocalDateTime
    var end = End.never
    var lastDay: LocalDay
    var times = 10
    /// The number that a day such as the 31st goes back to after a short month. Nil until the first day is changed.
    private var anchor: Int?

    init(first: LocalDateTime) {
        self.first = first
        lastDay = first.day.adding(days: 30)
        weekdays = [first.day.weekday]
    }

    /// The present schedule, to begin again on `day`. Nil if it cannot be shown in a form.
    init?(_ plan: RecurrencePlan, from day: LocalDay) {
        let rule = plan.rule
        self.init(first: plan.start.on(day))
        frequency = rule.frequency == .everyXDays ? .daily : rule.frequency
        guard Self.frequencies.contains(frequency) else { return nil }
        interval = rule.interval
        weekdays = rule.weekdays ?? [frequency == .weekly ? plan.start.day.weekday : day.weekday]
        // "Weekly" follows the weekday of its first day, which the new first day may not have.
        if frequency == .weekly { frequency = .selectedWeekdays }
        switch rule.monthlyPosition {
        case .lastDay: monthDay = .lastDay
        case .lastBusinessDay: monthDay = .lastBusinessDay
        case .weekday(let ordinal, let weekday):
            monthDay = .sameWeekday
            first = plan.start.on(Self.next(plan, from: day) { try MonthlyPosition.weekday(ordinal, weekday).day(inMonth: $1, year: $0) })
        case nil:
            guard [.monthly, .quarterly, .yearly].contains(frequency) else { break }
            let wanted = rule.anchorDayOfMonth ?? plan.start.day.day
            anchor = wanted
            first = plan.start.on(Self.next(plan, from: day) { year, month in
                try LocalDay(year: year, month: month, day: min(wanted, LocalDay.daysInMonth(month, year: year)))
            })
        }
        switch rule.end {
        case .onDay(let day): (end, lastDay) = (.onDay, day)
        case .legacyInstant(let date): (end, lastDay) = (.onDay, LocalDay(containing: date, in: .current))
        case nil: break
        }
    }

    /// The first day from `day` on in a month that the old schedule uses, so that a yearly date stays the same date.
    private static func next(_ plan: RecurrencePlan, from day: LocalDay, _ place: (Int, Int) throws -> LocalDay) -> LocalDay {
        let months = switch plan.rule.frequency {
        case .yearly: 12
        case .quarterly: 3
        default: 1
        }
        let step = months * plan.rule.interval
        let start = plan.start.day.year * 12 + plan.start.day.month - 1
        var month = day.year * 12 + day.month - 1
        month += ((start - month) % step + step) % step
        for candidate in [month, month + step] {
            if let found = try? place(candidate / 12, candidate % 12 + 1), found >= day { return found }
        }
        return day
    }

    mutating func setFirst(_ value: LocalDateTime) {
        if value.day != first.day { anchor = nil }
        // As long as only the day of the first time was chosen, it goes along.
        if weekdays == [first.day.weekday] { weekdays = [value.day.weekday] }
        first = value
    }

    /// - Parameter keepsLimit: A change continues the series, and with it the number of times. It cannot be chosen again.
    func rule(keepsLimit: Bool = false) -> RecurrenceRule {
        var rule = RecurrenceRule(frequency: frequency, interval: interval)
        switch frequency {
        case .selectedWeekdays: rule.weekdays = weekdays
        case .monthly, .quarterly, .yearly:
            switch monthDay {
            case .sameDay: rule.anchorDayOfMonth = anchor ?? first.day.day
            case .sameWeekday: rule.monthlyPosition = Self.position(of: first.day)
            case .lastDay: rule.monthlyPosition = .lastDay
            case .lastBusinessDay: rule.monthlyPosition = .lastBusinessDay
            }
        default: break
        }
        switch end {
        case .never: break
        case .onDay: rule.end = .onDay(lastDay)
        case .afterTimes: if !keepsLimit { rule.occurrenceLimit = times }
        }
        return rule
    }

    /// The fifth of a weekday is the last one, because not every month has five.
    static func position(of day: LocalDay) -> MonthlyPosition {
        .weekday([.first, .second, .third, .fourth, .last][(day.day - 1) / 7], day.weekday)
    }
}

// MARK: - In words

extension RecurrencePlan {
    /// Such as "Every Monday and Thursday at 18:00".
    var text: String { "\(rule.text(first: start.day)) at \(start.timeText)\(rule.endText)" }
}

extension RecurrenceRule {
    func text(first: LocalDay) -> String {
        func every(_ one: String, _ many: String) -> String { interval == 1 ? "Every \(one)" : "Every \(interval) \(many)" }
        switch frequency {
        case .daily, .everyXDays: return every("day", "days")
        case .weekly: return interval == 1 ? "Every \(first.weekday.name)" : "Every \(interval) weeks on \(first.weekday.name)"
        case .selectedWeekdays:
            let days = Weekday.inOrder.filter { weekdays?.contains($0) ?? false }
            if interval == 1 {
                if days.count == 7 { return "Every day" }
                if days == Weekday.inOrder.filter({ $0 != .saturday && $0 != .sunday }) { return "Every weekday" }
            }
            let names = days.map(\.name).formatted(.list(type: .and))
            return interval == 1 ? "Every \(names)" : "Every \(interval) weeks on \(names)"
        case .monthly: return "\(every("month", "months")) on \(dayText(first))"
        case .quarterly: return "\(every("quarter", "quarters")) on \(dayText(first))"
        case .yearly:
            let month = Calendar.current.monthSymbols[first.month - 1]
            return "\(every("year", "years")) in \(month) on \(dayText(first))"
        case .custom: return "In a way this version cannot calculate"
        }
    }

    private func dayText(_ first: LocalDay) -> String {
        switch monthlyPosition {
        case .lastDay: return "the last day"
        case .lastBusinessDay: return "the last working day"
        case .weekday(let ordinal, let weekday): return "the \(ordinal.rawValue) \(weekday.name)"
        case nil: return "day \(anchorDayOfMonth ?? first.day)"
        }
    }

    fileprivate var endText: String {
        var text = ""
        if case .onDay(let day) = end { text += ", until \(day.text)" }
        if let occurrenceLimit { text += occurrenceLimit == 1 ? ", once" : ", \(occurrenceLimit) times" }
        return text
    }
}

extension Weekday {
    var name: String { Calendar.current.weekdaySymbols[rawValue - 1] }

    /// As a week is written where the user lives.
    static var inOrder: [Weekday] {
        let first = Calendar.current.firstWeekday
        return allCases.sorted { ($0.rawValue - first + 7) % 7 < ($1.rawValue - first + 7) % 7 }
    }
}

extension LocalDateTime {
    var timeText: String { date(in: .current).formatted(date: .omitted, time: .shortened) }
    var text: String { date(in: .current).formatted(date: .abbreviated, time: .shortened) }
}
