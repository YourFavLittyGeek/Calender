import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// Deterministic generator, so a failing case can be reproduced from its seed.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// Compares the engine with a deliberately naive day-by-day model, and checks invariants on random rules.
final class RecurrencePropertyTests: XCTestCase {
    private static let zones = [
        "UTC", "America/New_York", "Europe/London", "Asia/Kolkata", "Australia/Lord_Howe", "America/Santiago"
    ].map { TimeZone(identifier: $0)! }

    private struct Case {
        var rule: RecurrenceRule
        var start: LocalDateTime
        var timeZone: TimeZone
        var firstWeekday: Weekday
        var engine: RecurrenceEngine {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            return RecurrenceEngine(calendar: calendar, firstWeekday: firstWeekday)
        }
    }

    private func randomCase(_ random: inout SeededGenerator) throws -> Case {
        let frequency = RecurrenceFrequency.allCases.filter { $0 != .custom }.randomElement(using: &random)!
        let day = LocalDay(daysSinceEpoch: Int.random(in: 19_000...21_500, using: &random))!
        let timeZone = Self.zones.randomElement(using: &random)!
        var rule = RecurrenceRule(frequency: frequency, interval: Int.random(in: 1...4, using: &random))
        if frequency == .selectedWeekdays {
            rule.weekdays = Set(Weekday.allCases.shuffled(using: &random).prefix(Int.random(in: 1...7, using: &random)))
        }
        if Bool.random(using: &random) { rule.occurrenceLimit = Int.random(in: 1...40, using: &random) }
        if Bool.random(using: &random) { rule.anchorDayOfMonth = Int.random(in: 1...31, using: &random) }
        if Int.random(in: 0..<4, using: &random) == 0 {
            let last = day.adding(days: Int.random(in: 0...600, using: &random))
            rule.end = Bool.random(using: &random) ? .onDay(last) : .legacyInstant(last.start(in: timeZone))
        }
        return Case(
            rule: rule,
            start: try LocalDateTime(day: day, hour: Int.random(in: 0...23, using: &random), minute: 30),
            timeZone: timeZone,
            firstWeekday: Bool.random(using: &random) ? .monday : .sunday
        )
    }

    /// Tests every day against the rule's definition. Shares no arithmetic with `OccurrenceSequence`.
    private func modelDays(_ test: Case, count: Int) -> [LocalDay] {
        let rule = test.rule
        let start = test.start.day
        func weekStart(_ day: LocalDay) -> LocalDay {
            var day = day
            while day.weekday != test.firstWeekday { day = day.adding(days: -1) }
            return day
        }
        var found: [LocalDay] = []
        for offset in 0..<count {
            let day = start.adding(days: offset)
            let months = (day.year - start.year) * 12 + day.month - start.month
            let anchor = min(rule.anchorDayOfMonth ?? start.day, LocalDay.daysInMonth(day.month, year: day.year))
            let matches: Bool
            switch rule.frequency {
            case .daily, .everyXDays: matches = offset % rule.interval == 0
            case .weekly: matches = offset % (7 * rule.interval) == 0
            case .monthly: matches = months % rule.interval == 0 && day.day == anchor
            case .quarterly: matches = months % (3 * rule.interval) == 0 && day.day == anchor
            case .yearly: matches = months % (12 * rule.interval) == 0 && day.day == anchor
            case .selectedWeekdays:
                let weeks = (weekStart(day).daysSinceEpoch - weekStart(start).daysSinceEpoch) / 7
                matches = weeks % rule.interval == 0 && rule.weekdays!.contains(day.weekday)
            case .custom: matches = false
            }
            if matches { found.append(day) }
        }
        if let limit = rule.occurrenceLimit { found = Array(found.prefix(limit)) }
        switch rule.end {
        case .onDay(let last): found.removeAll { $0 > last }
        case .legacyInstant(let end): found.removeAll { test.start.on($0).date(in: test.timeZone) > end }
        case nil: break
        }
        return found
    }

