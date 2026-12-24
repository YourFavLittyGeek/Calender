import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// Recurrence end days, older end instants, and older completions without identity, all under travel.
final class RecurrenceEndTests: XCTestCase {
    /// UTC-11 to UTC+14, with zones that change their clocks in March 2026 or at midnight.
    private let zones = [
        "Pacific/Pago_Pago", "America/Los_Angeles", "America/New_York", "America/Santiago", "UTC",
        "Europe/London", "Asia/Kolkata", "Asia/Tokyo", "Australia/Lord_Howe", "Pacific/Kiritimati"
    ]

    private func zone(_ name: String) -> TimeZone { TimeZone(identifier: name)! }

    private func engine(_ name: String) -> RecurrenceEngine {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone(name)
        return RecurrenceEngine(calendar: calendar)
    }

    private func day(_ month: Int, _ day: Int) throws -> LocalDay { try LocalDay(year: 2026, month: month, day: day) }

    private func routine(_ rule: RecurrenceRule, from start: LocalDay, hour: Int = 9, minute: Int = 0) throws -> Routine {
        try Routine(title: "R", recurrenceRule: rule, start: LocalDateTime(day: start, hour: hour, minute: minute))
    }

    private func days(_ routine: Routine, in name: String) throws -> [LocalDay] {
        let year = DateInterval(start: try day(1, 1).start(in: zone(name)), end: try day(12, 31).start(in: zone(name)))
        return try engine(name).occurrences(for: routine, within: year).map(\.id.originalDay)
    }

    // MARK: Local end days

    func testEndDayIsTheSameInEveryTimeZoneAndIncludesItsOccurrence() throws {
        for (hour, minute) in [(0, 0), (2, 30), (9, 0), (23, 59)] {
            let daily = try routine(
                .init(frequency: .daily, end: .onDay(day(3, 10))), from: day(3, 1), hour: hour, minute: minute
            )
            let expected = try (1...10).map { try day(3, $0) }
            for name in zones { XCTAssertEqual(try days(daily, in: name), expected, "\(name) \(hour):\(minute)") }
        }
    }

    func testEndDayOnAClockChangeIsIncluded() throws {
        let changes = try [
            ("America/New_York", day(3, 8)), ("America/New_York", day(11, 1)),
            ("Europe/London", day(3, 29)), ("Europe/London", day(10, 25)),
            ("Australia/Lord_Howe", day(4, 5)), ("Australia/Lord_Howe", day(10, 4)),
            ("America/Santiago", day(4, 4)), ("America/Santiago", day(9, 6))
        ]
        for (name, last) in changes {
            for hour in [0, 1, 2, 9, 23] {
                let daily = try routine(
                    .init(frequency: .daily, end: .onDay(last)), from: last.adding(days: -5), hour: hour, minute: 30
                )
                let expected = (-5...0).map { last.adding(days: $0) }
                XCTAssertEqual(try days(daily, in: name), expected, "\(name) \(last) \(hour):30")
                XCTAssertEqual(try days(daily, in: "Asia/Tokyo"), expected, "\(name) \(last) \(hour):30")
            }
        }
    }

    func testEndDayAppliesToTheOriginalDayOfAMovedOccurrence() throws {
        var daily = try routine(.init(frequency: .daily, end: .onDay(day(3, 3))), from: day(3, 1))
        daily.exceptions.recordReschedule(
            ownerID: daily.id, originalDay: try day(3, 3), to: try LocalDateTime(day: day(3, 6), hour: 9)
        )
        for name in zones { XCTAssertEqual(try days(daily, in: name), [try day(3, 1), try day(3, 2), try day(3, 3)], name) }
    }

    func testEndBeforeStartHasNoOccurrences() throws {
        XCTAssertEqual(try days(routine(.init(frequency: .daily, end: .onDay(day(2, 1))), from: day(3, 1)), in: "UTC"), [])
    }

    // MARK: Older end instants

    /// Written by the Phase 1.2 code (ec7adff). Phase 1 used the same `endDate` key and meaning.
    /// A daily 9:00 routine from 1 March, ending at 23:59 on 10 March in New York.
    private let olderPayload = """
    {"completionHistory":[],"createdAt":"1970-01-01T00:00:00Z","exceptions":[],\
    "id":"00000000-0000-0000-0000-000000000002","isActive":true,"notes":"","recurrenceRule":{\
    "endDate":"2026-03-11T03:59:00Z","frequency":"daily","interval":1},"start":{"day":"2026-03-01",\
    "hour":9,"minute":0,"second":0},"title":"Old routine","updatedAt":"1970-01-01T00:00:00Z"}
    """

    private func decodeOlder() throws -> Routine {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Must not trigger a conversion, since the end is not converted during decoding.
        decoder.userInfo[.legacyTimeZone] = zone("Asia/Tokyo")
        return try decoder.decode(Routine.self, from: Data(olderPayload.utf8))
    }

