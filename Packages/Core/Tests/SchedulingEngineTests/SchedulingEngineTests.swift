import XCTest
@testable import Domain
@testable import SchedulingEngine

final class SchedulingEngineTests: XCTestCase {
    private func makeUTC() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testAvailableSlotsRespectWorkingHoursAndBusyIntervals() throws {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let dayStart = date(2026, 1, 5, 0, 0, calendar: cal) // Monday
        let dayEnd = date(2026, 1, 5, 23, 59, calendar: cal)
        let range = DateInterval(start: dayStart, end: dayEnd)

        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(),
            provider: .appleEventKit,
            title: "Standup",
            startDate: date(2026, 1, 5, 10, 0, calendar: cal),
            endDate: date(2026, 1, 5, 11, 0, calendar: cal)
        )
        let block = try ScheduledWorkBlock(
            title: "Deep Work",
            startDate: date(2026, 1, 5, 14, 0, calendar: cal),
            endDate: date(2026, 1, 5, 15, 30, calendar: cal)
        )

        let slots = try engine.availableSlots(
            within: range,
            workingHours: WorkingHoursRule.defaultMondayToFriday,
            events: [event],
            workBlocks: [block],
            minimumDuration: 1800
        )

        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(slots[0].start, date(2026, 1, 5, 9, 0, calendar: cal))
        XCTAssertEqual(slots[0].end, date(2026, 1, 5, 10, 0, calendar: cal))
        XCTAssertEqual(slots[1].start, date(2026, 1, 5, 11, 0, calendar: cal))
        XCTAssertEqual(slots[1].end, date(2026, 1, 5, 14, 0, calendar: cal))
        XCTAssertEqual(slots[2].start, date(2026, 1, 5, 15, 30, calendar: cal))
        XCTAssertEqual(slots[2].end, date(2026, 1, 5, 17, 0, calendar: cal))
    }

    func testConflictDetectionReportsOverlappingEventsAndBlocks() throws {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(),
            provider: .appleEventKit,
            title: "Dentist",
            startDate: date(2026, 1, 5, 11, 0, calendar: cal),
            endDate: date(2026, 1, 5, 12, 0, calendar: cal)
        )
        let block = try ScheduledWorkBlock(
            title: "Write Draft",
            startDate: date(2026, 1, 5, 11, 30, calendar: cal),
            endDate: date(2026, 1, 5, 12, 30, calendar: cal)
        )

        let proposed = DateInterval(
            start: date(2026, 1, 5, 11, 15, calendar: cal),
            end: date(2026, 1, 5, 11, 45, calendar: cal)
        )
        let conflicts = try engine.conflicts(for: proposed, events: [event], workBlocks: [block])
        XCTAssertEqual(conflicts.count, 2)
    }

    func testSuggestSlotsProducesSuggestionsWithoutMutatingInputs() throws {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let range = DateInterval(
            start: date(2026, 1, 5, 9, 0, calendar: cal),
            end: date(2026, 1, 5, 12, 0, calendar: cal)
        )
        let suggestions = try engine.suggestSlots(
            duration: 3600,
            within: range,
            workingHours: WorkingHoursRule.defaultMondayToFriday,
            events: [],
            workBlocks: [],
            maxSuggestions: 2
        )
        XCTAssertEqual(suggestions.count, 2)
        XCTAssertFalse(suggestions[0].hasConflicts)
    }

    func testWeekendIsExcludedUnderDefaultWorkingHours() {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let range = DateInterval(
            start: date(2026, 1, 3, 0, 0, calendar: cal), // Saturday
            end: date(2026, 1, 4, 23, 59, calendar: cal) // Sunday
        )
        let windows = engine.workingWindows(within: range, rules: WorkingHoursRule.defaultMondayToFriday)
        XCTAssertTrue(windows.isEmpty)
    }

    func testWorkingWindowEndingAtMidnight() throws {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let rule = try WorkingHoursRule(weekday: .monday, isWorkingDay: true, startMinutes: 22 * 60, endMinutes: 1440)
        let range = DateInterval(
            start: date(2026, 1, 5, 0, 0, calendar: cal),
            end: date(2026, 1, 6, 6, 0, calendar: cal)
        )
        let windows = engine.workingWindows(within: range, rules: [rule])
        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(windows[0].start, date(2026, 1, 5, 22, 0, calendar: cal))
        XCTAssertEqual(windows[0].end, date(2026, 1, 6, 0, 0, calendar: cal))
    }

    func testMidnightSpanningEventAndOverlappingWorkBlocksMerge() throws {
        let cal = makeUTC()
        let engine = SchedulingEngine(calendar: cal)
        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(),
            provider: .appleEventKit,
            title: "Late Call",
            startDate: date(2026, 1, 5, 23, 0, calendar: cal),
            endDate: date(2026, 1, 6, 1, 0, calendar: cal)
        )
        let block1 = try ScheduledWorkBlock(
            title: "Block A",
            startDate: date(2026, 1, 5, 22, 30, calendar: cal),
            endDate: date(2026, 1, 5, 23, 30, calendar: cal)
        )
        let block2 = try ScheduledWorkBlock(
            title: "Block B",
            startDate: date(2026, 1, 6, 0, 30, calendar: cal),
            endDate: date(2026, 1, 6, 2, 0, calendar: cal)
        )
        let range = DateInterval(
            start: date(2026, 1, 5, 22, 0, calendar: cal),
            end: date(2026, 1, 6, 3, 0, calendar: cal)
        )
        let merged = try engine.busyIntervals(within: range, events: [event], workBlocks: [block1, block2])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].start, date(2026, 1, 5, 22, 30, calendar: cal))
        XCTAssertEqual(merged[0].end, date(2026, 1, 6, 2, 0, calendar: cal))
    }
}
