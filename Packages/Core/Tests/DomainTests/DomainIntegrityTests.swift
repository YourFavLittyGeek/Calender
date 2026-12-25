import XCTest
@testable import Domain

final class DomainIntegrityTests: XCTestCase {
    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private func decode<T: Decodable>(_ type: T.Type, _ object: [String: Any], zone: String = "UTC") throws -> T {
        let decoder = JSONDecoder()
        decoder.userInfo[.legacyTimeZone] = TimeZone(identifier: zone)!
        return try decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    private func assertRejects<T: Codable>(
        _ value: T, _ change: [String: Any], _ expected: DomainError, line: UInt = #line
    ) throws {
        let object = try json(value)
        XCTAssertNoThrow(try decode(T.self, object), line: line)
        XCTAssertThrowsError(try decode(T.self, object.merging(change) { $1 }), line: line) {
            XCTAssertEqual($0 as? DomainError, expected, line: line)
        }
    }

    // MARK: Decoding

    func testDecodingEnforcesEveryTypesRules() throws {
        let id = UUID()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let later = now.addingTimeInterval(60)
        let task = try TaskItem(title: "T", estimatedDuration: 60)
        try assertRejects(task, ["title": " "], .emptyTitle)
        try assertRejects(task, ["estimatedDuration": -5], .invalidDuration(-5))
        try assertRejects(task, ["parentTaskID": task.id.uuidString], .selfParent(taskID: task.id))
        try assertRejects(try Category(name: "C", colorHex: "#000000"), ["name": ""], .emptyTitle)
        try assertRejects(try Milestone(projectID: id, title: "M"), ["title": ""], .emptyTitle)
        try assertRejects(try Project(title: "P"), ["manualProgress": 1.5], .invalidManualProgress(1.5))
        try assertRejects(try Project(title: "P"), ["budgetAmount": -1], .invalidBudgetAmount(-1))
        try assertRejects(
            try TaskDependency(taskID: id, dependsOnTaskID: UUID()), ["dependsOnTaskID": id.uuidString],
            .selfDependency(taskID: id)
        )
        try assertRejects(
            try ScheduledWorkBlock(title: "B", startDate: now, endDate: later), ["endDate": 0],
            .invalidDateRange(start: now, end: now)
        )
        try assertRejects(
            try CalendarEventSnapshot(calendarSourceID: id, provider: .appleEventKit, title: "", startDate: now, endDate: later),
            ["endDate": -60], .invalidDateRange(start: now, end: now.addingTimeInterval(-60))
        )
        try assertRejects(RecurrenceRule(frequency: .daily), ["interval": 0], .invalidRecurrenceInterval(0))
        try assertRejects(RecurrenceRule(frequency: .daily), ["frequency": "selectedWeekdays"], .emptyWeekdaySelection)
        try assertRejects(
            try WorkingHoursRule(weekday: .monday), ["endMinutes": 10],
            .invalidWorkingHours(weekday: .monday, startMinutes: 540, endMinutes: 10)
        )
        let start = try LocalDateTime(day: LocalDay(year: 2026, month: 1, day: 1), hour: 9)
        try assertRejects(
            try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: start), ["title": ""], .emptyTitle
        )
        try assertRejects(
            RecurrenceException(ownerID: id, originalDay: start.day, kind: .skipped), ["kind": "rescheduled"],
            .missingOverrideDate(originalDay: start.day)
        )
        try assertRejects(start, ["day": "2026-02-30"], .invalidLocalDay(year: 2026, month: 2, day: 30))
        try assertRejects(start, ["hour": 24], .invalidTimeOfDay(hour: 24, minute: 0, second: 0))
    }