    func testOlderEndIsPreservedExactlyUntilConverted() throws {
        let older = try decodeOlder()
        XCTAssertEqual(older.recurrenceRule.end, .legacyInstant(Date(timeIntervalSince1970: 1_773_201_540)))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(older), as: UTF8.self), olderPayload)
        // The known limitation: until it is converted, its last day still depends on the time zone.
        XCTAssertEqual(try days(older, in: "America/New_York").last, try day(3, 10))
        XCTAssertEqual(try days(older, in: "Asia/Tokyo").last, try day(3, 11))
    }

    func testConvertedEndIsStableWhenTravelling() throws {
        var converted = try decodeOlder()
        converted.convertLegacyRecurrenceEnd(writtenIn: zone("America/New_York"))
        XCTAssertEqual(converted.recurrenceRule.end, .onDay(try day(3, 10)))
        for name in zones { XCTAssertEqual(try days(converted, in: name).last, try day(3, 10), name) }
        let once = converted
        converted.convertLegacyRecurrenceEnd(writtenIn: zone("Asia/Tokyo"))
        XCTAssertEqual(converted, once)
    }

    func testConversionNeverChangesOccurrencesInItsOwnTimeZone() throws {
        for name in zones {
            for hour in [0, 2, 9, 23] {
                // Every three hours across eight weeks, which includes the March and April clock changes.
                for step in 0..<(56 * 8) {
                    let instant = try day(3, 1).start(in: zone(name)).addingTimeInterval(Double(step) * 10_800)
                    let older = try routine(.init(frequency: .weekly, end: .legacyInstant(instant)), from: day(2, 25), hour: hour, minute: 30)
                    var converted = older
                    converted.convertLegacyRecurrenceEnd(writtenIn: zone(name))
                    let range = DateInterval(start: try day(2, 20).start(in: zone(name)), duration: 80 * 86_400)
                    XCTAssertEqual(
                        try engine(name).occurrences(for: converted, within: range),
                        try engine(name).occurrences(for: older, within: range), "\(name) \(hour):30 \(instant)"
                    )
                }
            }
        }
    }

    func testTaskConversionNeedsAStart() throws {
        let midnight = try day(3, 10).start(in: zone("UTC"))
        var task = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily, end: .legacyInstant(midnight)))
        task.convertLegacyRecurrenceEnd(writtenIn: zone("UTC"))
        XCTAssertEqual(task.recurrenceRule?.end, .legacyInstant(midnight))
        task.recurrenceStart = try LocalDateTime(day: day(3, 1), hour: 9)
        task.convertLegacyRecurrenceEnd(writtenIn: zone("UTC"))
        // Midnight on the 10th never included the 9:00 occurrence on the 10th, so it still does not.
        XCTAssertEqual(task.recurrenceRule?.end, .onDay(try day(3, 9)))
    }

    func testNewEndRoundTripsAndConflictingEndsAreRejected() throws {
        let rule = RecurrenceRule(frequency: .monthly, end: .onDay(try day(3, 10)), occurrenceLimit: 4, anchorDayOfMonth: 31)
        let data = try JSONEncoder().encode(rule)
        XCTAssertEqual(try JSONDecoder().decode(RecurrenceRule.self, from: data), rule)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["endDay"] as? String, "2026-03-10")
        XCTAssertNil(object["endDate"])
        object["endDate"] = 0
        XCTAssertThrowsError(
            try JSONDecoder().decode(RecurrenceRule.self, from: JSONSerialization.data(withJSONObject: object))
        ) { XCTAssertEqual($0 as? DomainError, .conflictingRecurrenceEnd) }
    }

    // MARK: Older completions

    /// Documents a limitation: a completion stored only as an instant counts for whichever local day it falls on.
    /// The time zone it was made in was never recorded, so it is preserved rather than converted.
    func testOlderCompletionsDependOnTimeZoneWhileRecordedOnesDoNot() throws {
        let newYork = zone("America/New_York")
        var older = try routine(.init(frequency: .daily), from: day(3, 1), hour: 22)
        var recorded = older
        for number in 1...4 {
            let done = try LocalDateTime(day: day(3, number), hour: 22).date(in: newYork)
            older.completionHistory.append(done)
            recorded.exceptions.recordCompletion(ownerID: recorded.id, originalDay: try day(3, number), at: done)
        }
        func completed(_ routine: Routine, _ name: String) throws -> [Int] {
            let range = DateInterval(start: try day(3, 1).start(in: zone(name)), end: try day(3, 6).start(in: zone(name)))
            return try engine(name).occurrences(for: routine, within: range).filter(\.isCompleted).map(\.id.originalDay.day)
        }
        XCTAssertEqual(try completed(older, "America/New_York"), [1, 2, 3, 4])
        XCTAssertEqual(try completed(older, "Asia/Tokyo"), [2, 3, 4, 5])
        for name in zones { XCTAssertEqual(try completed(recorded, name), [1, 2, 3, 4], name) }

        let copy = try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(older))
        XCTAssertEqual(copy.completionHistory, older.completionHistory)
        XCTAssertTrue(copy.exceptions.isEmpty)
    }
}
