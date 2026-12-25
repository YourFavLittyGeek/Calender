import XCTest
@testable import Domain
@testable import RecurrenceEngine
@testable import SchedulingEngine

/// Defects E1 to E7 from the audit. The previous commit has the same scenarios written against the old API, all failing.
final class DataShapeDefectTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }
    private func day(_ month: Int, _ day: Int) throws -> LocalDay { try LocalDay(year: 2026, month: month, day: day) }
    private func instant(_ day: LocalDay, _ hour: Int, _ zone: String = "UTC") throws -> Date {
        try LocalDateTime(day: day, hour: hour).date(in: TimeZone(identifier: zone)!)
    }

    func testE1ChangingAScheduleKeepsHistory() throws {
        var routine = try Routine(title: "R", recurrenceRule: .init(frequency: .weekly), start: LocalDateTime(day: day(1, 5), hour: 9))
        for week in 0..<10 { try routine.completeOccurrence(on: day(1, 5).adding(days: 7 * week), today: day(1, 5).adding(days: 7 * week), at: Date()) }
        let tuesdays = RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.tuesday])
        try routine.changeSchedule(to: tuesdays, start: LocalDateTime(day: day(3, 10), hour: 9), today: day(3, 10), at: Date())
        let engine = RecurrenceEngine(calendar: calendar("UTC"))
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: instant(day(3, 10), 12)), 10)
        let history = try engine.occurrences(for: routine, within: DateInterval(start: instant(day(1, 1), 0), end: instant(day(3, 10), 0)))
        XCTAssertEqual(history.filter(\.isCompleted).count, 10)
    }

    func testE2PausedDaysAreNeutral() throws {
        var routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: LocalDateTime(day: day(1, 1), hour: 9))
        for number in 1...10 { try routine.completeOccurrence(on: day(1, number), today: day(1, number), at: Date()) }
        try routine.pause(from: day(1, 11), today: day(1, 11), at: Date())
        let engine = RecurrenceEngine(calendar: calendar("UTC"))
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: instant(day(1, 14), 12)), 10)
        try routine.resume(on: day(1, 18), today: day(1, 18), at: Date())
        for number in 18...20 { try routine.completeOccurrence(on: day(1, number), today: day(1, number), at: Date()) }
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: instant(day(1, 20), 12)), 13)
    }

    func testE3CompletingARepeatingTaskDoesNotLeaveADoneTaskWithOpenOccurrences() throws {
        var task = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily), recurrenceStart: LocalDateTime(day: day(1, 5), hour: 9))
        XCTAssertThrowsError(try task.complete(at: instant(day(1, 5), 10), today: day(1, 5))) {
            XCTAssertEqual($0 as? DomainError, .cannotCompleteRepeatingTask(taskID: task.id))
        }
        try task.completeOccurrence(on: day(1, 5), today: day(1, 5), at: instant(day(1, 5), 10))
        let open = try RecurrenceEngine(calendar: calendar("UTC"))
            .occurrences(for: task, within: DateInterval(start: instant(day(1, 6), 0), duration: 7 * 86_400)).filter { !$0.isCompleted }
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(open.count, 7)
    }

    func testE4MilestoneDayDoesNotMove() throws {
        let milestone = try Milestone(projectID: UUID(), title: "M", targetDay: day(3, 10))
        let encoded = String(decoding: try JSONEncoder().encode(milestone), as: UTF8.self)
        XCTAssertTrue(encoded.contains(#""targetDay":"2026-03-10""#))
    }

    func testE5AllDayEventBlocksItsOwnDay() throws {
        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "Holiday",
            timing: .allDay(first: day(1, 6), last: day(1, 6))
        )
        let engine = SchedulingEngine(calendar: calendar("America/New_York"))
        let range = DateInterval(start: try instant(day(1, 5), 0, "America/New_York"), end: try instant(day(1, 7), 0, "America/New_York"))
        let free = try engine.availableSlots(within: range, workingHours: WorkingHoursRule.defaultMondayToFriday, events: [event], workBlocks: [])
        XCTAssertEqual(free.map { LocalDay(containing: $0.start, in: engine.calendar.timeZone) }, try [day(1, 5)])
        XCTAssertEqual(free.map { $0.duration }, [TimeInterval(8 * 3_600)])
    }

    func testE6ArchivingAProjectKeepsItsCompletion() throws {
        var project = try Project(title: "P", status: .completed)
        project.archive(at: Date())
        XCTAssertTrue(project.isArchived)
        XCTAssertEqual(project.status, .completed)
    }

    func testE7InvalidBlockDoesNotStopTheProcess() throws {
        var block = try ScheduledWorkBlock(title: "B", startDate: instant(day(1, 5), 9), endDate: instant(day(1, 5), 10))
        block.startDate = try instant(day(1, 5), 11)
        let proposed = DateInterval(start: try instant(day(1, 5), 9), duration: 3_600)
        let engine = SchedulingEngine(calendar: calendar("UTC"))
        let expected = DomainError.invalidDateRange(start: block.startDate, end: block.endDate)
        XCTAssertThrowsError(try engine.conflicts(for: proposed, events: [], workBlocks: [block])) {
            XCTAssertEqual($0 as? DomainError, expected)
        }
        XCTAssertThrowsError(try engine.busyIntervals(within: proposed, events: [], workBlocks: [block]))
        block.deletedAt = Date()
        XCTAssertEqual(try engine.conflicts(for: proposed, events: [], workBlocks: [block]), [])
    }

    // MARK: More invalid input

    func testInvalidTimesAreReportedForEveryQuery() throws {
        let start = try instant(day(1, 5), 9)
        let range = DateInterval(start: start, duration: 86_400)
        let engine = SchedulingEngine(calendar: calendar("UTC"))
        let hours = WorkingHoursRule.defaultMondayToFriday
        func event(_ timing: CalendarEventSnapshot.Timing) throws -> CalendarEventSnapshot {
            var event = try CalendarEventSnapshot(
                calendarSourceID: UUID(), provider: .appleEventKit, title: "E", startDate: start, endDate: start
            )
            event.timing = timing
            return event
        }
        let nan = Date(timeIntervalSinceReferenceDate: .nan)
        for timing in try [
            CalendarEventSnapshot.Timing.timed(start: start, end: start - 1), .timed(start: nan, end: start),
            .timed(start: start, end: nan), .allDay(first: day(1, 6), last: day(1, 5))
        ] {
            let events = [try event(timing)]
            XCTAssertThrowsError(try engine.busyIntervals(within: range, events: events, workBlocks: []))
            XCTAssertThrowsError(try engine.conflicts(for: range, events: events, workBlocks: []))
            XCTAssertThrowsError(try engine.availableSlots(within: range, workingHours: hours, events: events, workBlocks: []))
        }
        for duration in [0, -1, .nan, 1e-12] {
            XCTAssertThrowsError(try engine.suggestSlots(
                duration: duration, within: range, workingHours: hours, events: [], workBlocks: [], maxSuggestions: .max
            ), "\(duration)")
        }
    }

    func testAllDayEventCoversWholeLocalDaysAcrossClockChanges() throws {
        // Both days on which New York changes its clocks, and Santiago, where a change skips midnight.
        for (zone, month, number, hours) in [
            ("America/New_York", 3, 8, 23.0), ("America/New_York", 11, 1, 25), ("America/Santiago", 9, 6, 23), ("UTC", 3, 8, 24)
        ] {
            let event = try CalendarEventSnapshot(
                calendarSourceID: UUID(), provider: .appleEventKit, title: "E",
                timing: .allDay(first: day(month, number), last: day(month, number))
            )
            XCTAssertEqual(try event.interval(in: TimeZone(identifier: zone)!).duration, hours * 3_600, zone)
        }
    }
}
