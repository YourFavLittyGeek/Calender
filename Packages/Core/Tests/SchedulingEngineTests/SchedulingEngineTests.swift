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

        let slots = engine.availableSlots(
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
        let conflicts = engine.conflicts(for: proposed, events: [event], workBlocks: [block])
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
}
