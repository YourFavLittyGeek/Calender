import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// Schedule changes, pauses and actions on single occurrences. All dates are in January to March 2026.
final class ScheduleHistoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_600_000)
    private let daily = RecurrenceRule(frequency: .daily)
    private let engine: RecurrenceEngine = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return RecurrenceEngine(calendar: calendar)
    }()

    private func day(_ day: Int, month: Int = 1) throws -> LocalDay { try LocalDay(year: 2026, month: month, day: day) }
    private func at(_ number: Int, _ hour: Int = 9, month: Int = 1) throws -> LocalDateTime {
        try LocalDateTime(day: day(number, month: month), hour: hour)
    }
    private func routine(from first: Int = 1, done: ClosedRange<Int>? = nil) throws -> Routine {
        var routine = try Routine(title: "R", recurrenceRule: daily, start: at(first))
        for number in done.map(Array.init) ?? [] { try routine.completeOccurrence(on: day(number), today: day(number), at: now) }
        return routine
    }
    private func occurrences(_ routine: Routine, _ first: Int, _ last: Int) throws -> [RecurrenceOccurrence] {
        try engine.occurrences(for: routine, within: DateInterval(
            start: day(first).start(in: .gmt), end: day(last).adding(days: 1).start(in: .gmt).addingTimeInterval(-1)
        ))
    }
    private func streak(_ routine: Routine, on number: Int) throws -> Int {
        try engine.currentStreak(for: routine, asOf: at(number, 12).date(in: .gmt))
    }
    /// Checks the error, and that nothing changed.
    private func assertRefused(
        _ item: Routine, _ expected: DomainError, line: UInt = #line, _ change: (inout Routine) throws -> Void
    ) {
        var copy = item
        XCTAssertThrowsError(try change(&copy), line: line) { XCTAssertEqual($0 as? DomainError, expected, line: line) }
        XCTAssertEqual(copy, item, "a refused change must change nothing", line: line)
    }

    // MARK: Schedule changes

    func testOccurrencesBeforeOnAndAfterTheEffectiveDay() throws {
        var item = try routine(done: 1...9)
        let before = try occurrences(item, 1, 9)
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(10, 18), today: day(10), at: now)

        XCTAssertEqual(try occurrences(item, 1, 9), before)
        let after = try occurrences(item, 10, 14)
        XCTAssertEqual(after.map(\.id.originalDay), [try day(10), try day(12), try day(14)])
        XCTAssertEqual(after.map(\.effectiveDate), try [10, 12, 14].map { try at($0, 18).date(in: .gmt) })
        let versions = try XCTUnwrap(item.schedule).versions
        XCTAssertEqual(versions.map(\.id), [item.id, versions[1].id])
        XCTAssertEqual(Set(before.map(\.scheduleVersionID)), [item.id])
        XCTAssertEqual(Set(after.map(\.scheduleVersionID)), [versions[1].id])
        XCTAssertEqual(try streak(item, on: 10), 9)
    }

    func testChangeInThePastIsRefused() throws {
        assertRefused(try routine(done: 1...9), .scheduleChangeInPast(effectiveFrom: try day(9), today: try day(10))) {
            try $0.changeSchedule(to: self.daily, start: self.at(9), effectiveFrom: self.day(9), today: self.day(10), at: self.now)
        }
        assertRefused(try routine(), .scheduleChangeInPast(effectiveFrom: try day(9), today: try day(10))) {
            try $0.stopRepeating(from: self.day(9), today: self.day(10), at: self.now)
        }
    }

    func testCompletedOccurrencesOnAndAfterTheEffectiveDayStay() throws {
        // Today's and tomorrow's are already done when the schedule changes to Sundays only.
        var item = try routine(done: 1...11)
        let sundays = RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.sunday])
        try item.changeSchedule(to: sundays, start: at(10, 18), today: day(10), at: now)
        let found = try occurrences(item, 9, 18)
        XCTAssertEqual(found.map(\.id.originalDay), try [9, 10, 11, 18].map { try day($0) })
        XCTAssertEqual(found.map(\.scheduleVersionID), [item.id, item.id, item.id, item.scheduleChanges[0].id])
        XCTAssertEqual(found.map(\.isCompleted), [true, true, true, false])
        // The 11th is a Sunday, so both schedules produce it. It keeps its old time and is not doubled.
        XCTAssertEqual(found[2].effectiveDate, try at(11).date(in: .gmt))
        XCTAssertEqual(try streak(item, on: 11), 11)
        XCTAssertEqual(item.exceptions.map(\.completedAt), Array(repeating: now, count: 11))
    }

    func testSecondChangeOnTheSameDayKeepsWhatWasDoneUnderTheFirst() throws {
        var item = try routine(done: 1...9)
        try item.changeSchedule(to: daily, start: at(10, 12), today: day(10), at: now)
        try item.completeOccurrence(on: day(10), today: day(10), at: now)
        try item.changeSchedule(to: daily, start: at(10, 20), today: day(10), at: now)
        XCTAssertEqual(item.scheduleChanges.count, 2)
        let found = try occurrences(item, 10, 11)
        XCTAssertEqual(found.map(\.scheduleVersionID), item.scheduleChanges.map(\.id))
        XCTAssertEqual(found.map(\.effectiveDate), [try at(10, 12).date(in: .gmt), try at(11, 20).date(in: .gmt)])
        XCTAssertEqual(try streak(item, on: 10), 10)
    }

    func testPlannedChangeIsOnlyReplacedOnRequest() throws {
        var item = try routine()
        try item.changeSchedule(to: daily, start: at(20, 7), effectiveFrom: day(20), today: day(10), at: now)
        assertRefused(item, .conflictingScheduleChange(existing: try day(20))) {
            try $0.changeSchedule(to: self.daily, start: self.at(15), effectiveFrom: self.day(15), today: self.day(10), at: self.now)
        }
        // A later one does not conflict.
        try item.changeSchedule(to: daily, start: at(25, 8), effectiveFrom: day(25), today: day(10), at: now)
        XCTAssertEqual(item.scheduleChanges.map(\.effectiveFrom), [try day(20), try day(25)])

        var replaced = item
        try replaced.changeSchedule(
            to: daily, start: at(15), effectiveFrom: day(15), today: day(10), replacingUpcoming: true, at: now
        )
        XCTAssertEqual(replaced.scheduleChanges.map(\.effectiveFrom), [try day(15)])

        // Something done ahead of time belongs to the planned version, which must then stay.
        try item.completeOccurrence(on: day(21), today: day(21), at: now)
        assertRefused(item, .scheduleChangeWouldHideCompletion) {
            try $0.changeSchedule(
                to: self.daily, start: self.at(15), effectiveFrom: self.day(15), today: self.day(10),
                replacingUpcoming: true, at: self.now
            )
        }
    }

    func testPlannedChangeIsFoundBeforeItIsReplaced() throws {
        var item = try routine()
        XCTAssertNil(item.schedule?.plannedChange(onOrAfter: try day(10), today: try day(10)))
        try item.changeSchedule(to: daily, start: at(20, 7), effectiveFrom: day(20), today: day(10), at: now)
        XCTAssertEqual(item.schedule?.plannedChange(onOrAfter: try day(15), today: try day(10))?.effectiveFrom, try day(20))
        XCTAssertEqual(item.schedule?.plannedChange(onOrAfter: try day(20), today: try day(10))?.effectiveFrom, try day(20))
        // One that comes before stays, and one that has begun is no longer planned.
        XCTAssertNil(item.schedule?.plannedChange(onOrAfter: try day(21), today: try day(10)))
        XCTAssertNil(item.schedule?.plannedChange(onOrAfter: try day(20), today: try day(20)))

        var ending = try routine()
        try ending.stopRepeating(from: day(25), today: day(10), at: now)
        let end = try XCTUnwrap(ending.schedule?.plannedChange(onOrAfter: try day(15), today: try day(10)))
        XCTAssertNil(end.plan)

        // The beginning of a series is not a change.
        XCTAssertNil(try routine(from: 20).schedule?.plannedChange(onOrAfter: try day(10), today: try day(10)))
    }

    func testRoutineThatHasNotBegunCanBeReplaced() throws {
        var item = try routine(from: 20)
        try item.changeSchedule(to: daily, start: at(12, 7), effectiveFrom: day(12), today: day(10), replacingUpcoming: true, at: now)
        XCTAssertEqual(item.start, try at(12, 7))
        XCTAssertEqual(item.scheduleChanges, [])
        XCTAssertEqual(try XCTUnwrap(item.schedule).versions.map(\.id), [item.id])
    }

    func testInvalidChangesAreRefused() throws {
        let item = try routine()
        let today = try day(10)
        assertRefused(item, .scheduleStartsBeforeEffectiveDay(start: try day(9), effectiveFrom: today)) {
            try $0.changeSchedule(to: self.daily, start: self.at(9), today: today, at: self.now)
        }
        assertRefused(item, .invalidRecurrenceInterval(0)) {
            try $0.changeSchedule(to: .init(frequency: .daily, interval: 0), start: self.at(10), today: today, at: self.now)
        }
        assertRefused(item, .weekdaysNotUsed(.weekly)) {
            try $0.changeSchedule(to: .init(frequency: .weekly, weekdays: [.monday]), start: self.at(10), today: today, at: self.now)
        }
        assertRefused(item, .unsupportedCustomRecurrence(key: "x")) {
            try $0.changeSchedule(to: .init(frequency: .custom, customRuleKey: "x"), start: self.at(10), today: today, at: self.now)
        }
    }

    func testChangeThatWouldHideAnOlderCompletionIsRefused() throws {
        // Older completions have no occurrence, so they cannot be tied to a version.
        var item = try routine()
        item.completionHistory = [try at(10).date(in: .gmt)]
        assertRefused(item, .scheduleChangeWouldHideCompletion) {
            try $0.changeSchedule(to: self.daily, start: self.at(10, 18), today: self.day(10), at: self.now)
        }
        try item.changeSchedule(to: daily, start: at(12, 18), effectiveFrom: day(12), today: day(10), at: now)
        XCTAssertEqual(try occurrences(item, 10, 10).map(\.isCompleted), [true])
    }

    func testCompletingAMovedOccurrenceRecordsTheVersionThatNowProducesIt() throws {
        var item = try routine()
        try item.moveOccurrence(on: day(12), to: at(13, 15), today: day(12), at: now) // will belong to the new schedule
        try item.moveOccurrence(on: day(11), to: at(8, 15), today: day(8), at: now)  // stays with the old one
        try item.changeSchedule(to: daily, start: at(10, 18), today: day(10), at: now)
        func versions() throws -> [LocalDay: UUID?] {
            Dictionary(uniqueKeysWithValues: try occurrences(item, 1, 20).filter(\.isRescheduled).map { ($0.id.originalDay, $0.scheduleVersionID) })
        }
        let new = item.scheduleChanges[0].id
        XCTAssertEqual(try versions(), [try day(11): item.id, try day(12): new])
        try item.completeOccurrence(on: day(11), today: day(8), at: now)
        try item.completeOccurrence(on: day(12), today: day(12), at: now)
        XCTAssertEqual(try versions(), [try day(11): item.id, try day(12): new])
    }

    func testRecordsFromBeforeVersionsExistedKeepTheirSchedule() throws {
        // Older data: completed today, but the record does not say under which version.
        var item = try routine()
        item.exceptions = try (8...10).map {
            RecurrenceException(ownerID: item.id, originalDay: try day($0), kind: .completed, completedAt: now)
        }
        let before = try occurrences(item, 8, 10)
        let sundays = RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.sunday])
        try item.changeSchedule(to: sundays, start: at(10, 18), today: day(10), at: now)
        XCTAssertEqual(try occurrences(item, 8, 10), before)
        XCTAssertEqual(item.exceptions.map(\.scheduleVersionID), [item.id, item.id, item.id])
        XCTAssertEqual(try streak(item, on: 10), 3)
    }

    func testUndoRemovesEveryOlderRecordOfThatDay() throws {
        var item = try routine()
        item.exceptions = [
            .init(ownerID: item.id, originalDay: try day(5), kind: .skipped),
            .init(ownerID: item.id, originalDay: try day(5), kind: .completed, completedAt: now)
        ]
        try item.undoOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(item.exceptions, [], "the older skip must not come back")
    }

    func testMovedOccurrenceAcrossAChange() throws {
        var item = try routine()
        try item.moveOccurrence(on: day(8), to: at(12, 15), today: day(8), at: now)  // from before the change to after it
        try item.moveOccurrence(on: day(11), to: at(7, 15), today: day(7), at: now)  // from after it to before it
        try item.moveOccurrence(on: day(13), to: at(14, 15), today: day(13), at: now) // both after; the new rule has no 13th
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(10), today: day(10), at: now)
        let moved = try occurrences(item, 1, 20).filter(\.isRescheduled)
        XCTAssertEqual(moved.map(\.id.originalDay), [try day(11), try day(8)])
        XCTAssertEqual(moved.map(\.scheduleVersionID), [item.id, item.id])
    }

    func testOccurrenceLimitCountsForTheWholeSeries() throws {
        var item = try Routine(title: "R", recurrenceRule: .init(frequency: .daily, occurrenceLimit: 5), start: at(1))
        try item.changeSchedule(to: daily, start: at(4), today: day(4), at: now)
        XCTAssertEqual(try occurrences(item, 1, 31).map(\.id.originalDay), try (1...5).map { try day($0) })
    }

    func testHistoryBehindACustomRuleStaysReadable() throws {
        var item = try Routine(title: "R", recurrenceRule: .init(frequency: .custom, customRuleKey: "x"), start: at(1))
        XCTAssertThrowsError(try occurrences(item, 1, 5))
        try item.changeSchedule(to: daily, start: at(10), today: day(10), at: now)
        for number in 10...12 { try item.completeOccurrence(on: day(number), today: day(number), at: now) }
        XCTAssertEqual(try occurrences(item, 12, 14).count, 3)
        XCTAssertEqual(try streak(item, on: 12), 3)
        XCTAssertThrowsError(try occurrences(item, 1, 5))
    }

    // MARK: Stopping

    func testStoppingKeepsThePastAndCanBeRestarted() throws {
        var item = try routine(done: 1...10)
        try item.stopRepeating(today: day(10), at: now)
        XCTAssertEqual(try occurrences(item, 1, 31).count, 10, "the one completed today stays")
        XCTAssertEqual(try streak(item, on: 25), 10)
        assertRefused(item, .alreadyStopped) { try $0.stopRepeating(today: self.day(11), at: self.now) }
        assertRefused(item, .noOccurrence(originalDay: try day(12))) { try $0.completeOccurrence(on: self.day(12), today: self.day(12), at: self.now) }

        try item.changeSchedule(to: daily, start: at(20), today: day(20), at: now)
        XCTAssertEqual(try occurrences(item, 11, 21).map(\.id.originalDay), [try day(20), try day(21)])
        XCTAssertEqual(try streak(item, on: 20), 10)
    }

    func testStoppingATaskAllowsCompletingIt() throws {
        var task = try TaskItem(title: "T")
        XCTAssertThrowsError(try task.stopRepeating(today: day(1), at: now)) {
            XCTAssertEqual($0 as? DomainError, .notRepeating(id: task.id))
        }
        try task.startRepeating(daily, start: at(1), at: now)
        XCTAssertThrowsError(try task.startRepeating(daily, start: at(1), at: now))
        try task.completeOccurrence(on: day(1), today: day(1), at: now)
        XCTAssertFalse(task.isCompleted)
        try task.stopRepeating(from: day(5), today: day(2), at: now)
        // Still repeats until the 4th.
        XCTAssertThrowsError(try task.complete(at: now, today: day(4)))
        try task.complete(at: now, today: day(5))
        XCTAssertTrue(task.isCompleted)
        XCTAssertNoThrow(try task.validateForSaving())
        XCTAssertEqual(try JSONDecoder().decode(TaskItem.self, from: JSONEncoder().encode(task)), task)
        XCTAssertThrowsError(try TaskItem(title: "T", status: .completed).startRepeatingCopy(daily, start: at(1), at: now))
    }

    // MARK: Pauses

    func testPauseIncludesBothEndsAndKeepsTheStreak() throws {
        var item = try routine(done: 1...5)
        try item.pause(from: day(6), through: day(8), today: day(6), at: now)
        XCTAssertEqual(try occurrences(item, 5, 9).map(\.id.originalDay), [try day(5), try day(9)])
        XCTAssertEqual(try streak(item, on: 8), 5)
        try item.completeOccurrence(on: day(9), today: day(9), at: now)
        XCTAssertEqual(try streak(item, on: 9), 6)
        XCTAssertEqual(try streak(item, on: 11), 0, "the 10th was missed after the pause")
        XCTAssertEqual(item.pauses.count, 1, "the pause remains on record")
    }

    func testOpenPauseAndResume() throws {
        var item = try routine(done: 1...5)
        try item.pause(from: day(6), today: day(6), at: now)
        XCTAssertEqual(try occurrences(item, 6, 31), [])
        XCTAssertTrue(item.isPaused(on: try day(31)))
        try item.resume(on: day(20), today: day(20), at: now)
        XCTAssertEqual(item.pauses.map(\.lastDay), [try day(19)])
        XCTAssertEqual(try occurrences(item, 6, 21).map(\.id.originalDay), [try day(20), try day(21)])
        XCTAssertEqual(try streak(item, on: 20), 5)
        assertRefused(item, .notPaused(day: try day(21))) { try $0.resume(on: self.day(21), today: self.day(21), at: self.now) }
        // Resuming on the day a pause begins leaves nothing to record.
        try item.pause(from: day(25), today: day(25), at: now)
        try item.resume(on: day(25), today: day(25), at: now)
        XCTAssertEqual(item.pauses.count, 1)
    }

    func testMissedDayBeforeAPauseStillEndsTheStreak() throws {
        var item = try routine(done: 1...4)
        try item.pause(from: day(6), through: day(8), today: day(6), at: now)
        try item.completeOccurrence(on: day(9), today: day(9), at: now)
        XCTAssertEqual(try streak(item, on: 9), 1)
    }

    func testInvalidPausesAreRefused() throws {
        var item = try routine()
        try item.pause(from: day(10), through: day(12), today: day(1), at: now)
        for (first, last) in [(12, 14), (8, 10), (11, 11), (9, 20)] {
            assertRefused(item, .overlappingPause(firstDay: try day(min(first, 10)))) {
                try $0.pause(from: self.day(first), through: self.day(last), today: self.day(1), at: self.now)
            }
        }
        assertRefused(item, .overlappingPause(firstDay: try day(5))) { try $0.pause(from: self.day(5), today: self.day(1), at: self.now) }
        assertRefused(item, .invalidDayRange(first: try day(20), last: try day(19))) {
            try $0.pause(from: self.day(20), through: self.day(19), today: self.day(1), at: self.now)
        }
        assertRefused(item, .pauseInPast(day: try day(4), today: try day(5))) {
            try $0.pause(from: self.day(4), through: self.day(4), today: self.day(5), at: self.now)
        }
        assertRefused(item, .pauseInPast(day: try day(11), today: try day(12))) {
            try $0.resume(on: self.day(11), today: self.day(12), at: self.now)
        }
        // Next to each other is fine.
        try item.pause(from: day(13), through: day(14), today: day(1), at: now)
        try item.pause(from: day(8), through: day(9), today: day(1), at: now)
        XCTAssertEqual(item.pauses.map(\.firstDay), [try day(8), try day(10), try day(13)])
    }

    func testCompletedOccurrenceOnAPausedDayStaysVisible() throws {
        var item = try routine(done: 1...6)
        try item.pause(from: day(6), today: day(6), at: now)
        let found = try occurrences(item, 5, 7)
        XCTAssertEqual(found.map(\.isPaused), [false, true])
        XCTAssertEqual(found.map(\.isCompleted), [true, true])
        XCTAssertEqual(try streak(item, on: 6), 6, "a completion counts, paused or not")
    }

    func testTheDayAnOccurrenceWasMovedToDecidesWhetherItIsPaused() throws {
        var item = try routine()
        try item.moveOccurrence(on: day(6), to: at(12), today: day(6), at: now)
        try item.moveOccurrence(on: day(13), to: at(7), today: day(7), at: now)
        try item.pause(from: day(5), through: day(10), today: day(5), at: now)
        XCTAssertEqual(try occurrences(item, 5, 13).map(\.id.originalDay), [try day(11), try day(6), try day(12)])
    }

    func testPauseSpansAScheduleChange() throws {
        var item = try routine(done: 1...4)
        try item.pause(from: day(5), through: day(15), today: day(5), at: now)
        try item.changeSchedule(to: daily, start: at(10, 20), today: day(10), at: now)
        XCTAssertEqual(try occurrences(item, 5, 16).map(\.effectiveDate), [try at(16, 20).date(in: .gmt)])
        XCTAssertEqual(try streak(item, on: 16), 4)
    }

    func testPausedDaysDoNotUseUpTheExpansionLimit() throws {
        var item = try Routine(title: "R", recurrenceRule: daily, start: at(1))
        item.completionHistory = [try at(1).date(in: .gmt)]
        try item.pause(from: day(2), today: day(2), at: now)
        let century = DateInterval(start: try at(1, 0).date(in: .gmt), duration: 100 * 366 * 86_400)
        XCTAssertEqual(try engine.occurrences(for: item, within: century).count, 1)
    }

    func testOlderCompletionOnAPausedDayCompletesOnlyOne() throws {
        var item = try routine()
        item.completionHistory = [try at(5).date(in: .gmt)]
        try item.moveOccurrence(on: day(4), to: at(5, 15), today: day(4), at: now)
        try item.pause(from: day(5), today: day(5), at: now)
        XCTAssertEqual(try occurrences(item, 5, 9).map(\.id.originalDay), [try day(5)], "the other one is not missed, but paused")
        XCTAssertEqual(try streak(item, on: 9), 1)
    }

    // MARK: Single occurrences

    func testUndoAfterEachAction() throws {
        let original = try routine()
        let target = try at(6, 15)
        var item = original
        func record() throws -> RecurrenceException? { item.exceptions.last }

        try item.completeOccurrence(on: day(5), today: day(5), at: now)
        try item.undoOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(item.exceptions, [])
        try item.skipOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(try occurrences(item, 5, 5), [])
        try item.undoOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(try occurrences(item, 5, 5).count, 1)

        try item.moveOccurrence(on: day(5), to: target, today: day(5), at: now)
        let moved = try record()
        for action in [Routine.completeCopy, Routine.skipCopy] {
            item = try action(item)(try day(5), now)
            XCTAssertNotEqual(try record(), moved)
            try item.undoOccurrence(on: day(5), today: day(5), at: now)
            XCTAssertEqual(try record(), moved, "undo returns to the moved state")
        }
        try item.undoOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(try occurrences(item, 5, 5), try occurrences(original, 5, 5))
        assertRefused(item, .noOccurrenceRecord(originalDay: try day(5))) { try $0.undoOccurrence(on: self.day(5), today: self.day(5), at: self.now) }
    }

    func testUndoAfterAScheduleChangeFollowsTheNewSchedule() throws {
        var item = try routine(done: 9...11)
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(10, 18), today: day(10), at: now)
        try item.undoOccurrence(on: day(9), today: day(9), at: now)
        try item.undoOccurrence(on: day(10), today: day(10), at: now)
        try item.undoOccurrence(on: day(11), today: day(11), at: now)
        // The 10th was completed before the change, so it keeps the old schedule even now. The 11th has the new one.
        let found = try occurrences(item, 9, 12)
        XCTAssertEqual(found.map(\.effectiveDate), [try at(9), try at(10), try at(12, 18)].map { $0.date(in: .gmt) })
        XCTAssertFalse(found.contains(where: \.isCompleted))
    }

    func testActionsDoNotSilentlyReplaceEachOther() throws {
        var item = try routine()
        try item.completeOccurrence(on: day(5), today: day(5), at: now)
        let completed = item
        try item.completeOccurrence(on: day(5), today: day(5), at: now + 60)
        XCTAssertEqual(item, completed, "keeps the first completion time")
        assertRefused(item, .occurrenceAlreadyCompleted(originalDay: try day(5))) { try $0.skipOccurrence(on: self.day(5), today: self.day(5), at: self.now) }
        assertRefused(item, .occurrenceAlreadyCompleted(originalDay: try day(5))) {
            try $0.moveOccurrence(on: self.day(5), to: self.at(6), today: self.day(5), at: self.now)
        }
        try item.skipOccurrence(on: day(6), today: day(6), at: now)
        assertRefused(item, .occurrenceSkipped(originalDay: try day(6))) { try $0.completeOccurrence(on: self.day(6), today: self.day(6), at: self.now) }
        assertRefused(try routine(from: 5), .noOccurrence(originalDay: try day(4))) {
            try $0.completeOccurrence(on: self.day(4), today: self.day(4), at: self.now)
        }
    }

    // MARK: Monthly rules

    func testMonthlyRulesAcrossLeapYearsAndCenturies() throws {
        func days(_ position: MonthlyPosition, _ frequency: RecurrenceFrequency, from start: String, count: Int) throws -> [String] {
            let day = try JSONDecoder().decode([LocalDay].self, from: Data("[\"\(start)\"]".utf8))[0]
            let rule = RecurrenceRule(frequency: frequency, occurrenceLimit: count, monthlyPosition: position)
            return try engine.occurrences(
                for: rule, start: LocalDateTime(day: day, hour: 9),
                within: DateInterval(start: day.start(in: .gmt), duration: 60 * 366 * 86_400)
            ).map(\.id.originalDay.description)
        }
        XCTAssertEqual(try days(.lastDay, .monthly, from: "2028-01-31", count: 3), ["2028-01-31", "2028-02-29", "2028-03-31"])
        XCTAssertEqual(try days(.lastDay, .yearly, from: "2099-02-01", count: 3), ["2099-02-28", "2100-02-28", "2101-02-28"])
        XCTAssertEqual(try days(.lastDay, .yearly, from: "2399-02-01", count: 2), ["2399-02-28", "2400-02-29"])
        XCTAssertEqual(try days(.weekday(.last, .friday), .monthly, from: "2099-12-01", count: 3), ["2099-12-25", "2100-01-29", "2100-02-26"])
        // January 2026 ends on a Saturday: its last Friday and last business day agree, but May's differ.
        XCTAssertEqual(try days(.weekday(.last, .friday), .quarterly, from: "2026-06-01", count: 2), ["2026-06-26", "2026-09-25"])
        XCTAssertEqual(try days(.lastBusinessDay, .quarterly, from: "2026-06-01", count: 2), ["2026-06-30", "2026-09-30"])
        XCTAssertEqual(try days(.lastBusinessDay, .monthly, from: "2026-01-31", count: 2), ["2026-02-27", "2026-03-31"], "30 January is before the start")
        XCTAssertEqual(try days(.weekday(.first, .monday), .monthly, from: "2026-01-06", count: 2), ["2026-02-02", "2026-03-02"])
    }

    func testMonthlyPositionsAreStoredDistinctlyAndChecked() throws {
        let weekday = RecurrenceRule(frequency: .monthly, monthlyPosition: .weekday(.last, .friday))
        let business = RecurrenceRule(frequency: .monthly, monthlyPosition: .lastBusinessDay)
        XCTAssertNotEqual(weekday, business)
        for rule in [weekday, business, RecurrenceRule(frequency: .yearly, monthlyPosition: .lastDay)] {
            XCTAssertEqual(try JSONDecoder().decode(RecurrenceRule.self, from: JSONEncoder().encode(rule)), rule)
        }
        XCTAssertThrowsError(try RecurrenceRule(frequency: .daily, monthlyPosition: .lastDay).validate())
        XCTAssertThrowsError(try RecurrenceRule(frequency: .monthly, anchorDayOfMonth: 3, monthlyPosition: .lastDay).validate())
    }
}

private extension Routine {
    func completeCopy(_ day: LocalDay, _ date: Date) throws -> Routine {
        var copy = self
        try copy.completeOccurrence(on: day, today: day, at: date)
        return copy
    }
    func skipCopy(_ day: LocalDay, _ date: Date) throws -> Routine {
        var copy = self
        try copy.skipOccurrence(on: day, today: day, at: date)
        return copy
    }
}

private extension TaskItem {
    func startRepeatingCopy(_ rule: RecurrenceRule, start: LocalDateTime, at date: Date) throws {
        var copy = self
        try copy.startRepeating(rule, start: start, at: date)
    }
}
