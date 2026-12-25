import Foundation

extension Deadline {
    /// The deadline some days later or earlier. A timed one keeps its time of day, also when the clocks change between.
    public func moved(byDays days: Int, in timeZone: TimeZone) -> Deadline {
        switch due {
        case .day(let day):
            return Deadline(due: .day(day.adding(days: days)), isHard: isHard)
        case .moment(let date):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let moved = calendar.date(byAdding: .day, value: days, to: date) ?? date
            return Deadline(due: .moment(moved), isHard: isHard)
        }
    }

    /// Due at a time of day.
    public static func timed(on day: LocalDay, hour: Int, isHard: Bool = true, in timeZone: TimeZone) -> Deadline {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = day.start(in: timeZone)
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start) ?? start
        return Deadline(due: .moment(date), isHard: isHard)
    }
}

/// The lengths offered when an estimate is stepped through. No estimate comes before the shortest and after the longest.
public enum EstimateSteps {
    public static let all: [TimeInterval] = [15, 30, 45, 60, 90, 120, 180].map { $0 * 60 }

    /// From a length that is not offered, the nearest one in that direction.
    public static func next(after estimate: TimeInterval?) -> TimeInterval? {
        guard let estimate else { return all.first }
        return all.first { $0 > estimate }
    }

    public static func previous(before estimate: TimeInterval?) -> TimeInterval? {
        guard let estimate else { return all.last }
        return all.last { $0 < estimate }
    }
}

extension LocalDay {
    /// The day that "Tomorrow" meant when it was tapped, for a tap that may be carried out days later. Never a day that
    /// is over by then: that would only make the task late, so it becomes `today`.
    public static func tomorrow(tappedAt date: Date, carriedOutOn today: LocalDay, in timeZone: TimeZone) -> LocalDay {
        max(LocalDay(containing: date, in: timeZone).adding(days: 1), today)
    }
}
