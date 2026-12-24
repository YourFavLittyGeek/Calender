import Foundation
import Domain
import EvalSupport
import RecurrenceEngine

/// Payloads from earlier phases, in the forms those versions really wrote.
enum Fixtures {
    static let writingZone = TimeZone(identifier: "America/New_York")!
    static let zones = ["America/New_York", "UTC", "Asia/Tokyo", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Australia/Lord_Howe", "Europe/London"]

    static func instant(_ text: String) -> Double { ISO8601DateFormatter().date(from: text)!.timeIntervalSinceReferenceDate }

    static func legacyOwner(_ archive: Archive) -> UUID { archive.routines[0].id }

    /// Phase 1 records held instants. In New York these are 7 March, 8 March (clocks go forward) and 1 November (back).
    static func phase1Exceptions(owner: UUID) -> String {
        """
        [{"id":"00000000-0000-4000-8000-0000000000A1","ownerID":"\(owner)","kind":"skipped","originalDate":\(instant("2020-03-08T04:30:00Z"))},\
        {"id":"00000000-0000-4000-8000-0000000000A2","ownerID":"\(owner)","kind":"rescheduled","originalDate":\(instant("2020-03-08T06:30:00Z")),\
        "overrideDate":\(instant("2020-03-09T03:59:00Z"))},\
        {"id":"00000000-0000-4000-8000-0000000000A3","ownerID":"\(owner)","kind":"skipped","originalDate":\(instant("2020-11-02T04:59:00Z"))}]
        """
    }

    static let phase1ExceptionMeaning = ["2020-03-07 -", "2020-03-08 2020-03-08T23:59:00", "2020-11-01 -"]

    /// 15 November 2019 at midnight in New York.
    static var phase1Deadline: String { "{\"dueDate\":\(instant("2019-11-15T05:00:00Z")),\"isAllDay\":true,\"isHard\":false}" }

    /// Whole records as Phase 1 wrote them, with the rule end that Phase 1.2 kept as an instant.
    static func phase1Archive() -> Data {
        let created = instant("2020-01-04T23:00:00Z"), id = "00000000-0000-4000-8000-0000000000B"
        return Data("""
        {"formatVersion":1,"tasks":[{"attachments":[],"createdAt":\(created),"deadline":\(phase1Deadline),"id":"\(id)1","notes":"","priority":1,\
        "recurrenceRule":{"frequency":"selectedWeekdays","interval":1,"weekdays":[2]},"sensitivity":"standard","sortOrder":0,\
        "status":"archived","title":"Old task","updatedAt":\(created)}],\
        "routines":[{"completionHistory":[\(instant("2020-03-01T14:00:00Z")),\(instant("2020-03-02T03:30:00Z"))],"createdAt":\(created),\
        "exceptions":\(phase1Exceptions(owner: UUID(uuidString: "\(id)2")!)),"id":"\(id)2","isActive":true,"notes":"",\
        "recurrenceRule":{"frequency":"daily","interval":1,"weekdays":[],"endDate":\(instant("2020-12-01T04:59:00Z"))},\
        "startDate":\(instant("2020-03-01T14:00:00Z")),"title":"Old routine","updatedAt":\(created)}]}
        """.utf8)
    }

    /// Current rules whose meaning must not depend on where the device is.
    static func currentRoutines() throws -> [Routine] {
        let march = try LocalDay(year: 2026, month: 3, day: 1), october = try LocalDay(year: 2026, month: 10, day: 24)
        func make(_ index: Int, _ start: LocalDay, _ hour: Int, _ minute: Int, days: Int) throws -> Routine {
            try Routine(
                id: UUID(uuidString: "00000000-0000-4000-8000-0000000000C\(index)")!, title: "Current \(index)",
                recurrenceRule: RecurrenceRule(frequency: .daily, end: .onDay(start.adding(days: days))),
                start: LocalDateTime(day: start, hour: hour, minute: minute),
                exceptions: [RecurrenceException(
                    id: UUID(uuidString: "00000000-0000-4000-8000-0000000000D\(index)")!,
                    ownerID: UUID(uuidString: "00000000-0000-4000-8000-0000000000C\(index)")!, originalDay: start.adding(days: 3),
                    kind: .rescheduled, overrideStart: LocalDateTime(day: start.adding(days: 4), hour: 2, minute: 30)
                )],
                createdAt: Dataset.now, updatedAt: Dataset.now
            )
        }
        // 2:30 is skipped in New York on 8 March, and 1:30 happens twice in London on 25 October.
        return try [make(1, march, 23, 59, days: 9), make(2, march, 2, 30, days: 9), make(3, october, 1, 30, days: 9), make(4, october, 0, 0, days: 9)]
    }

    /// The local days each fixture produces, and the local times recorded for moved occurrences.
    static func meaning(of archive: Archive) throws -> [String] {
        let engine = RecurrenceEngine(calendar: {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar
        }())
        let records = archive.occurrencesByOwner()
        var lines: [String] = []
        for var routine in archive.routines where routine.title.hasPrefix("Current") {
            routine.exceptions = records[routine.id] ?? []
            let range = DateInterval(start: routine.start.day.adding(days: -5).start(in: .current), end: routine.start.day.adding(days: 30).start(in: .current))
            let days = try engine.occurrences(for: routine, within: range).map { "\($0.id.originalDay)" }
            lines.append("\(routine.title): \(days.sorted().joined(separator: " "))")
            lines += routine.exceptions.map { "\(routine.title) moved \($0.originalDay) to \($0.overrideStart.map(Stored.text) ?? "-")" }
        }
        return lines
    }
}
