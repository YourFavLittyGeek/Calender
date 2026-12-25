import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// The definitive policy for limits and streaks. All dates are in January 2026, and the clock is fixed.
final class PolicyCorrectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_600_000)
    private let daily = RecurrenceRule(frequency: .daily)
    private let engine: RecurrenceEngine = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return RecurrenceEngine(calendar: calendar)
    }()

    private func day(_ number: Int) throws -> LocalDay { try LocalDay(year: 2026, month: 1, day: 1).adding(days: number - 1) }
    private func at(_ number: Int, _ hour: Int = 9) throws -> LocalDateTime { try LocalDateTime(day: day(number), hour: hour) }
    private func noon(_ number: Int) throws -> Date { try at(number, 12).date(in: .gmt) }
    private func complete(_ item: inout Routine, _ numbers: Int...) throws {
        for number in numbers { try item.completeOccurrence(on: day(number), today: day(number), at: now) }
    }
    private func skip(_ item: inout Routine, _ number: Int) throws { try item.skipOccurrence(on: day(number), today: day(number), at: now) }
    private func undo(_ item: inout Routine, _ number: Int) throws { try item.undoOccurrence(on: day(number), today: day(number), at: now) }
    /// Daily from 1 January.
    private func routine(limit: Int? = nil, done: [Int] = []) throws -> Routine {
        var item = try Routine(title: "R", recurrenceRule: .init(frequency: .daily, occurrenceLimit: limit), start: at(1))
        for number in done { try complete(&item, number) }
        return item
    }
    private func pausePast(_ item: inout Routine, _ first: Int, _ last: Int, on today: Int) throws {
        _ = try item.confirmPastPause(from: day(first), through: day(last), today: day(today), at: now)
    }
    private func streak(_ item: Routine, on number: Int) throws -> Int { try engine.currentStreak(for: item, asOf: noon(number)) }
    private func remaining(_ item: Routine, on number: Int) throws -> [Int?] {
        try engine.seriesProgress(for: item, asOf: noon(number)).map(\.remaining)
    }
    /// All days that have an occurrence, including completed ones on paused days.
    private func days(_ item: Routine, through last: Int = 60) throws -> [Int] {
        let range = DateInterval(start: try day(1).start(in: .gmt), end: try day(last + 1).start(in: .gmt).addingTimeInterval(-1))
        let first = try day(1).daysSinceEpoch
        return try engine.occurrences(for: item, within: range).map { $0.id.originalDay.daysSinceEpoch - first + 1 }
    }

    // MARK: Limit

    func testLimit01CompletedUsesOne() throws {
        XCTAssertEqual(try remaining(routine(limit: 10, done: [1]), on: 1), [9])
    }

    func testLimit02MissedUsesOne() throws {
        XCTAssertEqual(try remaining(routine(limit: 10), on: 2), [9])
    }

    func testLimit03SkippedUsesOne() throws {
        var item = try routine(limit: 10)
        try skip(&item, 1)
        XCTAssertEqual(try remaining(item, on: 1), [9])
        XCTAssertEqual(try days(item), Array(2...10))
    }

    func testLimit04PausedAndNotCompletedUsesNone() throws {
        var item = try routine(limit: 5, done: [1, 2])
        try item.pause(from: day(3), through: day(6), today: day(3), at: now)
        XCTAssertEqual(try remaining(item, on: 7), [3])
        XCTAssertEqual(try days(item), [1, 2, 7, 8, 9], "the series goes on for as long as it was paused")
        // An open pause uses nothing either, however long it lasts.
        try item.pause(from: day(8), today: day(7), at: now)
        XCTAssertEqual(try remaining(item, on: 900), [2])
        XCTAssertEqual(try days(item, through: 900), [1, 2, 7])
        try item.resume(on: day(800), today: day(800), at: now)
        XCTAssertEqual(try days(item, through: 900), [1, 2, 7, 800, 801])
    }

    func testLimit05CompletedDuringAPauseUsesOne() throws {
        var item = try routine(limit: 5, done: [1, 2])
        try item.pause(from: day(3), through: day(6), today: day(3), at: now)
        try complete(&item, 4)
        XCTAssertEqual(try remaining(item, on: 7), [2])
        XCTAssertEqual(try days(item), [1, 2, 4, 7, 8])
    }

    func testLimit06MovingUsesNoExtra() throws {
        var item = try routine(limit: 5, done: [1])
        try item.moveOccurrence(on: day(3), to: at(9), today: day(3), at: now)
        XCTAssertEqual(try remaining(item, on: 2), [4])
        XCTAssertEqual(try days(item).sorted(), [1, 2, 3, 4, 5])
        try complete(&item, 3)
        XCTAssertEqual(try remaining(item, on: 9), [0], "1 and 3 completed; 2, 4 and 5 missed")
        // The day it was moved to decides whether it is paused.
        var paused = try routine(limit: 3)
        try paused.moveOccurrence(on: day(2), to: at(6), today: day(2), at: now)
        try paused.pause(from: day(6), through: day(7), today: day(1), at: now)
        XCTAssertEqual(try days(paused), [1, 3, 4])
    }

    func testLimit07ScheduleChangesKeepTheLimit() throws {
        var item = try routine(limit: 6, done: [1, 2])
        try item.pause(from: day(3), through: day(4), today: day(3), at: now)
        try item.changeSchedule(to: daily, start: at(5, 18), today: day(5), at: now)
        try complete(&item, 5)
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 2), start: at(6), today: day(6), at: now)
        XCTAssertEqual(try remaining(item, on: 6), [3])
        XCTAssertEqual(try days(item), [1, 2, 5, 6, 8, 10])
    }

    func testLimit08OnlyANewSeriesStartsOver() throws {
        var item = try routine(limit: 4, done: [1, 2])
        try item.pause(from: day(3), through: day(4), today: day(3), at: now)
        try item.startNewSeries(with: .init(frequency: .daily, occurrenceLimit: 3), start: at(5), today: day(5), at: now)
        XCTAssertEqual(try remaining(item, on: 5), [2, 3])
        XCTAssertEqual(try days(item), [1, 2, 5, 6, 7])
    }

    func testLimit09PastPauseGivesBackWhatWasMissed() throws {
        var item = try routine(limit: 6, done: [1, 2, 5])
        XCTAssertEqual(try remaining(item, on: 6), [1])
        try pausePast(&item, 3, 5, on: 6)
        XCTAssertEqual(try remaining(item, on: 6), [3], "3 and 4 are given back, the completed 5 is not")
        XCTAssertEqual(try days(item), [1, 2, 5, 6, 7, 8])
    }

    func testLimit10RemovingAPastPauseCountsAgain() throws {
        let original = try routine(limit: 6, done: [1, 2, 5])
        var item = original
        try pausePast(&item, 3, 5, on: 6)
        _ = try item.confirmPastResume(on: day(3), today: day(6), at: now)
        XCTAssertEqual(try remaining(item, on: 6), [1])
        XCTAssertEqual(try days(item), try days(original))
    }

    /// Limit 10: 3 completed, 2 missed, 1 skipped, 2 paused, 1 completed during the pause.
    func testLimitExampleFromTheDecision() throws {
        var item = try routine(limit: 10, done: [1, 2, 3])
        try skip(&item, 6)
        try item.pause(from: day(7), through: day(9), today: day(7), at: now)
        try complete(&item, 8)
        let progress = try XCTUnwrap(engine.seriesProgress(for: item, asOf: noon(10)).first)
        XCTAssertEqual([progress.completed, progress.missed, progress.skipped, progress.paused], [4, 2, 1, 2])
        XCTAssertEqual(progress.remaining, 3)
        XCTAssertEqual(try days(item), [1, 2, 3, 4, 5, 8, 10, 11, 12])
    }

    /// Without the pause the series ends earlier. What was done after that end is still there.
    func testRemovingAPauseNeverHidesACompletion() throws {
        var item = try routine(limit: 3, done: [1])
        try item.pause(from: day(2), through: day(3), today: day(2), at: now)
        try complete(&item, 4, 5)
        XCTAssertEqual(try days(item), [1, 4, 5])
        _ = try item.confirmPastResume(on: day(2), today: day(5), at: now)
        XCTAssertEqual(try days(item), [1, 2, 3, 4, 5], "2 and 3 were missed, 4 and 5 were done")
        XCTAssertEqual(try remaining(item, on: 5), [0])
        XCTAssertEqual(try streak(item, on: 5), 2)
    }

    /// Older completions have no occurrence, only a time. On a paused day they still count.
    func testOlderCompletionDuringAPauseUsesOne() throws {
        var item = try routine(limit: 4)
        item.completionHistory = try [1, 3].map { try noon($0) }
        try item.pause(from: day(2), through: day(5), today: day(1), at: now)
        XCTAssertEqual(try days(item), [1, 3, 6, 7])
        XCTAssertEqual(try remaining(item, on: 6), [2])
        XCTAssertEqual(try streak(item, on: 6), 2)
    }

    func testASkippedDayStaysSkippedWhenAPauseIsAddedLater() throws {
        var item = try routine(limit: 5, done: [1])
        try skip(&item, 2)
        try pausePast(&item, 2, 3, on: 4)
        let progress = try XCTUnwrap(engine.seriesProgress(for: item, asOf: noon(4)).first)
        XCTAssertEqual([progress.skipped, progress.paused, progress.remaining], [1, 1, 3])
        XCTAssertEqual(try days(item), [1, 4, 5, 6])
    }

    // MARK: Streak

    func testStreak01CompletionAdds() throws {
        XCTAssertEqual(try streak(routine(done: [1]), on: 1), 1)
        XCTAssertEqual(try streak(routine(done: [1, 2]), on: 2), 2)
    }

    func testStreak02MissedBreaks() throws {
        XCTAssertEqual(try streak(routine(done: [1, 2, 4]), on: 4), 1)
    }

    func testStreak03SkipIsNeutral() throws {
        var item = try routine(done: [1, 2, 4])
        try skip(&item, 3)
        XCTAssertEqual(try streak(item, on: 4), 3)
    }

    func testStreak04PausedAndNotCompletedIsNeutral() throws {
        var item = try routine(done: [1, 2])
        try item.pause(from: day(3), through: day(5), today: day(3), at: now)
        XCTAssertEqual(try streak(item, on: 5), 2)
        try complete(&item, 6)
        XCTAssertEqual(try streak(item, on: 6), 3)
    }

    func testStreak05CompletedDuringAPauseAdds() throws {
        var item = try routine(done: [1, 2])
        try item.pause(from: day(3), through: day(5), today: day(3), at: now)
        try complete(&item, 4)
        XCTAssertEqual(try streak(item, on: 5), 3)
        XCTAssertEqual(try days(item, through: 6), [1, 2, 4, 6], "no second occurrence")
        XCTAssertEqual(item.exceptions.last?.scheduleVersionID, item.id)
        XCTAssertEqual(item.exceptions.last?.completedAt, now)
    }

    func testStreak06And07PastPauseKeepsCompletionsAndTheirEffect() throws {
        let original = try routine(done: [1, 2, 3, 5, 6])
        var item = original
        XCTAssertEqual(try streak(item, on: 6), 2)
        try pausePast(&item, 3, 5, on: 6)
        XCTAssertEqual(item.exceptions, original.exceptions)
        XCTAssertEqual(try days(item, through: 6), [1, 2, 3, 5, 6])
        XCTAssertEqual(try streak(item, on: 6), 5, "3 and 5 still count, and 4 no longer interrupts")
    }

    func testStreak08RemovingAPauseRestoresTheStreak() throws {
        var item = try routine(done: [1, 2, 3, 5, 6])
        try pausePast(&item, 3, 5, on: 6)
        _ = try item.confirmPastResume(on: day(3), today: day(6), at: now)
        XCTAssertEqual(try streak(item, on: 6), 2)
    }

    func testStreak09ScheduleChangeKeepsTheStreak() throws {
        var item = try routine(done: [1, 2, 3])
        try item.pause(from: day(4), through: day(6), today: day(4), at: now)
        try complete(&item, 5)
        try item.changeSchedule(to: .init(frequency: .everyXDays, interval: 3), start: at(7, 18), today: day(7), at: now)
        try complete(&item, 7)
        XCTAssertEqual(try streak(item, on: 9), 5)
    }

    func testStreak10TravelKeepsDaysAndStreak() throws {
        var item = try routine(limit: 8, done: [1, 2])
        try item.pause(from: day(3), through: day(5), today: day(3), at: now)
        try complete(&item, 4, 6)
        for name in ["Pacific/Kiritimati", "Asia/Tokyo", "UTC", "America/New_York", "Pacific/Pago_Pago"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: name))
            let engine = RecurrenceEngine(calendar: calendar)
            let range = DateInterval(start: try day(1).start(in: calendar.timeZone), end: try day(30).start(in: calendar.timeZone))
            XCTAssertEqual(
                try engine.occurrences(for: item, within: range).map(\.id.originalDay),
                try [1, 2, 4, 6, 7, 8, 9, 10].map { try day($0) }, name
            )
            XCTAssertEqual(try engine.currentStreak(for: item, asOf: at(6, 12).date(in: calendar.timeZone)), 4, name)
        }
    }

    // MARK: History and safety

    private func assertRefused(
        _ item: Routine, _ expected: DomainError, line: UInt = #line, _ change: (inout Routine) throws -> Void
    ) {
        var copy = item
        XCTAssertThrowsError(try change(&copy), line: line) { XCTAssertEqual($0 as? DomainError, expected, line: line) }
        XCTAssertEqual(copy, item, "a refused change must change nothing", line: line)
    }
    private func propose(
        _ item: Routine, on today: Int, _ change: (inout Routine) throws -> ActivityLogEntry
    ) throws -> ProposedCorrection<Routine> {
        try engine.proposeCorrection(of: item, asOf: noon(today), change)
    }

    func testSafety01PastCorrectionsNeedConfirmation() throws {
        var item = try routine(done: [1, 2])
        try skip(&item, 3)
        let past = DomainError.occurrenceInPast(day: try day(4), today: try day(6))
        assertRefused(item, past) { try $0.completeOccurrence(on: self.day(4), today: self.day(6), at: self.now) }
        assertRefused(item, past) { try $0.skipOccurrence(on: self.day(4), today: self.day(6), at: self.now) }
        assertRefused(item, past) { try $0.moveOccurrence(on: self.day(4), to: self.at(7), today: self.day(6), at: self.now) }
        assertRefused(item, past) { try $0.moveOccurrence(on: self.day(6), to: self.at(4), today: self.day(6), at: self.now) }
        assertRefused(item, .occurrenceInPast(day: try day(3), today: try day(6))) {
            try $0.undoOccurrence(on: self.day(3), today: self.day(6), at: self.now)
        }
        // And today needs none, so that it is not logged as a correction.
        let notPast = DomainError.notInPast(day: try day(6), today: try day(6))
        assertRefused(item, notPast) { _ = try $0.confirmPastSkip(on: self.day(6), today: self.day(6), at: self.now) }
        assertRefused(item, notPast) {
            _ = try $0.confirmPastCompletion(on: self.day(6), completedAt: self.now, today: self.day(6), at: self.now)
        }
        // Where it takes place decides, not where it was planned.
        try item.moveOccurrence(on: day(5), to: at(6), today: day(5), at: now)
        XCTAssertNoThrow(try item.completeOccurrence(on: day(5), today: day(6), at: now))
        assertRefused(item, .occurrenceInPast(day: try day(6), today: try day(7))) {
            try $0.undoOccurrence(on: self.day(5), today: self.day(7), at: self.now)
        }
    }

    func testSafety02EntriesDescribeTheCorrectionAndItsEffect() throws {
        let item = try routine(limit: 9, done: [1, 2, 4, 5])
        let doneAt = try at(3, 20).date(in: .gmt), corrected = now + 500
        let completion = try propose(item, on: 5) {
            try $0.confirmPastCompletion(on: day(3), completedAt: doneAt, today: day(5), at: corrected)
        }
        XCTAssertEqual([completion.preview.before.streak, completion.preview.after.streak], [2, 5])
        XCTAssertEqual(completion.preview.after.series.map(\.remaining), [4], "a missed one had already been used")
        let entry = completion.entry
        XCTAssertEqual([entry.entityType, entry.action], ["routine", "completedInPast"])
        XCTAssertEqual([entry.entityID], [item.id])
        XCTAssertEqual(entry.actor, .user)
        XCTAssertEqual(entry.timestamp, corrected, "when it was corrected")
        XCTAssertEqual(completion.item.exceptions.last?.completedAt, doneAt, "when it was done")
        XCTAssertEqual(completion.item.updatedAt, corrected)
        XCTAssertEqual(entry.summary, "Occurrence of 2026-01-03: open → completed at 2026-01-03T20:00:00Z. "
            + "Corrected on 2026-01-05. Streak 2 → 5.")

        let skipped = try propose(item, on: 5) { try $0.confirmPastSkip(on: day(3), today: day(5), at: corrected) }
        XCTAssertEqual(skipped.entry.summary, "Occurrence of 2026-01-03: open → skipped. Corrected on 2026-01-05. Streak 2 → 4.")
        // Undoing removes the completion time from the occurrence, so the entry keeps it.
        let undone = try propose(completion.item, on: 5) { try $0.confirmPastUndo(on: day(3), today: day(5), at: corrected) }
        XCTAssertEqual(undone.entry.action, "undoneInPast")
        XCTAssertEqual(undone.entry.summary, "Occurrence of 2026-01-03: completed at 2026-01-03T20:00:00Z → open. "
            + "Corrected on 2026-01-05. Streak 5 → 2.")
        let moved = try propose(item, on: 5) { try $0.confirmPastMove(on: day(3), to: at(8), today: day(5), at: corrected) }
        XCTAssertEqual(moved.entry.summary, "Occurrence of 2026-01-03: open → open, moved to 2026-01-08. "
            + "Corrected on 2026-01-05. Streak 2 → 4. Left of the limit: 4 → 5.")
        let paused = try propose(item, on: 5) { try $0.confirmPastPause(from: day(3), through: day(3), today: day(5), at: corrected) }
        XCTAssertEqual(paused.entry.summary, "Paused from 2026-01-03 through 2026-01-03, recorded on 2026-01-05. "
            + "Streak 2 → 4. Left of the limit: 4 → 5.")
    }

    func testSafety03UndoRestoresTheStateBefore() throws {
        var item = try routine(limit: 9, done: [1, 2, 4])
        try item.moveOccurrence(on: day(5), to: at(3, 15), today: day(3), at: now)
        for (number, correction) in [
            (3, { try $0.confirmPastCompletion(on: self.day(3), completedAt: self.now, today: self.day(6), at: self.now) }),
            (3, { try $0.confirmPastSkip(on: self.day(3), today: self.day(6), at: self.now) }),
            (3, { try $0.confirmPastMove(on: self.day(3), to: self.at(7), today: self.day(6), at: self.now) }),
            (5, { try $0.confirmPastCompletion(on: self.day(5), completedAt: self.now, today: self.day(6), at: self.now) })
        ] as [(Int, (inout Routine) throws -> ActivityLogEntry)] {
            let done = try propose(item, on: 6, correction).item
            XCTAssertNotEqual(done.exceptions, item.exceptions)
            let undone = try propose(done, on: 6) { try $0.confirmPastUndo(on: day(number), today: day(6), at: now) }.item
            XCTAssertEqual(undone.exceptions, item.exceptions)
            XCTAssertEqual(try days(undone), try days(item))
            XCTAssertEqual(try streak(undone, on: 6), try streak(item, on: 6))
            XCTAssertEqual(try remaining(undone, on: 6), try remaining(item, on: 6))
        }
    }

    func testSafety04RepeatingAnActionAddsNothing() throws {
        var item = try routine(done: [1, 2])
        try item.pause(from: day(3), through: day(4), today: day(3), at: now)
        try complete(&item, 3)
        let once = item
        try item.completeOccurrence(on: day(3), today: day(3), at: now + 60)
        XCTAssertEqual(item, once)
        XCTAssertEqual(try days(item, through: 5), [1, 2, 3, 5])
        assertRefused(item, .occurrenceAlreadyCompleted(originalDay: try day(3))) {
            _ = try $0.confirmPastCompletion(on: self.day(3), completedAt: self.now, today: self.day(6), at: self.now)
        }
        try pausePast(&item, 5, 5, on: 6)
        assertRefused(item, .overlappingPause(firstDay: try day(5))) { try self.pausePast(&$0, 5, 5, on: 6) }
    }

    func testSafety05UnsafeCorrectionsChangeNothing() throws {
        var item = try Routine(title: "R", recurrenceRule: .init(frequency: .everyXDays, interval: 2, occurrenceLimit: 3), start: at(1))
        try complete(&item, 1)
        // The 4th is not one of its days, and the 7th is after the third and last.
        for number in [4, 7] {
            XCTAssertThrowsError(try propose(item, on: 9) {
                try $0.confirmPastCompletion(on: day(number), completedAt: now, today: day(9), at: now)
            }) { XCTAssertEqual($0 as? DomainError, .noOccurrence(originalDay: try! day(number))) }
        }
        assertRefused(item, .completionInFuture(now + 1)) {
            _ = try $0.confirmPastCompletion(on: self.day(3), completedAt: self.now + 1, today: self.day(9), at: self.now)
        }
        assertRefused(item, .noOccurrenceRecord(originalDay: try day(3))) {
            _ = try $0.confirmPastUndo(on: self.day(3), today: self.day(9), at: self.now)
        }
        // Nothing is expected on a paused day, so skipping it would mean nothing but use up the limit.
        try pausePast(&item, 3, 4, on: 9)
        assertRefused(item, .occurrencePaused(originalDay: try day(3))) {
            _ = try $0.confirmPastSkip(on: self.day(3), today: self.day(9), at: self.now)
        }
        // 1, 5 and 7 have used all three. The 3rd was paused, and completing it would make four.
        try item.completeOccurrence(on: day(7), today: day(7), at: now)
        XCTAssertThrowsError(try propose(item, on: 9) {
            try $0.confirmPastCompletion(on: day(3), completedAt: now, today: day(9), at: now)
        }) { XCTAssertEqual($0 as? DomainError, .occurrenceLimitReached(limit: 3)) }

        var deleted = item
        deleted.deletedAt = now
        XCTAssertThrowsError(try propose(deleted, on: 9) { try $0.confirmPastSkip(on: day(5), today: day(9), at: now) })
    }

    func testSafety06CorrectionsKeepIdentityAndScheduleVersion() throws {
        var item = try routine(limit: 12, done: [1, 2])
        try item.changeSchedule(to: daily, start: at(5, 18), today: day(5), at: now)
        try complete(&item, 5)
        try pausePast(&item, 3, 6, on: 8)
        let new = item.scheduleChanges[0].id
        for (number, version) in [(3, item.id), (6, new), (7, new)] {
            let before = item
            item = try propose(item, on: 8) {
                try $0.confirmPastCompletion(on: day(number), completedAt: now, today: day(8), at: now)
            }.item
            XCTAssertEqual(item.schedule?.versions, before.schedule?.versions)
            XCTAssertEqual(Array(item.exceptions.dropLast()), before.exceptions, "no other occurrence changes")
            let record = try XCTUnwrap(item.exceptions.last)
            XCTAssertEqual([record.ownerID, record.scheduleVersionID], [item.id, version])
            XCTAssertEqual(record.originalDay, try day(number))
        }
        let range = DateInterval(start: try day(1).start(in: .gmt), end: try day(8).start(in: .gmt))
        XCTAssertEqual(
            try engine.occurrences(for: item, within: range).map(\.scheduleVersionID), [item.id, item.id, item.id, new, new, new]
        )
        XCTAssertEqual(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(item)), item)
    }

    func testEditingAPastPause() throws {
        var item = try routine(limit: 12, done: [1, 2, 6, 7])
        try pausePast(&item, 4, 4, on: 7)
        let id = item.pauses[0].id
        let longer = try propose(item, on: 7) {
            try $0.confirmPastPauseChange(id, from: day(3), through: day(6), today: day(7), at: now)
        }
        XCTAssertEqual(longer.item.pauses, [PausePeriod(id: id, firstDay: try day(3), lastDay: try day(6))])
        XCTAssertEqual(longer.item.exceptions, item.exceptions)
        XCTAssertEqual(longer.entry.action, "pauseChangedInPast")
        XCTAssertEqual(longer.entry.summary, "Pause from 2026-01-04 through 2026-01-04 → from 2026-01-03 through 2026-01-06. "
            + "Corrected on 2026-01-07. Streak 2 → 4. Left of the limit: 6 → 8.")
        XCTAssertEqual(longer.item.exceptions.map(\.completedAt), Array(repeating: now, count: 4))
        // And back again.
        let shorter = try propose(longer.item, on: 7) {
            try $0.confirmPastPauseChange(id, from: day(4), through: day(4), today: day(7), at: now)
        }
        XCTAssertEqual(shorter.item.pauses, item.pauses)
        XCTAssertEqual(shorter.preview.after, try engine.preview(from: item, to: item, asOf: noon(7)).after)

        assertRefused(item, .pauseUnchanged(id: id)) {
            _ = try $0.confirmPastPauseChange(id, from: self.day(4), through: self.day(4), today: self.day(7), at: self.now)
        }
        assertRefused(item, .unknownPause(id: item.id)) {
            _ = try $0.confirmPastPauseChange(item.id, from: self.day(4), today: self.day(7), at: self.now)
        }
        try pausePast(&item, 6, 6, on: 7)
        assertRefused(item, .overlappingPause(firstDay: try day(4))) {
            _ = try $0.confirmPastPauseChange(id, from: self.day(4), through: self.day(6), today: self.day(7), at: self.now)
        }
        // Only days from today on would change, so nothing in the past is corrected.
        try item.pause(from: day(7), through: day(9), today: day(7), at: now)
        assertRefused(item, .notInPast(day: try day(8), today: try day(7))) {
            _ = try $0.confirmPastPauseChange(item.pauses[2].id, from: self.day(7), through: self.day(7), today: self.day(7), at: self.now)
        }
    }

    func testPastCorrectionOfATask() throws {
        let task = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily, occurrenceLimit: 4), recurrenceStart: at(1))
        let proposal = try engine.proposeCorrection(of: task, asOf: noon(3)) {
            try $0.confirmPastCompletion(on: day(1), completedAt: now, today: day(3), at: now)
        }
        XCTAssertFalse(proposal.item.isCompleted, "only one occurrence is")
        XCTAssertNil(proposal.preview.after.streak)
        XCTAssertEqual(proposal.preview.after.series.map(\.completed), [1])
        XCTAssertEqual(proposal.entry.entityType, "task")
    }
}
