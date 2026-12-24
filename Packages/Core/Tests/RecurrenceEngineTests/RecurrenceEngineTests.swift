import XCTest
@testable import Domain
@testable import RecurrenceEngine

final class RecurrenceEngineTests: XCTestCase {
    private func makeUTC() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testMonthlyAnchorHandlesMonthEndAndLeapYear() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2024, 1, 31, calendar: cal) // 2024 is a leap year
        let end = date(2024, 4, 30, 23, 59, calendar: cal)
        let rule = RecurrenceRule(frequency: .monthly, interval: 1, anchorDayOfMonth: 31)

        let occs = try engine.occurrences(for: rule, startDate: start, within: DateInterval(start: start, end: end))
        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        XCTAssertEqual(days, [31, 29, 31, 30])
    }

    func testOccurrenceLimitAndEndDate() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2026, 1, 1, calendar: cal)
        let end = date(2026, 12, 31, calendar: cal)
        let rule = RecurrenceRule(frequency: .everyXDays, interval: 3, occurrenceLimit: 4)

        let occs = try engine.occurrences(for: rule, startDate: start, within: DateInterval(start: start, end: end))
        XCTAssertEqual(occs.count, 4)
        XCTAssertEqual(cal.component(.day, from: occs[3].effectiveDate), 10)
    }

    func testSkippedOccurrenceIsOmittedAndMovedOccurrenceKeepsBoth() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2026, 3, 1, calendar: cal)
        let end = date(2026, 3, 5, 23, 59, calendar: cal)
        let ownerID = UUID()

        let exceptions = [
            RecurrenceException(ownerID: ownerID, originalDate: date(2026, 3, 2, calendar: cal), kind: .skipped, timeZone: cal.timeZone),
            RecurrenceException(ownerID: ownerID, originalDate: date(2026, 3, 3, calendar: cal), kind: .rescheduled, overrideDate: date(2026, 3, 4, 15, 0, calendar: cal), timeZone: cal.timeZone)
        ]

        let rule = RecurrenceRule(frequency: .daily, interval: 1)
        let occs = try engine.occurrences(
            for: rule,
            startDate: start,
            within: DateInterval(start: start, end: end),
            exceptions: exceptions
        )

        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        // Day 2 skipped; day 3 moved onto day 4, which keeps its own occurrence.
        XCTAssertEqual(days, [1, 4, 4, 5])
        XCTAssertEqual(occs.map(\.id.originalDay.day), [1, 4, 3, 5])
        XCTAssertEqual(occs.map(\.isRescheduled), [false, false, true, false])
    }

    func testDSTTransitionPreservesLocalWallClockHour() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let engine = RecurrenceEngine(calendar: cal)

        // Spring forward in America/New_York: 2026-03-08 02:00 -> 03:00
        let start = date(2026, 3, 7, 9, 0, calendar: cal)
        let end = date(2026, 3, 9, 23, 59, calendar: cal)
        let rule = RecurrenceRule(frequency: .daily, interval: 1)

        let occs = try engine.occurrences(for: rule, startDate: start, within: DateInterval(start: start, end: end))
        XCTAssertEqual(occs.count, 3)
        for occ in occs {
            XCTAssertEqual(cal.component(.hour, from: occ.effectiveDate), 9)
        }
    }

    func testRoutineStreakCalculation() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2026, 5, 1, calendar: cal)
        let routine = try Routine(
            title: "Morning Walk",
            recurrenceRule: RecurrenceRule(frequency: .daily, interval: 1),
            estimatedDuration: 1800,
            startDate: start,
            completionHistory: [
                date(2026, 5, 1, calendar: cal),
                date(2026, 5, 3, calendar: cal),
                date(2026, 5, 4, calendar: cal)
            ],
            timeZone: cal.timeZone
        )

        let streak = try engine.currentStreak(for: routine, asOf: date(2026, 5, 4, 23, 0, calendar: cal))
        XCTAssertEqual(streak, 2)
    }

    func testSelectedWeekdaysAlignsToMondayWeekStartWithMidweekStart() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal, firstWeekday: .monday)
        // Start Wednesday Jan 7, 2026 (Week 0: Mon Jan 5 - Sun Jan 11). Interval 2 weeks.
        // Next matching week is Week 2: Mon Jan 19 - Sun Jan 25.
        let start = date(2026, 1, 7, calendar: cal)
        let end = date(2026, 1, 26, 23, 59, calendar: cal)
        let rule = RecurrenceRule(frequency: .selectedWeekdays, interval: 2, weekdays: [.monday, .wednesday])

        let occs = try engine.occurrences(for: rule, startDate: start, within: DateInterval(start: start, end: end))
        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        XCTAssertEqual(days, [7, 19, 21])
    }

    func testSelectedWeekdaysAlignsToSundayWeekStart() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal, firstWeekday: .sunday)
        // Start Wednesday Jan 7, 2026 (Week 0: Sun Jan 4 - Sat Jan 10). Interval 2 weeks.
        // Week 2: Sun Jan 18 - Sat Jan 24.
        let start = date(2026, 1, 7, calendar: cal)
        let end = date(2026, 1, 25, 23, 59, calendar: cal)
        let rule = RecurrenceRule(frequency: .selectedWeekdays, interval: 2, weekdays: [.sunday, .wednesday])

        let occs = try engine.occurrences(for: rule, startDate: start, within: DateInterval(start: start, end: end))
        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        XCTAssertEqual(days, [7, 18, 21])
    }

    func testSkippedOccurrencesCountTowardOccurrenceLimit() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2026, 4, 1, calendar: cal)
        let end = date(2026, 4, 10, 23, 59, calendar: cal)
        let ownerID = UUID()
        let rule = RecurrenceRule(frequency: .daily, interval: 1, occurrenceLimit: 3)
        let exceptions = [
            RecurrenceException(ownerID: ownerID, originalDate: date(2026, 4, 2, calendar: cal), kind: .skipped, timeZone: cal.timeZone)
        ]

        let occs = try engine.occurrences(
            for: rule,
            startDate: start,
            within: DateInterval(start: start, end: end),
            exceptions: exceptions
        )
        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        // RFC 5545 COUNT semantics: day 1 (count 1), day 2 skipped (count 2), day 3 (count 3)
        XCTAssertEqual(days, [1, 3])
    }
}
