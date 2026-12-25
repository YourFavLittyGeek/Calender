/// Which one of a weekday's occurrences in a month.
public enum WeekdayOrdinal: String, Codable, CaseIterable, Sendable {
    case first, second, third, fourth, last
}

/// A day described by its place in the month, for monthly, quarterly and yearly rules.
public enum MonthlyPosition: Hashable, Sendable {
    /// Such as the first Monday, or the last Friday.
    case weekday(WeekdayOrdinal, Weekday)
    /// The 28th, 29th, 30th or 31st.
    case lastDay
    /// The last Monday-to-Friday day. Knows nothing about public holidays.
    case lastBusinessDay

    /// The day in this month. Every position exists in every month.
    public func day(inMonth month: Int, year: Int) throws -> LocalDay {
        let last = try LocalDay(year: year, month: month, day: LocalDay.daysInMonth(month, year: year))
        switch self {
        case .lastDay:
            return last
        case .lastBusinessDay:
            return last.adding(days: last.weekday == .sunday ? -2 : last.weekday == .saturday ? -1 : 0)
        case .weekday(.last, let weekday):
            return last.adding(days: -((last.weekday.rawValue - weekday.rawValue + 7) % 7))
        case .weekday(let ordinal, let weekday):
            let first = try LocalDay(year: year, month: month, day: 1)
            let weeks = WeekdayOrdinal.allCases.firstIndex(of: ordinal)!
            return first.adding(days: (weekday.rawValue - first.weekday.rawValue + 7) % 7 + 7 * weeks)
        }
    }
}

extension MonthlyPosition: Codable {
    private enum CodingKeys: String, CodingKey { case kind, ordinal, weekday }
    private enum Kind: String, Codable { case weekday, lastDay, lastBusinessDay }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .weekday:
            self = .weekday(
                try container.decode(WeekdayOrdinal.self, forKey: .ordinal), try container.decode(Weekday.self, forKey: .weekday)
            )
        case .lastDay: self = .lastDay
        case .lastBusinessDay: self = .lastBusinessDay
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .weekday(let ordinal, let weekday):
            try container.encode(Kind.weekday, forKey: .kind)
            try container.encode(ordinal, forKey: .ordinal)
            try container.encode(weekday, forKey: .weekday)
        case .lastDay: try container.encode(Kind.lastDay, forKey: .kind)
        case .lastBusinessDay: try container.encode(Kind.lastBusinessDay, forKey: .kind)
        }
    }
}
