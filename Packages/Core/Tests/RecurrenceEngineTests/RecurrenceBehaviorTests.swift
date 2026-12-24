import XCTest
@testable import Domain
@testable import RecurrenceEngine

final class RecurrenceBehaviorTests: XCTestCase {
    private func engine(_ zone: String) -> RecurrenceEngine {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return RecurrenceEngine(calendar: calendar)
    }

    private func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) throws -> LocalDateTime {
        try LocalDateTime(day: LocalDay(year: year, month: month, day: day), hour: hour, minute: minute)
    }

    private func window(_ first: LocalDateTime, _ last: LocalDateTime, _ engine: RecurrenceEngine) -> DateInterval {
        DateInterval(start: first.date(in: engine.calendar.timeZone), end: last.date(in: engine.calendar.timeZone))
    }

    // MARK: Travel

    func testRoutineKeepsItsWallClockTimeAndIdentityWhenTravelling() throws {
        let routine = try Routine(title: "Walk", recurrenceRule: .init(frequency: .daily), start: local(2026, 3, 1))
        var identities: [[OccurrenceID]] = []
        for zone in ["America/New_York", "Asia/Tokyo", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            let engine = engine(zone)
            let occurrences = try engine.occurrences(
                for: routine, within: window(local(2026, 3, 5, 0), local(2026, 3, 10, 23), engine)
            )
            for occurrence in occurrences {
                XCTAssertEqual(LocalDateTime(occurrence.effectiveDate, in: engine.calendar.timeZone).hour, 9)
            }
            identities.append(occurrences.map(\.id))
        }
        XCTAssertEqual(identities[0].count, 6)
        XCTAssertEqual(Set(identities).count, 1)
    }

    func testCompletionsSurviveCrossingTheDateLine() throws {
        var routine = try Routine(title: "Journal", recurrenceRule: .init(frequency: .daily), start: local(2026, 3, 1, 22))
        let newYork = TimeZone(identifier: "America/New_York")!
        for day in 1...4 {
            // 22:00 in New York is already the next day in Tokyo.
            let start = try local(2026, 3, day, 22)
            routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: start.day, at: start.date(in: newYork))
        }
        let tokyo = engine("Asia/Tokyo")
        let now = try local(2026, 3, 5, 8).date(in: tokyo.calendar.timeZone)
        XCTAssertEqual(try tokyo.currentStreak(for: routine, asOf: now), 4)
    }

    func testMovedOccurrenceKeepsItsLocalTimeWhenTravelling() throws {
        var routine = try Routine(title: "Gym", recurrenceRule: .init(frequency: .weekly), start: local(2026, 3, 2))
        let original = try LocalDay(year: 2026, month: 3, day: 9)
        routine.exceptions.recordReschedule(ownerID: routine.id, originalDay: original, to: try local(2026, 3, 11, 18))
        for zone in ["America/Los_Angeles", "Asia/Kolkata"] {
            let engine = engine(zone)
            let found = try engine.occurrences(for: routine, within: window(local(2026, 3, 8), local(2026, 3, 14), engine))
            XCTAssertEqual(found.map { LocalDateTime($0.effectiveDate, in: engine.calendar.timeZone) }, [try local(2026, 3, 11, 18)])
            XCTAssertEqual(found.map(\.id.originalDay), [original])
        }
    }

    // MARK: Clock changes

    func testEveryDayAppearsOnceAcrossClockChanges() throws {
        // Lord Howe shifts by 30 minutes; Santiago skips midnight.
        for zone in ["America/New_York", "Europe/London", "Australia/Lord_Howe", "America/Santiago", "Asia/Kolkata"] {
            for hour in [0, 1, 2, 9, 23] {
                let engine = engine(zone)
                let occurrences = try engine.occurrences(
                    for: .init(frequency: .daily),
                    start: local(2026, 1, 1, hour, 30),
                    within: window(local(2026, 1, 1, 0), local(2026, 12, 31, 23, 59), engine)
                )
                XCTAssertEqual(occurrences.count, 365, "\(zone) \(hour):30")
                let days = occurrences.map { LocalDay(containing: $0.effectiveDate, in: engine.calendar.timeZone) }
                XCTAssertEqual(days, occurrences.map(\.id.originalDay), "\(zone) \(hour):30")
            }
        }
    }

    // MARK: Identity

    func testMovingTwiceKeepsOneOccurrenceWithItsOriginalIdentity() throws {
        let engine = engine("UTC")
        var routine = try Routine(title: "Gym", recurrenceRule: .init(frequency: .weekly), start: local(2026, 3, 2))
        let original = try LocalDay(year: 2026, month: 3, day: 9)
        routine.exceptions.recordReschedule(ownerID: routine.id, originalDay: original, to: try local(2026, 3, 11))
        routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: original, at: Date())
        routine.exceptions.recordReschedule(ownerID: routine.id, originalDay: original, to: try local(2026, 3, 12))

        XCTAssertEqual(routine.exceptions.count, 1)
        let found = try engine.occurrences(for: routine, within: window(local(2026, 3, 8), local(2026, 3, 14), engine))
        XCTAssertEqual(found.map(\.id), [OccurrenceID(ownerID: routine.id, originalDay: original)])
        XCTAssertEqual(found.map(\.isCompleted), [true])
        XCTAssertEqual(found.map(\.effectiveDate), [try local(2026, 3, 12).date(in: engine.calendar.timeZone)])
    }

    func testCompletingOneOfTwoOccurrencesOnADayLeavesTheOtherOpen() throws {
        let engine = engine("UTC")
        var routine = try Routine(title: "Gym", recurrenceRule: .init(frequency: .daily), start: local(2026, 3, 1))
        let third = try LocalDay(year: 2026, month: 3, day: 3)
        routine.exceptions.recordReschedule(ownerID: routine.id, originalDay: third, to: try local(2026, 3, 4, 15))
        routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: third, at: Date())
        let found = try engine.occurrences(for: routine, within: window(local(2026, 3, 4, 0), local(2026, 3, 4, 23), engine))
        XCTAssertEqual(found.map(\.id.originalDay.day), [4, 3])
        XCTAssertEqual(found.map(\.isCompleted), [false, true])
    }

    func testMoveOfADayTheRuleDoesNotProduceIsIgnored() throws {
        let engine = engine("UTC")
        var exceptions: [RecurrenceException] = []
        exceptions.recordReschedule(
            ownerID: UUID(), originalDay: try LocalDay(year: 2026, month: 3, day: 10), to: try local(2026, 3, 4)
        )
        let found = try engine.occurrences(
            for: .init(frequency: .weekly, occurrenceLimit: 1), start: local(2026, 3, 3),
            within: window(local(2026, 3, 1), local(2026, 3, 31), engine), exceptions: exceptions
        )
        XCTAssertEqual(found.map(\.id.originalDay.day), [3])
    }

    // MARK: Limits and unsupported rules

    func testExpansionLimitIsAnErrorNotATruncation() throws {
        let engine = engine("UTC")
        let range = try window(local(2026, 1, 1), local(2026, 1, 10), engine)
        func expand(_ limit: Int) throws -> Int {
            try engine.occurrences(
                for: .init(frequency: .daily), start: local(2026, 1, 1), within: range, maximumOccurrences: limit
            ).count
        }
        XCTAssertEqual(try expand(10), 10)
        XCTAssertThrowsError(try expand(9)) {
            XCTAssertEqual($0 as? DomainError, .recurrenceExpansionLimitExceeded(limit: 9))
        }
    }

    func testUnboundedWindowAndAbsurdIntervalAreSafe() throws {
        let engine = engine("UTC")
        let everything = DateInterval(start: .distantPast, end: .distantFuture)
        XCTAssertThrowsError(try engine.occurrences(for: .init(frequency: .daily), start: local(2026, 1, 1), within: everything))
        for frequency in [RecurrenceFrequency.daily, .weekly, .monthly, .quarterly, .yearly, .selectedWeekdays] {
            let rule = RecurrenceRule(frequency: frequency, interval: .max, weekdays: [.thursday])
            XCTAssertEqual(try engine.occurrences(for: rule, start: local(2026, 1, 1), within: everything).count, 1)
        }
    }

    func testLongStreakIsNotCappedByExpansionLimit() throws {
        let start = try local(1990, 1, 1)
        var routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: start)
        routine.exceptions = (0..<12_000).map {
            RecurrenceException(ownerID: routine.id, originalDay: start.day.adding(days: $0), kind: .completed)
        }
        let last = try LocalDateTime(day: start.day.adding(days: 11_999), hour: 12)
        let engine = engine("UTC")
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: last.date(in: engine.calendar.timeZone)), 12_000)
    }

    func testCustomRuleSurvivesStorageButReportsItsKey() throws {
        let rule = RecurrenceRule(frequency: .custom, interval: 2, customRuleKey: "last-friday")
        let decoded = try JSONDecoder().decode(RecurrenceRule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(decoded, rule)
        let engine = engine("UTC")
        XCTAssertThrowsError(try engine.occurrences(
            for: decoded, start: local(2026, 1, 1), within: window(local(2026, 1, 1), local(2026, 1, 9), engine)
        )) { XCTAssertEqual($0 as? DomainError, .unsupportedCustomRecurrence(key: "last-friday")) }
    }

    // MARK: Streaks and tasks

    func testStreakIgnoresSkipsAndCountsTodayOnceDone() throws {
        let engine = engine("UTC")
        var routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: local(2026, 5, 1, 21))
        for day in [1, 2, 4] {
            routine.exceptions.recordCompletion(
                ownerID: routine.id, originalDay: try LocalDay(year: 2026, month: 5, day: day), at: Date()
            )
        }
        routine.exceptions.recordSkip(ownerID: routine.id, originalDay: try LocalDay(year: 2026, month: 5, day: 3))
        let morning = try local(2026, 5, 5, 7).date(in: engine.calendar.timeZone)
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: morning), 3)
        // Done early, before its scheduled 21:00.
        routine.exceptions.recordCompletion(
            ownerID: routine.id, originalDay: try LocalDay(year: 2026, month: 5, day: 5), at: morning
        )
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: morning), 4)
    }

    func testRecurringTaskExpandsAndMissingStartIsReported() throws {
        let engine = engine("UTC")
        let range = try window(local(2026, 1, 1), local(2026, 1, 31), engine)
        var task = try TaskItem(title: "Report", recurrenceRule: .init(frequency: .weekly))
        XCTAssertThrowsError(try engine.occurrences(for: task, within: range)) {
            XCTAssertEqual($0 as? DomainError, .missingRecurrenceStart(taskID: task.id))
        }
        task.recurrenceStart = try local(2026, 1, 2)
        XCTAssertEqual(try engine.occurrences(for: task, within: range).map(\.id.originalDay.day), [2, 9, 16, 23, 30])
        task.archive(at: Date())
        XCTAssertTrue(try engine.occurrences(for: task, within: range).isEmpty)
    }
}