    func testCurrentValuesRoundTripUnchanged() throws {
        let day = try LocalDay(year: 2026, month: 1, day: 5)
        let start = try LocalDateTime(day: day, hour: 9, minute: 15)
        var task = try TaskItem(
            title: "T", status: .completed, deadline: Deadline(due: .day(day)),
            recurrenceRule: .init(frequency: .selectedWeekdays, weekdays: [.monday]), recurrenceStart: start
        )
        task.exceptions.recordReschedule(ownerID: task.id, originalDay: day, to: start)
        task.archivedAt = Date(timeIntervalSinceReferenceDate: 5)
        XCTAssertEqual(try decode(TaskItem.self, json(task)), task)
        let routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: start, exceptions: task.exceptions)
        XCTAssertEqual(try decode(Routine.self, json(routine)), routine)
        for category in Domain.Category.defaultCategories {
            XCTAssertEqual(try decode(Domain.Category.self, json(category)), category)
        }
    }

    // MARK: Older payloads

    func testOlderPayloadsDecodeWithoutLosingMeaning() throws {
        // 2026-01-04 23:00 UTC, which is 5 January in Tokyo.
        let instant = Date(timeIntervalSince1970: 1_767_567_600)
        let seconds = instant.timeIntervalSinceReferenceDate
        let allDay: [String: Any] = ["dueDate": seconds, "isAllDay": true, "isHard": true]
        let fifth = try LocalDay(year: 2026, month: 1, day: 5)
        XCTAssertEqual(try decode(Deadline.self, allDay, zone: "Asia/Tokyo").due, .day(fifth))
        XCTAssertEqual(try decode(Deadline.self, allDay).due, .day(fifth.adding(days: -1)))
        let timed: [String: Any] = ["dueDate": seconds, "isAllDay": false, "isHard": false]
        XCTAssertEqual(try decode(Deadline.self, timed), Deadline(dueDate: instant, isHard: false))

        let exception: [String: Any] = [
            "id": UUID().uuidString, "ownerID": UUID().uuidString, "originalDate": seconds,
            "kind": "rescheduled", "overrideDate": seconds + 3_600
        ]
        let decoded = try decode(RecurrenceException.self, exception, zone: "Asia/Tokyo")
        XCTAssertEqual(decoded.originalDay, fifth)
        XCTAssertEqual(decoded.overrideStart, try LocalDateTime(day: fifth, hour: 9))

        let start = try LocalDateTime(day: fifth, hour: 8)
        var routine = try json(try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: start))
        routine["start"] = nil
        routine["startDate"] = seconds
        XCTAssertEqual(try decode(Routine.self, routine, zone: "Asia/Tokyo").start, start)

        var task = try json(try TaskItem(title: "T"))
        task["exceptions"] = nil
        XCTAssertEqual(try decode(TaskItem.self, task).exceptions, [])
    }

    /// Written by the Phase 1 code (0c107aa), not by hand.
    func testPayloadsWrittenByPhase1Decode() throws {
        let task = """
        {"attachments":[],"createdAt":"2026-01-04T23:00:00Z","deadline":{"dueDate":"2026-01-04T23:00:00Z",\
        "isAllDay":true,"isHard":true},"id":"00000000-0000-0000-0000-000000000001","notes":"","priority":1,\
        "recurrenceRule":{"frequency":"selectedWeekdays","interval":1,"weekdays":[2]},"sensitivity":"standard",\
        "sortOrder":0,"status":"archived","title":"Old task","updatedAt":"2026-01-04T23:00:00Z"}
        """
        let routine = """
        {"completionHistory":["2026-01-04T23:00:00Z"],"createdAt":"2026-01-04T23:00:00Z","exceptions":[{\
        "id":"00000000-0000-0000-0000-000000000003","kind":"rescheduled","originalDate":"2026-01-04T23:00:00Z",\
        "overrideDate":"2026-01-05T00:00:00Z","ownerID":"00000000-0000-0000-0000-000000000002"}],\
        "id":"00000000-0000-0000-0000-000000000002","isActive":true,"notes":"","recurrenceRule":{\
        "customRuleKey":"k","frequency":"custom","interval":2},"startDate":"2026-01-04T23:00:00Z",\
        "title":"Old routine","updatedAt":"2026-01-04T23:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.userInfo[.legacyTimeZone] = TimeZone(identifier: "UTC")!
        let fourth = try LocalDay(year: 2026, month: 1, day: 4)

        let oldTask = try decoder.decode(TaskItem.self, from: Data(task.utf8))
        XCTAssertEqual(oldTask.deadline?.due, .day(fourth))
        XCTAssertEqual(oldTask.status, .todo)
        XCTAssertTrue(oldTask.isArchived)

        let oldRoutine = try decoder.decode(Routine.self, from: Data(routine.utf8))
        XCTAssertEqual(oldRoutine.start, try LocalDateTime(day: fourth, hour: 23))
        XCTAssertEqual(oldRoutine.exceptions.first?.originalDay, fourth)
        XCTAssertEqual(oldRoutine.exceptions.first?.overrideStart, try LocalDateTime(day: fourth.adding(days: 1), hour: 0))
        XCTAssertEqual(oldRoutine.recurrenceRule.customRuleKey, "k")
        XCTAssertEqual(oldRoutine.completionHistory.count, 1)
    }

    func testOlderArchivedStatusKeepsCompletionDistinct() throws {
        let updated = Date(timeIntervalSinceReferenceDate: 100)
        var payload = try json(try TaskItem(title: "T", updatedAt: updated))
        payload["status"] = "archived"
        let abandoned = try decode(TaskItem.self, payload)
        XCTAssertEqual(abandoned.status, .todo)
        XCTAssertEqual(abandoned.archivedAt, updated)
        payload["completedAt"] = 50
        payload["archivedAt"] = 70
        let finished = try decode(TaskItem.self, payload)
        XCTAssertEqual(finished.status, .completed)
        XCTAssertEqual(finished.archivedAt, Date(timeIntervalSinceReferenceDate: 70))
    }

    // MARK: Completion and archiving

    func testArchivingNeverChangesCompletionOrProgress() throws {
        let project = try Project(title: "P")
        let first = Date(timeIntervalSince1970: 1), second = Date(timeIntervalSince1970: 2)
        var done = try TaskItem(title: "A", projectID: project.id)
        var open = try TaskItem(title: "B", projectID: project.id, deadline: Deadline(dueDate: first))
        let today = LocalDay(containing: first, in: .gmt)
        try done.complete(at: first, today: today)
        try done.complete(at: second, today: today)
        XCTAssertEqual(done.completedAt, first)
        func progress() -> Double {
            ProjectProgressCalculator.progress(for: project, tasks: [done, open], milestones: [])
        }
        XCTAssertEqual(progress(), 0.5)
        XCTAssertTrue(open.isOverdue(asOf: second))
        done.archive(at: second)
        open.archive(at: second)
        XCTAssertEqual(progress(), 0.5)
        XCTAssertTrue(done.isCompleted)
        XCTAssertFalse(open.isCompleted)
        XCTAssertFalse(open.isOverdue(asOf: second))
        done.unarchive(at: second)
        XCTAssertEqual(done.completedAt, first)
        done.reopen(at: second)
        XCTAssertNil(done.completedAt)
        XCTAssertFalse(done.isCompleted)
    }

    func testAllDayDeadlineFollowsTheLocalDayWhenTravelling() throws {
        let deadline = Deadline(due: .day(try LocalDay(year: 2026, month: 1, day: 5)))
        // 2026-01-05 16:00 UTC: already the 6th in Tokyo, still the 5th in New York.
        let now = Date(timeIntervalSince1970: 1_767_628_800)
        XCTAssertTrue(deadline.isOverdue(asOf: now, in: TimeZone(identifier: "Asia/Tokyo")!))
        XCTAssertFalse(deadline.isOverdue(asOf: now, in: TimeZone(identifier: "America/New_York")!))
    }

    // MARK: Hierarchy

    func testParentCyclesAreRejected() throws {
        let a = try TaskItem(title: "A")
        let b = try TaskItem(title: "B", parentTaskID: a.id)
        let c = try TaskItem(title: "C", parentTaskID: b.id)
        let other = try TaskItem(title: "Other")
        let tasks = [a, b, c, other]
        XCTAssertThrowsError(try TaskHierarchyValidator.validateParent(c.id, for: a.id, in: tasks)) {
            XCTAssertEqual($0 as? DomainError, .parentCycle(taskID: a.id, parentID: c.id))
        }
        XCTAssertThrowsError(try TaskHierarchyValidator.validateParent(a.id, for: a.id, in: tasks))
        XCTAssertNoThrow(try TaskHierarchyValidator.validateParent(other.id, for: b.id, in: tasks))
        XCTAssertNoThrow(try TaskHierarchyValidator.validateParent(nil, for: c.id, in: tasks))
        XCTAssertNoThrow(try TaskHierarchyValidator.validateAll(tasks: tasks, dependencies: []))

        var corrupted = a
        corrupted.parentTaskID = c.id
        XCTAssertThrowsError(try TaskHierarchyValidator.validateAll(tasks: [corrupted, b, c], dependencies: []))
        // Existing corruption elsewhere must not hang an unrelated check.
        XCTAssertNoThrow(try TaskHierarchyValidator.validateParent(b.id, for: other.id, in: [corrupted, b, c, other]))
    }

    func testDependenciesWithinAHierarchyAreRejected() throws {
        let a = try TaskItem(title: "A")
        let b = try TaskItem(title: "B", parentTaskID: a.id)
        let c = try TaskItem(title: "C", parentTaskID: b.id)
        let sibling = try TaskItem(title: "S", parentTaskID: a.id)
        let tasks = [a, b, c, sibling]
        let up = try TaskDependency(taskID: c.id, dependsOnTaskID: a.id)
        let down = try TaskDependency(taskID: a.id, dependsOnTaskID: c.id)
        let across = try TaskDependency(taskID: b.id, dependsOnTaskID: sibling.id)
        XCTAssertThrowsError(try TaskHierarchyValidator.validate(up, in: tasks))
        XCTAssertThrowsError(try TaskHierarchyValidator.validate(down, in: tasks))
        XCTAssertNoThrow(try TaskHierarchyValidator.validate(across, in: tasks))
        XCTAssertThrowsError(
            try TaskHierarchyValidator.validateParent(sibling.id, for: b.id, in: tasks, dependencies: [across])
        ) { XCTAssertEqual($0 as? DomainError, .dependencyWithinHierarchy(taskID: b.id, dependsOnTaskID: sibling.id)) }
    }

    // MARK: Local days

    func testLocalDayAgreesWithFoundation() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for number in stride(from: -100_000, through: 200_000, by: 37) {
            let day = try XCTUnwrap(LocalDay(daysSinceEpoch: number))
            let date = Date(timeIntervalSince1970: Double(number) * 86_400)
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            XCTAssertEqual([day.year, day.month, day.day, day.weekday.rawValue],
                           [parts.year!, parts.month!, parts.day!, parts.weekday!])
            XCTAssertEqual(day.daysSinceEpoch, number)
            XCTAssertEqual(LocalDay(containing: date, in: calendar.timeZone), day)
        }
        for (year, month, last) in [(1, 1, 1), (9999, 12, 31)] {
            let edge = try LocalDay(year: year, month: month, day: last)
            XCTAssertEqual(edge.adding(days: year == 1 ? .min : .max), edge)
            XCTAssertEqual(LocalDay(daysSinceEpoch: edge.daysSinceEpoch), edge)
        }
    }
}
