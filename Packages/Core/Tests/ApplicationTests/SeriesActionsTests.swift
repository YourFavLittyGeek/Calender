import XCTest
import Domain
import RecurrenceEngine
@testable import Application

final class SeriesActionsTests: XCTestCase {
    /// Thursday, 14 May 2026, 10:00 in New York.
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let today = try! LocalDay(year: 2026, month: 5, day: 14)
    private let now = Moment(try! LocalDateTime(day: today, hour: 10).date(in: zone), in: zone)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }

    private func day(_ offset: Int) -> LocalDay { Self.today.adding(days: offset) }

    /// Created 60 days ago. `start` counts from today.
    private func routine(_ rule: RecurrenceRule, start: Int, _ change: (inout Routine) throws -> Void = { _ in }) async throws -> RecordID {
        let created = now.date - 60 * 86_400
        var item = try Routine(
            title: "R", recurrenceRule: rule, start: LocalDateTime(day: day(start), hour: 9), createdAt: created, updatedAt: created
        )
        try change(&item)
        try await actions.create(item, at: now)
        return item.recordID
    }

    private func task(_ rule: RecurrenceRule, start: Int) async throws -> RecordID {
        let created = now.date - 60 * 86_400
        var item = try TaskItem(title: "T", createdAt: created, updatedAt: created)
        try item.startRepeating(rule, start: LocalDateTime(day: day(start), hour: 9), at: created)
        try await actions.create(item, at: now)
        return item.recordID
    }

    /// Where open occurrences take place, counted from today.
    private func open(_ owner: RecordID, _ range: ClosedRange<Int>) async throws -> [Int] {
        try await all(owner, range).filter { !$0.isCompleted }.map {
            LocalDay(containing: $0.effectiveDate, in: Self.zone).daysSinceEpoch - Self.today.daysSinceEpoch
        }
    }

    private func all(_ owner: RecordID, _ range: ClosedRange<Int>) async throws -> [RecurrenceOccurrence] {
        let engine = RecurrenceEngine(calendar: now.calendar)
        let dates = DateInterval(start: day(range.lowerBound).start(in: Self.zone), end: day(range.upperBound + 1).start(in: Self.zone) - 1)
        if owner.kind == .task {
            let task = try await store.find(TaskItem.self, owner.id)
            return try engine.occurrences(for: XCTUnwrap(task?.value), within: dates)
        }
        let routine = try await store.find(Routine.self, owner.id)
        return try engine.occurrences(for: XCTUnwrap(routine?.value), within: dates)
    }

    private func assertThrows<E: Error & Equatable>(_ expected: E, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch { XCTAssertEqual(error as? E, expected, "\(error)", line: line) }
    }

    // MARK: One day later

    func testAnOverdueMondayMovesTheSeriesToTuesdays() async throws {
        let owner = try await task(RecurrenceRule(frequency: .weekly), start: -10)
        let entry = try await actions.shiftSeriesOneDayLater(of: owner, from: day(-3), at: now)
        let after = try await open(owner, -10...20)
        // The past stays on Mondays, and then come Tuesdays.
        XCTAssertEqual(after, [-10, -3, 5, 12, 19])
        try await store.undo(entry.id, at: now.date)
        let undone = try await open(owner, -10...20)
        XCTAssertEqual(undone, [-10, -3, 4, 11, 18])
    }

    func testShiftingFromALaterOccurrenceKeepsTheOnesBefore() async throws {
        let owner = try await routine(RecurrenceRule(frequency: .everyXDays, interval: 3), start: 0)
        try await actions.shiftSeriesOneDayLater(of: owner, from: day(6), at: now)
        let after = try await open(owner, 0...13)
        XCTAssertEqual(after, [0, 3, 7, 10, 13])
    }

    func testAMovedOccurrenceDoesNotChangeTheTimeOfTheSeries() async throws {
        let owner = try await routine(RecurrenceRule(frequency: .weekly), start: 1)
        try await actions.occurrence(.move(LocalDateTime(day: day(2), hour: 20)), of: Routine.self, owner.id, on: day(1), at: now)
        try await actions.shiftSeriesOneDayLater(of: owner, from: day(8), at: now)
        let hours = try await all(owner, 3...30).map { LocalDateTime($0.effectiveDate, in: Self.zone).hour }
        XCTAssertEqual(hours, [9, 9, 9, 9])
        let after = try await open(owner, 0...30)
        XCTAssertEqual(after, [2, 9, 16, 23, 30])
    }

    func testWhatIsDoneTodayStays() async throws {
        let owner = try await routine(RecurrenceRule(frequency: .everyXDays, interval: 2), start: 0)
        try await actions.occurrence(.complete, of: Routine.self, owner.id, on: day(0), at: now)
        try await actions.shiftSeriesOneDayLater(of: owner, from: day(0), at: now)
        let days = try await all(owner, 0...7).map(\.isCompleted), after = try await open(owner, 0...7)
        XCTAssertEqual(days, [true, false, false, false])
        XCTAssertEqual(after, [3, 5, 7])
    }

    func testSelectedDaysMoveTogetherAndSundayBecomesMonday() async throws {
        // Friday, Sunday, Monday.
        let days: Set<Weekday> = [.friday, .sunday, .monday]
        let owner = try await routine(RecurrenceRule(frequency: .selectedWeekdays, weekdays: days), start: 1)
        try await actions.shiftSeriesOneDayLater(of: owner, from: day(1), at: now)
        let after = try await open(owner, 0...12)
        XCTAssertEqual(after, [2, 4, 5, 9, 11, 12])

        let everySecond = try await routine(RecurrenceRule(frequency: .selectedWeekdays, interval: 2, weekdays: days), start: 1)
        await assertThrows(SeriesError.shiftWouldSplitWeek) { try await self.actions.shiftSeriesOneDayLater(of: everySecond, from: self.day(1), at: self.now) }

        // One day alone can move into the next week, and keeps its distance of two weeks.
        let sundays = try await routine(RecurrenceRule(frequency: .selectedWeekdays, interval: 2, weekdays: [.sunday]), start: 3)
        try await actions.shiftSeriesOneDayLater(of: sundays, from: day(3), at: now)
        let mondays = try await open(sundays, 0...33)
        XCTAssertEqual(mondays, [4, 18, 32])
    }

    func testTheEndMovesAndTheLimitStays() async throws {
        let ending = try await routine(RecurrenceRule(frequency: .weekly, end: .onDay(day(8))), start: 1)
        try await actions.shiftSeriesOneDayLater(of: ending, from: day(1), at: now)
        let last = try await open(ending, 0...40)
        XCTAssertEqual(last, [2, 9])
        let limited = try await routine(RecurrenceRule(frequency: .weekly, occurrenceLimit: 3), start: -6)
        try await actions.shiftSeriesOneDayLater(of: limited, from: day(1), at: now)
        let rest = try await open(limited, -6...40)
        XCTAssertEqual(rest, [-6, 2, 9])
    }

    func testAPlannedChangeIsNotLost() async throws {
        let owner = try await routine(RecurrenceRule(frequency: .daily), start: -5) {
            try $0.changeSchedule(
                to: RecurrenceRule(frequency: .weekly), start: LocalDateTime(day: self.day(5), hour: 9),
                effectiveFrom: self.day(5), today: Self.today, at: self.now.date
            )
        }
        await assertThrows(DomainError.conflictingScheduleChange(existing: day(5))) {
            try await self.actions.shiftSeriesOneDayLater(of: owner, from: self.day(1), at: self.now)
        }
        // From the planned weekly part on, only that part moves.
        try await actions.shiftSeriesOneDayLater(of: owner, from: day(5), at: now)
        let after = try await open(owner, 0...14)
        XCTAssertEqual(after, [0, 1, 2, 3, 4, 6, 13])
    }

    func testRefusals() async throws {
        let monthly = try await routine(RecurrenceRule(frequency: .monthly), start: 1)
        await assertThrows(SeriesError.cannotShift(.monthly)) { try await self.actions.shiftSeriesOneDayLater(of: monthly, from: self.day(1), at: self.now) }
        let over = try await routine(RecurrenceRule(frequency: .daily, end: .onDay(day(-2))), start: -5)
        await assertThrows(SeriesError.nothingAhead) { try await self.actions.shiftSeriesOneDayLater(of: over, from: self.day(-3), at: self.now) }
        let missing = RecordID(.routine, UUID())
        await assertThrows(ActionError.notFound(missing)) { try await self.actions.shiftSeriesOneDayLater(of: missing, from: self.day(0), at: self.now) }
        let project = RecordID(.project, UUID())
        await assertThrows(ActionError.notRepeating(project)) { try await self.actions.shiftSeriesOneDayLater(of: project, from: self.day(0), at: self.now) }
    }

    // MARK: The past

    func testAnOverdueOccurrenceMovesToTomorrowOnlyAfterAgreeing() async throws {
        let owner = try await task(RecurrenceRule(frequency: .weekly), start: -3)
        let move = try PlanningActions.OccurrenceAction.move(LocalDateTime(day: day(1), hour: 9))
        await assertThrows(DomainError.occurrenceInPast(day: day(-3), today: day(0))) {
            try await self.actions.occurrence(move, of: TaskItem.self, owner.id, on: self.day(-3), at: self.now)
        }
        let change = try await actions.proposePastChange(move, of: owner, on: day(-3), at: now)
        XCTAssertNil(change.streakBefore)
        let before = try await open(owner, -5...7)
        XCTAssertEqual(before, [-3, 4])
        let entry = try await actions.save(change)
        let after = try await open(owner, -5...7)
        XCTAssertEqual(after, [1, 4])
        try await store.undo(entry.id, at: now.date)
        let undone = try await open(owner, -5...7)
        XCTAssertEqual(undone, [-3, 4])
    }

    func testTheEffectOnStreakAndLimitIsShown() async throws {
        let owner = try await routine(RecurrenceRule(frequency: .daily, occurrenceLimit: 10), start: -3) {
            for offset in [-3, -1] {
                _ = try $0.confirmPastCompletion(on: self.day(offset), completedAt: self.now.date, today: Self.today, at: self.now.date)
            }
        }
        let complete = try await actions.proposePastChange(.complete, of: owner, on: day(-2), at: now)
        XCTAssertEqual([complete.streakBefore, complete.streakAfter], [1, 3])
        XCTAssertEqual([complete.remainingBefore, complete.remainingAfter], [7, 7])
        let skip = try await actions.proposePastChange(.skip, of: owner, on: day(-2), at: now)
        XCTAssertEqual([skip.streakBefore, skip.streakAfter], [1, 2])
        let undo = try await actions.proposePastChange(.undo, of: owner, on: day(-1), at: now)
        XCTAssertEqual([undo.streakBefore, undo.streakAfter], [1, 0])

        try await actions.save(complete)
        // It was worked out from what is no longer so.
        do { try await actions.save(skip); XCTFail("Saved an outdated change") } catch { XCTAssertTrue(error is StoreError, "\(error)") }
    }
}
