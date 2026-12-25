import XCTest
@testable import Domain
@testable import RecurrenceEngine
@testable import SchedulingEngine

/// Reproduces E1 to E7 from docs/CLOUD_COMPATIBLE_AUDIT.md, using the API as it is on `main`.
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
        for week in 0..<10 {
            routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: try day(1, 5).adding(days: 7 * week), at: Date())
        }
        routine.recurrenceRule = .init(frequency: .selectedWeekdays, weekdays: [.tuesday])
        let engine = RecurrenceEngine(calendar: calendar("UTC"))
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: instant(day(3, 9), 12)), 10)
    }

    func testE2PausedDaysAreNeutral() throws {
        var routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: LocalDateTime(day: day(1, 1), hour: 9))
        for number in 1...10 { routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: try day(1, number), at: Date()) }
        routine.isActive = false
        let engine = RecurrenceEngine(calendar: calendar("UTC"))
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: instant(day(1, 11), 12)), 10)
    }

    func testE3CompletingARepeatingTaskDoesNotLeaveADoneTaskWithOpenOccurrences() throws {
        var task = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily), recurrenceStart: LocalDateTime(day: day(1, 5), hour: 9))
        task.complete(at: try instant(day(1, 5), 10))
        let open = try RecurrenceEngine(calendar: calendar("UTC"))
            .occurrences(for: task, within: DateInterval(start: instant(day(1, 6), 0), duration: 7 * 86_400)).filter { !$0.isCompleted }
        XCTAssertFalse(task.isCompleted && !open.isEmpty)
    }

    func testE4MilestoneDayDoesNotMove() throws {
        let milestone = try Milestone(projectID: UUID(), title: "M", targetDate: instant(day(3, 10), 0, "Asia/Tokyo"))
        XCTAssertEqual(LocalDay(containing: milestone.targetDate!, in: TimeZone(identifier: "America/New_York")!), try day(3, 10))
    }

    func testE5AllDayEventBlocksItsOwnDay() throws {
        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "Holiday",
            startDate: instant(day(1, 6), 0, "Asia/Tokyo"), endDate: instant(day(1, 7), 0, "Asia/Tokyo"), isAllDay: true
        )
        let engine = SchedulingEngine(calendar: calendar("America/New_York"))
        let range = DateInterval(start: try instant(day(1, 5), 0, "America/New_York"), end: try instant(day(1, 7), 0, "America/New_York"))
        let free = engine.availableSlots(within: range, workingHours: WorkingHoursRule.defaultMondayToFriday, events: [event], workBlocks: [])
        XCTAssertEqual(free.map { LocalDay(containing: $0.start, in: engine.calendar.timeZone) }, try [day(1, 5)])
        XCTAssertEqual(free.map(\.duration), [TimeInterval(8 * 3_600)])
    }

    func testE6ArchivingAProjectKeepsItsCompletion() throws {
        var project = try Project(title: "P", status: .completed)
        project.status = .archived
        XCTAssertEqual(project.status, .completed)
    }

    func testE7InvalidBlockDoesNotStopTheProcess() throws {
        var block = try ScheduledWorkBlock(title: "B", startDate: instant(day(1, 5), 9), endDate: instant(day(1, 5), 10))
        block.startDate = try instant(day(1, 5), 11)
        let proposed = DateInterval(start: try instant(day(1, 5), 9), duration: 3_600)
        _ = SchedulingEngine(calendar: calendar("UTC")).conflicts(for: proposed, events: [], workBlocks: [block])
    }
}
