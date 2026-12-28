import Foundation
import Domain

/// "every Monday and Thursday", "every other week", "on the 5th of every month".
struct AssistantRepetition: Equatable {
    var rule: RecurrenceRule
    /// The words for it, and what else was said: a time, or a first day.
    let phrase: String
    let rest: String

    private static let weekday = "(?:mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?s?"
    private static let weekdays = weekday + "(?:\\s*(?:,\\s*and|,|and|&)\\s*(?:(?:every|on)\\s+)?" + weekday + "\\b)*"
    private static let ordinals: [String: WeekdayOrdinal] = ["first": .first, "second": .second, "third": .third, "fourth": .fourth, "last": .last]

    /// Nil if nothing in the words repeats.
    init?(_ text: String) {
        func match(_ pattern: String) -> [String]? { AssistantReader.matches(pattern, text) }
        let rule: RecurrenceRule, found: [String]
        var part = ""
        if let words = match(#"\b(?:on )?the (first|second|third|fourth|last) (day|weekday|"# + Self.weekday + #") of (?:every|each) month\b"#) {
            found = words
            let position: MonthlyPosition
            switch words[2].lowercased() {
            case "day" where words[1].lowercased() == "last": position = .lastDay
            case "weekday" where words[1].lowercased() == "last": position = .lastBusinessDay
            case "day" where words[1].lowercased() == "first":
                self.init(rule: RecurrenceRule(frequency: .monthly, anchorDayOfMonth: 1), words[0], text)
                return
            default:
                guard let day = Self.days(words[2]).first, let ordinal = Self.ordinals[words[1].lowercased()] else { return nil }
                position = .weekday(ordinal, day)
            }
            rule = RecurrenceRule(frequency: .monthly, monthlyPosition: position)
        } else if let words = match(#"\b(?:on )?the (\d{1,2})(?:st|nd|rd|th)? (?:of|day of) (?:every|each) month\b"#)
            ?? match(#"\b(?:(?:every|each) month|monthly) on (?:the |day )?(\d{1,2})(?:st|nd|rd|th)?\b(?!:|\s*[ap]m)"#) {
            guard let day = Int(words[1]), (1...31).contains(day) else { return nil }
            found = words
            rule = RecurrenceRule(frequency: .monthly, anchorDayOfMonth: day)
        } else if let words = match(
            #"\b(?:every|each)\s+(?:(other|second|\d{1,2})\s+)?(weekdays?|(?:working|week|work) ?days?|weekends?|days?|weeks?|months?|quarters?|years?|mornings?|afternoons?|evenings?|nights?|"#
                + Self.weekdays + #")\b(?:\s+(morning|afternoon|evening|night)\b)?"#
        ) {
            found = words
            let every = Int(words[1]) ?? (words[1].isEmpty ? 1 : 2)
            guard every > 0 else { return nil }
            part = words[3]
            let unit = words[2].lowercased()
            switch unit {
            case _ where unit.hasPrefix("weekday") || unit.hasPrefix("work") || unit.hasPrefix("week day"):
                rule = RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])
            case _ where unit.hasPrefix("weekend"): rule = RecurrenceRule(frequency: .selectedWeekdays, interval: every, weekdays: [.saturday, .sunday])
            case "day", "days": rule = Self.daily(every)
            case "week", "weeks": rule = RecurrenceRule(frequency: .weekly, interval: every)
            case "month", "months": rule = RecurrenceRule(frequency: .monthly, interval: every)
            case "quarter", "quarters": rule = RecurrenceRule(frequency: .quarterly, interval: every)
            case "year", "years": rule = RecurrenceRule(frequency: .yearly, interval: every)
            case "morning", "mornings", "afternoon", "afternoons", "evening", "evenings", "night", "nights":
                rule = Self.daily(every)
                part = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
            default: rule = RecurrenceRule(frequency: .selectedWeekdays, interval: every, weekdays: Self.days(unit))
            }
        } else if let words = match("\\bweekly on (\(Self.weekdays))\\b")
            ?? match(#"\bon ((?:mon|tues|wednes|thurs|fri|satur|sun)days(?:\s*(?:,\s*and|,|and|&)\s*(?:on )?(?:mon|tues|wednes|thurs|fri|satur|sun)days)*)\b"#) {
            found = words
            rule = RecurrenceRule(frequency: .selectedWeekdays, weekdays: Self.days(words[1]))
        } else if let words = match(#"\b(daily|weekly|monthly|yearly|annually)\b(?=\s*$|\s+(?:at|from|starting|beginning|until|in)\b)"#) {
            // "The weekly report" is only a name.
            found = words
            rule = switch words[1].lowercased() {
            case "daily": Self.daily(1)
            case "weekly": RecurrenceRule(frequency: .weekly)
            case "monthly": RecurrenceRule(frequency: .monthly)
            default: RecurrenceRule(frequency: .yearly)
            }
        } else {
            return nil
        }
        self.init(rule: rule, found[0], text, part: part)
    }

    private init(rule: RecurrenceRule, _ phrase: String, _ text: String, part: String = "") {
        self.rule = rule
        self.phrase = phrase.trimmingCharacters(in: .whitespaces)
        // "Every morning at 7" keeps its morning, which tells which 7 it is.
        rest = text.replacingOccurrences(of: phrase, with: part.isEmpty ? " " : " in the \(part.lowercased()) ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func daily(_ every: Int) -> RecurrenceRule {
        every == 1 ? RecurrenceRule(frequency: .daily) : RecurrenceRule(frequency: .everyXDays, interval: every)
    }

    private static func days(_ words: String) -> Set<Weekday> {
        let starts: [(String, Weekday)] = [
            ("mon", .monday), ("tue", .tuesday), ("wed", .wednesday), ("thu", .thursday), ("fri", .friday), ("sat", .saturday), ("sun", .sunday)
        ]
        return Set(words.lowercased().split { !$0.isLetter }.compactMap { word in starts.first { word.hasPrefix($0.0) }?.1 })
    }

    /// The first day of it, from `day` on.
    func firstDay(from day: LocalDay) -> LocalDay {
        (0..<62).lazy.map { day.adding(days: $0) }.first(where: isFirst) ?? day
    }

    private func isFirst(_ day: LocalDay) -> Bool {
        if let weekdays = rule.weekdays { return weekdays.contains(day.weekday) }
        let isLast = day.adding(days: 1).month != day.month
        if let anchor = rule.anchorDayOfMonth { return day.day == anchor || isLast && day.day < anchor }
        switch rule.monthlyPosition {
        case nil: return true
        case .lastDay: return isLast
        case .lastBusinessDay:
            guard ![.saturday, .sunday].contains(day.weekday) else { return false }
            return isLast || day.weekday == .friday && day.adding(days: 3).month != day.month
        case .weekday(let ordinal, let weekday):
            guard day.weekday == weekday else { return false }
            return switch ordinal {
            case .first: day.day <= 7
            case .second: (8...14).contains(day.day)
            case .third: (15...21).contains(day.day)
            case .fourth: (22...28).contains(day.day)
            case .last: day.adding(days: 7).month != day.month
            }
        }
    }
}
