import XCTest
@testable import Domain

/// Every payload written by `main` before phase C1 must still load, with the meaning it had.
final class MainPayloadTests: XCTestCase {
    private static let zones = [
        "Pacific/Pago_Pago", "America/Los_Angeles", "America/New_York", "America/Santiago", "UTC", "Europe/London",
        "Africa/Cairo", "Asia/Kolkata", "Asia/Tokyo", "Australia/Lord_Howe", "Pacific/Auckland", "Pacific/Kiritimati"
    ].map { TimeZone(identifier: $0)! }
    private static let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private func decode<T: Decodable>(_ text: String, as type: T.Type = T.self, in timeZone: TimeZone? = nil) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let timeZone { decoder.userInfo[.legacyTimeZone] = timeZone }
        return try decoder.decode(type, from: Data(text.utf8))
    }
    private func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    private func day(_ month: Int, _ day: Int) throws -> LocalDay { try LocalDay(year: 2026, month: month, day: day) }

    /// These hold no value that depends on a time zone, so none is needed and the text stays the same.
    func testUnchangedPayloadsRoundTripExactly() throws {
        func check<T: Codable>(_ text: String, _ type: T.Type, line: UInt = #line) throws {
            XCTAssertEqual(try encode(decode(text, as: type)), text, line: line)
        }
        try check(MainPayloads.task, TaskItem.self)
        try check(MainPayloads.taskWithoutStart, TaskItem.self)
        try check(MainPayloads.taskWithInconsistentRecords, TaskItem.self)
        try check(MainPayloads.activeRoutine, Routine.self)
        try check(MainPayloads.customRoutine, Routine.self)
        try check(MainPayloads.activeProject, Project.self)
        try check(MainPayloads.milestoneWithoutDate, Milestone.self)
        try check(MainPayloads.timedEvent, CalendarEventSnapshot.self)
        try check(MainPayloads.category, Domain.Category.self)
        try check(MainPayloads.dependency, TaskDependency.self)
        try check(MainPayloads.workBlock, ScheduledWorkBlock.self)
        try check(MainPayloads.reminder, Reminder.self)
        try check(MainPayloads.reminderWithoutTime, Reminder.self)
        try check(MainPayloads.activity, ActivityLogEntry.self)
        try check(MainPayloads.workingHours, WorkingHoursRule.self)
    }

    func testInactiveRoutineBecomesPausedFromItsLastEdit() throws {
        // Last edited 2026-01-17 15:00 UTC, which is the 18th in Tokyo.
        for (zone, expected) in [("UTC", try day(1, 17)), ("Asia/Tokyo", try day(1, 18))] {
            let routine: Routine = try decode(MainPayloads.inactiveRoutine, in: TimeZone(identifier: zone))
            XCTAssertEqual(routine.pauses.map(\.firstDay), [expected], zone)
            XCTAssertEqual(routine.pauses.map(\.lastDay), [nil])
            XCTAssertEqual(try decode(encode(routine), as: Routine.self), routine, "no time zone needed once converted")
            XCTAssertEqual(try decode(MainPayloads.inactiveRoutine, in: TimeZone(identifier: zone)), routine, "same result each time")
        }
    }

    func testMilestoneDateIsReadInTheGivenZone() throws {
        let milestone: Milestone = try decode(MainPayloads.milestone, in: Self.tokyo)
        XCTAssertEqual(milestone.targetDay, try day(3, 10))
        XCTAssertTrue(milestone.isCompleted)
        XCTAssertNil(milestone.completedAt, "when it was completed was never recorded")
        for zone in Self.zones {
            // Written at midnight in `zone`, and read with that zone as context.
            let midnight = ISO8601DateFormatter().string(from: try day(3, 10).start(in: zone))
            let text = MainPayloads.milestone.replacingOccurrences(of: "2026-03-09T15:00:00Z", with: midnight)
            XCTAssertEqual(try decode(text, as: Milestone.self, in: zone).targetDay, try day(3, 10), zone.identifier)
        }
        XCTAssertEqual(try decode(MainPayloads.milestone, as: Milestone.self, in: .gmt).targetDay, try day(3, 9), "the context decides")
    }

    func testAllDayEventKeepsItsDaysInEveryZone() throws {
        let days = CalendarEventSnapshot.Timing.allDay(first: try day(1, 6), last: try day(1, 7))
        let event: CalendarEventSnapshot = try decode(MainPayloads.allDayEvent, in: Self.tokyo)
        XCTAssertEqual(event.timing, days, "the end at midnight on the 8th excludes that day")
        for zone in Self.zones {
            XCTAssertEqual(try decode(encode(event), as: CalendarEventSnapshot.self, in: zone).timing, days)
            let interval = try event.interval(in: zone)
            XCTAssertEqual(LocalDay(containing: interval.start, in: zone), try day(1, 6), zone.identifier)
            XCTAssertEqual(LocalDay(containing: interval.end - 1, in: zone), try day(1, 7), zone.identifier)
        }
        // Some calendars end at 23:59:59 instead, or give an event the same start and end.
        let lastSecond = MainPayloads.allDayEvent.replacingOccurrences(of: "2026-01-07T15:00:00Z", with: "2026-01-07T14:59:59Z")
        XCTAssertEqual(try decode(lastSecond, as: CalendarEventSnapshot.self, in: Self.tokyo).timing, days)
        let empty = MainPayloads.allDayEvent.replacingOccurrences(of: "2026-01-07T15:00:00Z", with: "2026-01-05T15:00:00Z")
        XCTAssertEqual(
            try decode(empty, as: CalendarEventSnapshot.self, in: Self.tokyo).timing, .allDay(first: try day(1, 6), last: try day(1, 6))
        )
    }

    func testArchivedProjectLoadsWithoutGuessingItsStatus() throws {
        let project: Project = try decode(MainPayloads.archivedProject)
        XCTAssertEqual(project.status, .active)
        XCTAssertEqual(project.archivedAt, project.updatedAt)
        XCTAssertEqual(try decode(encode(project), as: Project.self), project)
    }

    /// The device's own time zone must never be used unnoticed.
    func testMissingTimeZoneIsAnError() throws {
        func assertRequired<T: Decodable>(_ field: String, _ text: String, _ type: T.Type, line: UInt = #line) {
            XCTAssertThrowsError(try decode(text, as: type), line: line) {
                XCTAssertEqual($0 as? DomainError, .legacyTimeZoneRequired(field: field), line: line)
            }
            XCTAssertNoThrow(try decode(text, as: type, in: Self.tokyo), line: line)
        }
        assertRequired("targetDate", MainPayloads.milestone, Milestone.self)
        assertRequired("startDate", MainPayloads.allDayEvent, CalendarEventSnapshot.self)
        assertRequired("isActive", MainPayloads.inactiveRoutine, Routine.self)
        let id = UUID().uuidString, date = "2026-01-05T15:00:00Z"
        assertRequired("dueDate", #"{"dueDate":"\#(date)","isAllDay":true,"isHard":true}"#, Deadline.self)
        assertRequired("originalDate", #"{"id":"\#(id)","ownerID":"\#(id)","originalDate":"\#(date)","kind":"skipped"}"#, RecurrenceException.self)
        assertRequired(
            "overrideDate",
            #"{"id":"\#(id)","ownerID":"\#(id)","originalDay":"2026-01-05","overrideDate":"\#(date)","kind":"rescheduled"}"#,
            RecurrenceException.self
        )
        let start = MainPayloads.activeRoutine.replacingOccurrences(
            of: #""start":\{[^}]*\}"#, with: #""startDate":"\#(date)""#, options: .regularExpression
        )
        XCTAssertNotEqual(start, MainPayloads.activeRoutine)
        assertRequired("startDate", start, Routine.self)
        // A timed deadline is a real instant and needs none.
        XCTAssertNoThrow(try decode(#"{"dueDate":"\#(date)","isAllDay":false,"isHard":true}"#, as: Deadline.self))
    }

    /// Loads, so nothing is lost, but must be corrected before it is saved again.
    func testOlderInconsistentDataLoadsButCannotBeSaved() throws {
        func assertUnsavable(_ expected: DomainError, line: UInt = #line, _ validate: () throws -> Void) {
            XCTAssertThrowsError(try validate(), line: line) { XCTAssertEqual($0 as? DomainError, expected, line: line) }
        }
        let task: TaskItem = try decode(MainPayloads.taskWithInconsistentRecords)
        assertUnsavable(.completionTimeWithoutCompletion(id: task.id)) { try task.validateForSaving() }
        let foreign = UUID(uuidString: "00000000-0000-0000-0000-000000000099")!
        var corrected = task
        corrected.completedAt = nil
        assertUnsavable(.foreignOccurrenceRecord(ownerID: foreign)) { try corrected.validateForSaving() }
        corrected.exceptions[1] = .init(ownerID: task.id, originalDay: try day(1, 5), kind: .skipped)
        assertUnsavable(.duplicateOccurrenceRecord(originalDay: try day(1, 5))) { try corrected.validateForSaving() }
        let unknown = UUID()
        corrected.exceptions = [.init(ownerID: task.id, originalDay: try day(1, 5), kind: .skipped, scheduleVersionID: unknown)]
        assertUnsavable(.unknownScheduleVersion(unknown)) { try corrected.validateForSaving() }
        corrected.exceptions = []
        XCTAssertNoThrow(try corrected.validateForSaving())
        corrected.status = .completed
        assertUnsavable(.cannotCompleteRepeatingTask(taskID: task.id)) { try corrected.validateForSaving() }

        let unstarted: TaskItem = try decode(MainPayloads.taskWithoutStart)
        assertUnsavable(.weekdaysNotUsed(.weekly)) { try unstarted.validateForSaving() }
        let missing = try TaskItem(title: "T", recurrenceRule: .init(frequency: .daily))
        assertUnsavable(.missingRecurrenceStart(taskID: missing.id)) { try missing.validateForSaving() }
        assertUnsavable(.missingCurrency) { try (decode(MainPayloads.archivedProject) as Project).validateForSaving() }
        assertUnsavable(.invalidColor("blue")) { try (decode(MainPayloads.category) as Domain.Category).validateForSaving() }
        for color in ["#12345", "#1234567", "#12345g", "1234567", "#１２３４５６", ""] {
            XCTAssertThrowsError(try Domain.Category(name: "C", colorHex: color).validateForSaving(), color)
        }
        assertUnsavable(.invalidReminderTime) { try (decode(MainPayloads.reminderWithoutTime) as Reminder).validateForSaving() }
        XCTAssertThrowsError(try Reminder(targetType: .task, targetID: UUID(), triggerDate: Date(), relativeOffset: 5))
        XCTAssertThrowsError(try Reminder(targetType: .task, targetID: UUID(), relativeOffset: .infinity))
        var milestone: Milestone = try decode(MainPayloads.milestoneWithoutDate)
        milestone.completedAt = Date()
        assertUnsavable(.completionTimeWithoutCompletion(id: milestone.id)) { try milestone.validateForSaving() }

        XCTAssertNoThrow(try (decode(MainPayloads.task) as TaskItem).validateForSaving())
        XCTAssertNoThrow(try (decode(MainPayloads.activeRoutine) as Routine).validateForSaving())
        XCTAssertNoThrow(try (decode(MainPayloads.activeProject) as Project).validateForSaving())
        XCTAssertTrue(try Domain.Category.defaultCategories.allSatisfy { try $0.validateForSaving(); return true })
    }

    func testCorruptScheduleHistoryIsRejected() throws {
        let plan = RecurrencePlan(start: try LocalDateTime(day: day(1, 10), hour: 9), rule: .init(frequency: .daily))
        func make(_ changes: [ScheduleVersion], _ pauses: [PausePeriod] = []) throws -> Routine {
            try Routine(title: "R", recurrenceRule: plan.rule, start: plan.start, scheduleChanges: changes, pauses: pauses)
        }
        let id = UUID()
        XCTAssertNoThrow(try make([.init(effectiveFrom: day(1, 10), plan: plan), .init(effectiveFrom: day(1, 12), plan: nil)]))
        XCTAssertThrowsError(try make([.init(effectiveFrom: day(1, 9), plan: nil)]), "before the first version")
        XCTAssertThrowsError(try make([.init(effectiveFrom: day(1, 20), plan: nil), .init(effectiveFrom: day(1, 15), plan: nil)]))
        XCTAssertThrowsError(try make([.init(id: id, effectiveFrom: day(1, 11), plan: nil), .init(id: id, effectiveFrom: day(1, 12), plan: nil)]))
        XCTAssertThrowsError(try make([.init(effectiveFrom: day(1, 12), plan: plan)]), "starts long before it applies")
        XCTAssertNoThrow(try make([.init(effectiveFrom: day(1, 11), plan: plan)]), "the 10th was completed before the change")
        // Versions of one series share its limit, and only a new series can have another.
        let limited = RecurrencePlan(start: plan.start, rule: .init(frequency: .daily, occurrenceLimit: 3))
        XCTAssertThrowsError(try make([.init(effectiveFrom: day(1, 10), plan: limited)]))
        XCTAssertNoThrow(try make([.init(effectiveFrom: day(1, 10), plan: limited, startsNewSeries: true)]))
        XCTAssertThrowsError(try make([.init(effectiveFrom: day(1, 10), plan: nil, startsNewSeries: true)]))
        XCTAssertThrowsError(try make([], [.init(firstDay: day(1, 5), lastDay: day(1, 4))]))
        XCTAssertThrowsError(try make([], [.init(firstDay: day(1, 5)), .init(firstDay: day(1, 9), lastDay: day(1, 9))]))
        XCTAssertThrowsError(try TaskItem(title: "T", pauses: [.init(firstDay: day(1, 5))]), "nothing to pause")
        // Decoding applies the same rules.
        let text = try encode(make([.init(effectiveFrom: day(1, 11), plan: nil)]))
        XCTAssertNoThrow(try decode(text, as: Routine.self))
        let broken = text.replacingOccurrences(of: #""effectiveFrom":"2026-01-11""#, with: #""effectiveFrom":"2026-01-01""#)
        XCTAssertThrowsError(try decode(broken, as: Routine.self))
    }

    func testProjectAndMilestoneOperations() throws {
        let now = Date(timeIntervalSince1970: 0)
        var project = try Project(title: "P", status: .completed)
        project.archive(at: now)
        project.archive(at: now + 5)
        XCTAssertEqual(project.archivedAt, now)
        project.unarchive(at: now + 6)
        XCTAssertFalse(project.isArchived)
        XCTAssertEqual(project.status, .completed)
        var milestone = try Milestone(projectID: project.id, title: "M", targetDay: day(3, 10))
        milestone.complete(at: now)
        milestone.complete(at: now + 5)
        XCTAssertEqual(milestone.completedAt, now)
        milestone.reopen(at: now + 6)
        XCTAssertEqual([milestone.isCompleted, milestone.completedAt != nil], [false, false])
    }

    // MARK: Dependency check

    /// Same decision and same error as adding the dependencies one at a time.
    func testDependencyCheckMatchesAddingOneAtATime() throws {
        var state: UInt64 = 7
        func random(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % bound
        }
        var accepted = 0, refused = 0
        for _ in 0..<2_000 {
            var items = try (0..<8).map { _ in try TaskItem(title: "T") }
            let tasks = items.map(\.id)
            for index in 1..<8 where random(4) == 0 { items[index].parentTaskID = tasks[random(index)] }
            var dependencies: [TaskDependency] = []
            for _ in 0..<random(9) {
                if let dependency = try? TaskDependency(taskID: tasks[random(8)], dependsOnTaskID: tasks[random(8)]) {
                    dependencies.append(dependency)
                }
            }
            var expected: DomainError?
            var added: [TaskDependency] = []
            for dependency in dependencies where expected == nil {
                do {
                    try DependencyValidator.validateAdding(dependency, to: added)
                    try TaskHierarchyValidator.validate(dependency, in: items)
                    added.append(dependency)
                } catch { expected = error as? DomainError }
            }
            var actual: DomainError?
            do { try TaskHierarchyValidator.validateAll(tasks: items, dependencies: dependencies) } catch { actual = error as? DomainError }
            XCTAssertEqual(actual, expected)
            if expected == nil { accepted += 1 } else { refused += 1 }
        }
        XCTAssertGreaterThan(min(accepted, refused), 300)
    }

    func testManyDependenciesAreCheckedQuickly() throws {
        let items = try (0..<10_000).map { _ in try TaskItem(title: "T") }
        let tasks = items.map(\.id)
        let dependencies = try (0..<6_000).map { try TaskDependency(taskID: tasks[$0 + 1], dependsOnTaskID: tasks[$0]) }
        let start = Date()
        try TaskHierarchyValidator.validateAll(tasks: items, dependencies: dependencies)
        let seconds = Date().timeIntervalSince(start)
        print("6,000 dependencies checked in \(seconds) s")
        // The goal is 0.5 s. Shared CI machines need some room, and the old check took several times this long.
        XCTAssertLessThan(seconds, 2)
    }
}
