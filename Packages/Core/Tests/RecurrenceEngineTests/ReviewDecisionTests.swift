import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// The three policy decisions from the C1 review, as amended by the final policy (see `PolicyCorrectionTests`). All dates are in January and February 2026; 5 January is a Monday.
final class ReviewDecisionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_600_000)
    private let daily = RecurrenceRule(frequency: .daily)
    private let engine: RecurrenceEngine = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return RecurrenceEngine(calendar: calendar)
    }()

    /// Counted from 1 January, so 32 is 1 February.
    private func day(_ number: Int) throws -> LocalDay { try LocalDay(year: 2026, month: 1, day: 1).adding(days: number - 1) }
    private func at(_ number: Int, _ hour: Int = 9) throws -> LocalDateTime { try LocalDateTime(day: day(number), hour: hour) }
    private func noon(_ number: Int) throws -> Date { try at(number, 12).date(in: .gmt) }
    private func routine(_ rule: RecurrenceRule? = nil, from first: Int = 1, done: [Int] = []) throws -> Routine {
        var routine = try Routine(title: "R", recurrenceRule: rule ?? daily, start: at(first))
        for number in done { try routine.completeOccurrence(on: day(number), today: day(number), at: now) }
        return routine
    }
    private func occurrences(_ routine: Routine, _ first: Int, _ last: Int) throws -> [RecurrenceOccurrence] {
        try engine.occurrences(for: routine, within: DateInterval(
            start: day(first).start(in: .gmt), end: day(last + 1).start(in: .gmt).addingTimeInterval(-1)
        ))
    }
    private func streak(_ routine: Routine, on number: Int) throws -> Int { try engine.currentStreak(for: routine, asOf: noon(number)) }
    private func numbers(_ occurrences: [RecurrenceOccurrence]) throws -> [Int] {
        let first = try day(1).daysSinceEpoch
        return occurrences.map { $0.id.originalDay.daysSinceEpoch - first + 1 }
    }
    private func assertRefused(
        _ item: Routine, _ expected: DomainError, line: UInt = #line, _ change: (inout Routine) throws -> Void
    ) {
        var copy = item
        XCTAssertThrowsError(try change(&copy), line: line) { XCTAssertEqual($0 as? DomainError, expected, line: line) }
        XCTAssertEqual(copy, item, "a refused change must change nothing", line: line)
    }

    // MARK: Decision 1, past pauses

    func testPastPauseNeedsConfirmationAndIsLogged() throws {
        var item = try routine(done: [1, 2, 3, 4, 7, 8])
        assertRefused(item, .pauseInPast(day: try day(5), today: try day(8))) {
            try $0.pause(from: self.day(5), through: self.day(6), today: self.day(8), at: self.now)
        }
        // What the user sees first. Looking changes nothing.
        var proposed = item
        let entry = try proposed.confirmPastPause(from: day(5), through: day(6), today: day(8), at: now)
        let preview = try engine.preview(from: item, to: proposed, asOf: noon(8))
        XCTAssertEqual([preview.before.streak, preview.after.streak], [2, 6])
        XCTAssertTrue(preview.changesStreak)
        XCTAssertNil(preview.newScheduleBegins)

        item = proposed
        XCTAssertEqual(try streak(item, on: 8), 6)
        XCTAssertEqual([entry.entityType, entry.action], ["routine", "pausedInPast"])
        XCTAssertEqual(entry.entityID, item.id)
        XCTAssertEqual(entry.timestamp, now)
        XCTAssertEqual(entry.summary, "Paused from 2026-01-05 through 2026-01-06, recorded on 2026-01-08.")
        XCTAssertEqual(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(item)), item)
    }

    /// Before, during and after completed occurrences, in one history: 3 to 8 were completed, 1, 2 and 9 were missed.
    func testPastPauseBeforeDuringAndAfterCompletedOccurrences() throws {
        let item = try routine(done: Array(3...8) + [10])
        XCTAssertEqual(try streak(item, on: 10), 1)
        for (first, last, expected, name) in [
            (1, 2, 1, "before: the 9th is still missed"),
            (4, 5, 1, "during: the 9th is still missed"),
            (9, 9, 7, "after: joins both parts"),
            (8, 9, 7, "during and after: what was done on the 8th still counts"),
            (1, 10, 7, "everything: all that was completed counts")
        ] {
            var paused = item
            _ = try paused.confirmPastPause(from: day(first), through: day(last), today: day(10), at: now)
            XCTAssertEqual(try streak(paused, on: 10), expected, name)
            // Every completed occurrence is still there, unchanged except for the mark.
            XCTAssertEqual(paused.exceptions, item.exceptions, name)
            let before = try occurrences(item, 1, 10).filter(\.isCompleted), after = try occurrences(paused, 1, 10).filter(\.isCompleted)
            XCTAssertEqual(after.map(\.id), before.map(\.id), name)
            XCTAssertEqual(after.map(\.effectiveDate), before.map(\.effectiveDate), name)
            XCTAssertEqual(after.map(\.isPaused), try numbers(before).map { ($0 >= first && $0 <= last) }, name)
        }
    }

    func testPastPauseAcrossAScheduleChangeKeepsVersions() throws {
        var item = try routine(done: [1, 2, 3])
        try item.changeSchedule(to: daily, start: at(6, 18), today: day(6), at: now)
        try item.completeOccurrence(on: day(8), today: day(8), at: now)
        let schedule = try XCTUnwrap(item.schedule)
        _ = try item.confirmPastPause(from: day(4), through: day(7), today: day(8), at: now)
        XCTAssertEqual(item.schedule?.versions, schedule.versions)
        XCTAssertEqual(try streak(item, on: 8), 4)
        XCTAssertEqual(try occurrences(item, 1, 8).map(\.scheduleVersionID), [item.id, item.id, item.id, schedule.versions[1].id])
    }

    func testPastPauseCanBeOpenAndIsCheckedLikeAnyOther() throws {
        var item = try routine(done: [1, 2, 3])
        _ = try item.confirmPastPause(from: day(4), today: day(8), at: now)
        XCTAssertTrue(item.isPaused(on: try day(20)))
        XCTAssertEqual(try streak(item, on: 8), 3)
        assertRefused(item, .overlappingPause(firstDay: try day(2))) {
            _ = try $0.confirmPastPause(from: self.day(2), through: self.day(5), today: self.day(8), at: self.now)
        }
        assertRefused(item, .invalidDayRange(first: try day(3), last: try day(2))) {
            _ = try $0.confirmPastPause(from: self.day(3), through: self.day(2), today: self.day(8), at: self.now)
        }
        assertRefused(try routine(), .notInPast(day: try day(8), today: try day(8))) {
            _ = try $0.confirmPastPause(from: self.day(8), today: self.day(8), at: self.now)
        }
        // Ending it as usual needs no confirmation, because no past day changes.
        try item.resume(on: day(8), today: day(8), at: now)
        XCTAssertEqual(item.pauses.map(\.lastDay), [try day(7)])
    }

    func testAMistakenPastPauseCanBeCorrected() throws {
        let original = try routine(done: [1, 2, 3, 6])
        var item = original
        _ = try item.confirmPastPause(from: day(4), through: day(5), today: day(6), at: now)
        XCTAssertEqual(try streak(item, on: 6), 4)
        assertRefused(item, .pauseInPast(day: try day(5), today: try day(6))) {
            try $0.resume(on: self.day(5), today: self.day(6), at: self.now)
        }
        var shorter = item
        let entry = try shorter.confirmPastResume(on: day(5), today: day(6), at: now)
        XCTAssertEqual(try streak(shorter, on: 6), 1, "the 5th was missed")
        XCTAssertEqual(entry.summary, "Resumed on 2026-01-05, recorded on 2026-01-06. The pause was from 2026-01-04 through 2026-01-05.")
        _ = try item.confirmPastResume(on: day(4), today: day(6), at: now)
        XCTAssertEqual(item.pauses, [])
        XCTAssertEqual(item.exceptions, original.exceptions)
        XCTAssertEqual(try streak(item, on: 6), 1)
        assertRefused(item, .notPaused(day: try day(4))) { _ = try $0.confirmPastResume(on: self.day(4), today: self.day(6), at: self.now) }
    }

    func testPastPauseOfATask() throws {
        var task = try TaskItem(title: "T", recurrenceRule: daily, recurrenceStart: at(1))
        let entry = try task.confirmPastPause(from: day(2), today: day(5), at: now)
        XCTAssertEqual([entry.entityType, entry.summary], ["task", "Paused from 2026-01-02 with no end, recorded on 2026-01-05."])
        let preview = try engine.preview(from: TaskItem(title: "T"), to: task, asOf: noon(5))
        XCTAssertNil(preview.after.streak)
        XCTAssertEqual(preview.after.series.map(\.paused), [3])
    }

    // MARK: Decision 2, changes on the same day

    func testChangeAfterTodayWasCompletedBeginsTomorrow() throws {
        let item = try routine(done: Array(1...10))
        XCTAssertEqual(item.scheduleChangeStart(today: try day(10)), .init(day: try day(11), reason: .todayAlreadyCompleted))
        XCTAssertEqual(item.scheduleChangeStart(effectiveFrom: try day(10), today: try day(10))?.reason, .todayAlreadyCompleted)

        var proposed = item
        try proposed.changeSchedule(to: daily, start: at(10, 18), today: day(10), at: now)
        XCTAssertEqual(proposed.scheduleChanges.map(\.effectiveFrom), [try day(11)])
        let found = try occurrences(proposed, 9, 12)
        XCTAssertEqual(found.map(\.effectiveDate), try [at(9), at(10), at(11, 18), at(12, 18)].map { $0.date(in: .gmt) })
        XCTAssertEqual(found.map(\.scheduleVersionID), [item.id, item.id, proposed.scheduleChanges[0].id, proposed.scheduleChanges[0].id])
        let preview = try engine.preview(from: item, to: proposed, asOf: noon(10))
        XCTAssertEqual(preview.newScheduleBegins, try day(11))
        XCTAssertEqual(preview.before, preview.after, "today and the streak stay as they are")

        // Undoing today brings back the old schedule's occurrence, not a new one.
        try proposed.undoOccurrence(on: day(10), today: day(10), at: now)
        XCTAssertEqual(try occurrences(proposed, 10, 10).map(\.effectiveDate), [try at(10).date(in: .gmt)])
    }

    /// The start sets the rhythm. Moving it to tomorrow would turn "every Monday" into "every Tuesday".
    func testChangeAfterTodayWasCompletedKeepsTheRhythm() throws {
        for (rule, expected) in [
            (RecurrenceRule(frequency: .weekly), [5, 12, 19]), (.init(frequency: .everyXDays, interval: 5), [5, 10, 15, 20])
        ] {
            var item = try routine(done: Array(1...5))
            try item.changeSchedule(to: rule, start: at(5, 18), today: day(5), at: now)
            XCTAssertEqual(try numbers(occurrences(item, 5, 20)), expected)
            XCTAssertEqual(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(item)), item)
        }
    }

    func testAnOccurrenceMovedToTodayAndCompletedCountsAsToday() throws {
        var item = try routine(.init(frequency: .weekly), from: 5)
        try item.moveOccurrence(on: day(5), to: at(6), today: day(5), at: now)
        try item.completeOccurrence(on: day(5), today: day(5), at: now)
        XCTAssertEqual(item.scheduleChangeStart(today: try day(6))?.reason, .todayAlreadyCompleted)
        try item.changeSchedule(to: daily, start: at(6), today: day(6), at: now)
        XCTAssertEqual(try numbers(occurrences(item, 5, 8)), [5, 7, 8], "nothing is added to the 6th")
    }

    func testChangeWhileTodayIsOpenBeginsTodayOrWhenAsked() throws {
        let item = try routine(done: Array(1...9))
        XCTAssertEqual(item.scheduleChangeStart(today: try day(10)), .init(day: try day(10), reason: .today))
        XCTAssertEqual(item.scheduleChangeStart(effectiveFrom: try day(11), today: try day(10)), .init(day: try day(11), reason: .laterDay))

        // From today: the preview shows that today's 9:00 becomes 18:00.
        var fromToday = item
        try fromToday.changeSchedule(to: daily, start: at(10, 18), today: day(10), at: now)
        var preview = try engine.preview(from: item, to: fromToday, asOf: noon(10))
        XCTAssertEqual(preview.newScheduleBegins, try day(10))
        XCTAssertEqual(preview.before.today.map(\.effectiveDate), [try at(10).date(in: .gmt)])
        XCTAssertEqual(preview.after.today.map(\.effectiveDate), [try at(10, 18).date(in: .gmt)])

        // From today, with a rule that has nothing today: the preview shows that it disappears.
        var weekly = item
        try weekly.changeSchedule(to: .init(frequency: .selectedWeekdays, weekdays: [.monday]), start: at(10), today: day(10), at: now)
        preview = try engine.preview(from: item, to: weekly, asOf: noon(10))
        XCTAssertEqual([preview.before.today.count, preview.after.today.count], [1, 0])

        // From tomorrow: today keeps the old schedule.
        var fromTomorrow = item
        try fromTomorrow.changeSchedule(to: daily, start: at(11, 18), effectiveFrom: day(11), today: day(10), at: now)
        preview = try engine.preview(from: item, to: fromTomorrow, asOf: noon(10))
        XCTAssertEqual(preview.newScheduleBegins, try day(11))
        XCTAssertEqual(preview.before.today, preview.after.today)
    }

    // MARK: Decision 3, limits for the whole series

    private func progress(_ routine: Routine, on number: Int) throws -> [SeriesProgress] {
        try engine.seriesProgress(for: routine, asOf: noon(number))
    }

    /// The example from the review: 10 in total, 6 done, the weekday changes, 4 remain.
    func testFourOfTenRemainAfterChangingTheWeekday() throws {
        var item = try routine(.init(frequency: .weekly, occurrenceLimit: 10), from: 5, done: [5, 12, 19, 26, 33, 40])
        var expected = SeriesProgress(seriesID: item.id, occurrenceLimit: 10, completed: 6, skipped: 0, missed: 0, paused: 0)
        XCTAssertEqual(try progress(item, on: 41), [expected])
        XCTAssertEqual(expected.remaining, 4)
        let original = item
        try item.changeSchedule(to: .init(frequency: .selectedWeekdays, weekdays: [.thursday]), start: at(41), today: day(41), at: now)
        XCTAssertEqual(try progress(item, on: 41), [expected])
        XCTAssertEqual(try numbers(occurrences(item, 1, 300)), [5, 12, 19, 26, 33, 40, 43, 50, 57, 64])
        let preview = try engine.preview(from: original, to: item, asOf: noon(41))
        XCTAssertEqual(preview.before.series, preview.after.series)

        for number in [43, 50, 57, 64] { try item.completeOccurrence(on: day(number), today: day(number), at: now) }
        expected = SeriesProgress(seriesID: item.id, occurrenceLimit: 10, completed: 10, skipped: 0, missed: 0, paused: 0)
        XCTAssertEqual(try progress(item, on: 70), [expected])
        XCTAssertEqual(expected.remaining, 0)
    }

    func testLimitAcrossSeveralChangesAStopAndEachKindOfOccurrence() throws {
        var item = try routine(.init(frequency: .daily, occurrenceLimit: 12), done: [1, 2])
        try item.skipOccurrence(on: day(3), today: day(3), at: now)                                               // 4 is missed
        try item.changeSchedule(to: daily, start: at(5, 10), today: day(5), at: now)
        try item.completeOccurrence(on: day(5), today: day(5), at: now)
        try item.pause(from: day(6), through: day(7), today: day(6), at: now)
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(8), today: day(8), at: now)
        try item.completeOccurrence(on: day(8), today: day(8), at: now)
        try item.stopRepeating(from: day(9), today: day(8), at: now)
        XCTAssertEqual(try progress(item, on: 20).map(\.remaining), [6], "a stop and a pause use nothing up")
        try item.changeSchedule(to: daily, start: at(20), today: day(20), at: now)
        XCTAssertEqual(
            try progress(item, on: 20),
            [.init(seriesID: item.id, occurrenceLimit: 12, completed: 4, skipped: 1, missed: 1, paused: 2)]
        )
        XCTAssertEqual(try numbers(occurrences(item, 9, 60)), [20, 21, 22, 23, 24, 25])
        XCTAssertEqual(item.schedule?.series.count, 1)
        XCTAssertEqual(item.schedule?.series[0].versionIDs.count, 5)
    }

    func testDaysCompletedAheadCountOnce() throws {
        // 1 to 4, and ahead of time 7 and 9. The 7th exists in the new schedule too, the 9th does not.
        var item = try routine(.init(frequency: .daily, occurrenceLimit: 10), done: [1, 2, 3, 4, 7, 9])
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(5), today: day(5), at: now)
        // The 5th begins the new schedule, so the 9th is also one of its days: 5, 7, 9, 11, 13, ...
        XCTAssertEqual(try numbers(occurrences(item, 1, 60)), [1, 2, 3, 4, 5, 7, 9, 11, 13, 15])
        XCTAssertEqual(try progress(item, on: 5).map(\.remaining), [4])
        // Undoing one that was done ahead gives the day back to the new schedule. The total stays 10.
        try item.undoOccurrence(on: day(9), today: day(9), at: now)
        XCTAssertEqual(try numbers(occurrences(item, 1, 60)), [1, 2, 3, 4, 5, 7, 9, 11, 13, 15])
        XCTAssertEqual(try progress(item, on: 5).map(\.remaining), [5])
    }

    func testLimitCannotChangeWithTheSchedule() throws {
        let item = try routine(.init(frequency: .daily, occurrenceLimit: 10))
        for limit in [3, 11] {
            assertRefused(item, .occurrenceLimitBelongsToSeries(limit: 10)) {
                try $0.changeSchedule(to: .init(frequency: .daily, occurrenceLimit: limit), start: self.at(5), today: self.day(5), at: self.now)
            }
        }
        assertRefused(try routine(), .occurrenceLimitBelongsToSeries(limit: nil)) {
            try $0.changeSchedule(to: .init(frequency: .daily, occurrenceLimit: 3), start: self.at(5), today: self.day(5), at: self.now)
        }
        var same = item
        XCTAssertNoThrow(try same.changeSchedule(to: item.recurrenceRule, start: at(5), today: day(5), at: now))
    }

    func testStartingANewSeriesRestartsTheCountOnly() throws {
        let item = try routine(.init(frequency: .daily, occurrenceLimit: 10), done: Array(1...6))
        var restarted = item
        try restarted.startNewSeries(with: .init(frequency: .daily, occurrenceLimit: 3), start: at(7), today: day(7), at: now)
        XCTAssertEqual(try numbers(occurrences(restarted, 1, 60)), Array(1...9))
        XCTAssertEqual(restarted.exceptions.map(\.completedAt), item.exceptions.map(\.completedAt))
        // The consequences, before confirming.
        let preview = try engine.preview(from: item, to: restarted, asOf: noon(7))
        XCTAssertFalse(preview.changesStreak)
        XCTAssertEqual(preview.before.series.map(\.remaining), [4])
        XCTAssertEqual(preview.after.series.map(\.completed), [6, 0])
        XCTAssertEqual(preview.after.series.map(\.occurrenceLimit), [10, 3])
        XCTAssertEqual(preview.after.series.last?.remaining, 3)
        // Later changes continue the new series.
        try restarted.changeSchedule(to: daily, start: at(8, 18), today: day(8), at: now)
        XCTAssertEqual(try numbers(occurrences(restarted, 1, 60)), Array(1...9))
        XCTAssertEqual(restarted.schedule?.series.map(\.versionIDs.count), [1, 2])
        XCTAssertEqual(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(restarted)), restarted)

        var unlimited = item
        try unlimited.startNewSeries(with: daily, start: at(7), today: day(7), at: now)
        XCTAssertEqual(try progress(unlimited, on: 7).map(\.remaining), [4, nil])
    }

    func testLimitWithEndDatesAndOlderCompletions() throws {
        // The first schedule ended early, so it used only three.
        var item = try routine(.init(frequency: .daily, end: .onDay(try day(3)), occurrenceLimit: 5))
        item.completionHistory = [try noon(2)]
        try item.changeSchedule(to: daily, start: at(10), today: day(10), at: now)
        XCTAssertEqual(try numbers(occurrences(item, 1, 60)), [1, 2, 3, 10, 11])
        XCTAssertEqual(try progress(item, on: 10), [.init(seriesID: item.id, occurrenceLimit: 5, completed: 1, skipped: 0, missed: 2, paused: 0)])

        var task = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily, occurrenceLimit: 3), recurrenceStart: at(1))
        try task.completeOccurrence(on: day(1), today: day(1), at: now)
        try task.changeSchedule(to: daily, start: at(2, 18), today: day(2), at: now)
        XCTAssertEqual(try engine.seriesProgress(for: task, asOf: noon(2)).map(\.remaining), [2])
    }
}
