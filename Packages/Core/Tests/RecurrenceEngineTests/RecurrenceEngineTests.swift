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

    func testSkippedAndRescheduledExceptionsAvoidDuplicates() throws {
        let cal = makeUTC()
        let engine = RecurrenceEngine(calendar: cal)
        let start = date(2026, 3, 1, calendar: cal)
        let end = date(2026, 3, 5, 23, 59, calendar: cal)
        let ownerID = UUID()

        let exceptions = [
            RecurrenceException(ownerID: ownerID, originalDate: date(2026, 3, 2, calendar: cal), kind: .skipped),
            RecurrenceException(ownerID: ownerID, originalDate: date(2026, 3, 3, calendar: cal), kind: .rescheduled, overrideDate: date(2026, 3, 4, 15, 0, calendar: cal))
        ]

        let rule = RecurrenceRule(frequency: .daily, interval: 1)
        let occs = try engine.occurrences(
            for: rule,
            startDate: start,
            within: DateInterval(start: start, end: end),
            exceptions: exceptions
        )

        let days = occs.map { cal.component(.day, from: $0.effectiveDate) }
        // Day 2 skipped; day 3 rescheduled onto day 4 (deduplicated against natural day 4)
        XCTAssertEqual(days, [1, 4, 5])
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
            ]
        )

        let streak = try engine.currentStreak(for: routine, asOf: date(2026, 5, 4, 23, 0, calendar: cal))
        XCTAssertEqual(streak, 2)
    }
}
