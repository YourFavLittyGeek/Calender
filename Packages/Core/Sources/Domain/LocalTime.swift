import Foundation

public extension CodingUserInfoKey {
    /// The `TimeZone` in which older data was written. Needed when it holds an instant that stands for a local day, such
    /// as an all-day deadline. Decoding such a value without it throws `DomainError.legacyTimeZoneRequired`, because
    /// the device's own time zone may differ and must not be used unnoticed.
    static let legacyTimeZone = CodingUserInfoKey(rawValue: "domain.legacyTimeZone")!
}

extension Decoder {
    func legacyTimeZone(for field: String) throws -> TimeZone {
        guard let timeZone = userInfo[.legacyTimeZone] as? TimeZone else {
            throw DomainError.legacyTimeZoneRequired(field: field)
        }
        return timeZone
    }
}

/// A Gregorian calendar date with no time or time zone, such as "5 January 2026".
/// Used wherever a day must stay the same day when the user travels. Encoded as `YYYY-MM-DD`.
public struct LocalDay: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Throws `DomainError.invalidLocalDay` unless this is a real date in years 1...9999.
    public init(year: Int, month: Int, day: Int) throws {
        guard (1...9999).contains(year), (1...12).contains(month),
              (1...Self.daysInMonth(month, year: year)).contains(day) else {
            throw DomainError.invalidLocalDay(year: year, month: month, day: day)
        }
        self.init(uncheckedYear: year, month: month, day: day)
    }

    /// The day containing `date` in `timeZone`. Dates outside years 1...9999 are clamped.
    public init(containing date: Date, in timeZone: TimeZone) {
        let seconds = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        let days = (seconds / 86_400).rounded(.down)
        self.init(clampingDaysSinceEpoch: Int(max(-1_000_000, min(days, 4_000_000))))
    }

    /// Returns nil outside years 1...9999.
    public init?(daysSinceEpoch: Int) {
        guard (Self.minimumDayNumber...Self.maximumDayNumber).contains(daysSinceEpoch) else { return nil }
        self.init(clampingDaysSinceEpoch: daysSinceEpoch)
    }

    private init(uncheckedYear year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    // Standard days-to-civil conversion, using years that begin on 1 March so leap days fall last.
    private init(clampingDaysSinceEpoch value: Int) {
        let shifted = min(max(value, Self.minimumDayNumber), Self.maximumDayNumber) + 719_468
        let era = shifted / 146_097
        let dayOfEra = shifted % 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        self.init(
            uncheckedYear: yearOfEra + era * 400 + (month <= 2 ? 1 : 0),
            month: month,
            day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        )
    }

    private static let minimumDayNumber = -719_162 // 0001-01-01
    private static let maximumDayNumber = 2_932_896 // 9999-12-31

    /// Days since 1 January 1970.
    public var daysSinceEpoch: Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear / 400
        let yearOfEra = shiftedYear % 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    public var weekday: Weekday {
        // 1 January 1970 was a Thursday.
        let index = ((daysSinceEpoch + 4) % 7 + 7) % 7
        return Weekday(rawValue: index + 1)!
    }

    /// Moves by whole days, stopping at the limits of the supported range.
    public func adding(days: Int) -> LocalDay {
        let (sum, overflow) = daysSinceEpoch.addingReportingOverflow(days)
        return LocalDay(clampingDaysSinceEpoch: overflow ? (days > 0 ? .max / 2 : .min / 2) : sum)
    }

    /// The first instant of this day in `timeZone`, which is not always midnight.
    public func start(in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Noon always exists on a day that exists; midnight may be skipped by a clock change.
        return calendar.startOfDay(for: LocalDateTime(day: self, uncheckedHour: 12).date(in: timeZone))
    }

    /// A sensible hour for something new on this day: `usual`, or the next full hour if that has already passed today.
    /// Nil when today has no full hour left.
    public func suggestedHour(usual: Int, now: Date, in timeZone: TimeZone) -> Int? {
        guard self == LocalDay(containing: now, in: timeZone) else { return usual }
        let next = LocalDateTime(now, in: timeZone).hour + 1
        return next > 23 ? nil : max(usual, next)
    }

    public static func daysInMonth(_ month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

extension LocalDay: Codable, CustomStringConvertible {
    public var description: String {
        func pad(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected YYYY-MM-DD, got \(text)")
        }
        try self.init(year: year, month: month, day: day)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A wall-clock time on a local day, with no time zone: "9:00 on 5 January 2026", wherever the user is.
public struct LocalDateTime: Codable, Hashable, Comparable, Sendable {
    public let day: LocalDay
    public let hour: Int
    public let minute: Int
    public let second: Int

    public init(day: LocalDay, hour: Int, minute: Int = 0, second: Int = 0) throws {
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            throw DomainError.invalidTimeOfDay(hour: hour, minute: minute, second: second)
        }
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
    }

    /// The wall-clock reading of `date` in `timeZone`, to the second.
    public init(_ date: Date, in timeZone: TimeZone) {
        let day = LocalDay(containing: date, in: timeZone)
        let local = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        let seconds = Int(local - (local / 86_400).rounded(.down) * 86_400)
        self.day = day
        hour = seconds / 3_600
        minute = seconds % 3_600 / 60
        second = seconds % 60
    }

    init(day: LocalDay, uncheckedHour hour: Int) {
        self.day = day
        self.hour = hour
        minute = 0
        second = 0
    }

    /// The same time of day on another day.
    public func on(_ otherDay: LocalDay) -> LocalDateTime {
        LocalDateTime(day: otherDay, copyingTimeFrom: self)
    }

    private init(day: LocalDay, copyingTimeFrom other: LocalDateTime) {
        self.day = day
        hour = other.hour
        minute = other.minute
        second = other.second
    }

    /// The instant this time occurs in `timeZone`. A time skipped by a clock change resolves to a nearby valid
    /// instant; a time that happens twice resolves to one of the two.
    public func date(in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(
            year: day.year, month: day.month, day: day.day, hour: hour, minute: minute, second: second
        )
        return calendar.date(from: components)!
    }

    public static func < (lhs: LocalDateTime, rhs: LocalDateTime) -> Bool {
        (lhs.day, lhs.hour, lhs.minute, lhs.second) < (rhs.day, rhs.hour, rhs.minute, rhs.second)
    }

    private enum CodingKeys: String, CodingKey { case day, hour, minute, second }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            day: container.decode(LocalDay.self, forKey: .day),
            hour: container.decode(Int.self, forKey: .hour),
            minute: container.decode(Int.self, forKey: .minute),
            second: container.decode(Int.self, forKey: .second)
        )
    }
}