    func testMatchesNaiveModelIncludingExceptions() throws {
        for seed in 0..<600 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            let all = modelDays(test, count: 1_500)
            let owner = UUID()

            var exceptions: [RecurrenceException] = []
            var expected: [(day: LocalDay, date: Date)] = []
            for day in all {
                switch Int.random(in: 0..<8, using: &random) {
                case 0:
                    exceptions.recordSkip(ownerID: owner, originalDay: day)
                case 1:
                    let target = try LocalDateTime(
                        day: day.adding(days: Int.random(in: -20...20, using: &random)), hour: 15
                    )
                    exceptions.recordReschedule(ownerID: owner, originalDay: day, to: target)
                    expected.append((day, target.date(in: test.timeZone)))
                default:
                    expected.append((day, test.start.on(day).date(in: test.timeZone)))
                }
            }
            // Keep clear of the model's horizon, beyond which moves cannot be known.
            let lower = test.start.day.adding(days: Int.random(in: -30...700, using: &random)).start(in: test.timeZone)
            let window = DateInterval(start: lower, duration: Double(Int.random(in: 0...600, using: &random)) * 86_400)
            let expectedInWindow = expected.filter { window.contains($0.date) }
                .sorted { ($0.date, $0.day) < ($1.date, $1.day) }

            let actual = try test.engine.occurrences(
                for: test.rule, start: test.start, within: window, ownerID: owner, exceptions: exceptions
            )
            XCTAssertEqual(actual.map(\.id.originalDay), expectedInWindow.map(\.day), "seed \(seed) \(test)")
            XCTAssertEqual(actual.map(\.effectiveDate), expectedInWindow.map(\.date), "seed \(seed) \(test)")
            XCTAssertEqual(Set(actual.map(\.id)).count, actual.count, "seed \(seed): duplicate identity")
        }
    }

    func testAdjacentWindowsTogetherEqualOneLargeWindow() throws {
        for seed in 1_000..<1_200 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            let first = test.start.day.adding(days: -3)
            let whole = DateInterval(start: first.start(in: test.timeZone), duration: 400 * 86_400)
            // Completions without identity must also resolve the same way in any window.
            let history = (0..<60).map { _ in
                whole.start.addingTimeInterval(Double.random(in: 0...(400 * 86_400), using: &random))
            }
            func query(_ range: DateInterval) throws -> [RecurrenceOccurrence] {
                try test.engine.occurrences(
                    for: test.rule, start: test.start, within: range, completionHistory: history
                )
            }
            var pieces: [RecurrenceOccurrence] = []
            var cursor = whole.start
            while cursor < whole.end {
                // Windows include both ends, so leave a gap smaller than the one-second resolution of a start time.
                let next = min(whole.end, cursor.addingTimeInterval(Double(Int.random(in: 1...900, using: &random)) * 3_600))
                pieces += try query(DateInterval(start: cursor, end: next == whole.end ? next : next.addingTimeInterval(-0.5)))
                cursor = next
            }
            XCTAssertEqual(pieces, try query(whole), "seed \(seed) \(test)")
        }
    }

    func testStreakMatchesNaiveCount() throws {
        for seed in 2_000..<2_200 {
            var random = SeededGenerator(state: UInt64(seed))
            let test = try randomCase(&random)
            var routine = try Routine(title: "R", recurrenceRule: test.rule, start: test.start)
            let days = modelDays(test, count: 900)
            let today = test.start.day.adding(days: Int.random(in: 0...899, using: &random))
            var expected = 0
            for day in days where day <= today {
                switch Int.random(in: 0..<30, using: &random) {
                case 0: if day < today { expected = 0 }
                case 1: routine.exceptions.recordSkip(ownerID: routine.id, originalDay: day)
                default:
                    routine.exceptions.recordCompletion(ownerID: routine.id, originalDay: day, at: Date())
                    expected += 1
                }
            }
            let noon = try LocalDateTime(day: today, hour: 12).date(in: test.timeZone)
            XCTAssertEqual(try test.engine.currentStreak(for: routine, asOf: noon), expected, "seed \(seed) \(test)")
        }
    }
}
