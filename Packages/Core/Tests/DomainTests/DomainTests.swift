import XCTest
@testable import Domain

final class DomainTests: XCTestCase {
    func testTaskValidationRejectsEmptyTitle() {
        XCTAssertThrowsError(try TaskItem(title: "   ")) { error in
            XCTAssertEqual(error as? DomainError, .emptyTitle)
        }
    }

    func testTaskValidationRejectsNonPositiveDuration() {
        XCTAssertThrowsError(try TaskItem(title: "Write spec", estimatedDuration: 0)) { error in
            XCTAssertEqual(error as? DomainError, .invalidDuration(0))
        }
    }

    func testTagsAreCanonicalOrRefused() throws {
        let task = try TaskItem(title: "Shop", tags: ["+Errands", "home", "errands", "follow-up"])
        XCTAssertEqual(task.tags, ["errands", "home", "follow-up"])
        XCTAssertTrue(task.hasTag("+ERRANDS"))
        XCTAssertFalse(task.hasTag("+3"))
        for bad in ["+3", "+", "two words", "a/b", String(repeating: "a", count: 41)] {
            XCTAssertThrowsError(try TaskItem(title: "Shop", tags: [bad]), bad) { error in
                XCTAssertEqual(error as? DomainError, .invalidTag(bad))
            }
        }
        // Edited into a non-canonical state after creation: refused before saving, not silently fixed.
        var edited = task
        edited.tags = ["Errands"]
        XCTAssertThrowsError(try edited.validateForSaving())
        // A payload from before tags has no key and decodes with none; a present one round-trips.
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let untagged = try TaskItem(title: "Plain")
        XCTAssertFalse(String(decoding: try encoder.encode(untagged), as: UTF8.self).contains("tags"))
        XCTAssertEqual(try decoder.decode(TaskItem.self, from: encoder.encode(task)).tags, task.tags)
        XCTAssertEqual(try decoder.decode(TaskItem.self, from: encoder.encode(untagged)).tags, [])
    }

    func testOverdueDetection() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let past = now.addingTimeInterval(-3600)
        let overdue = try TaskItem(title: "Submit report", deadline: Deadline(dueDate: past))
        XCTAssertTrue(overdue.isOverdue(asOf: now))

        var completed = overdue
        completed.status = .completed
        XCTAssertFalse(completed.isOverdue(asOf: now))
    }

    func testDependencySelfAndCycleDetection() throws {
        let a = UUID()
        let b = UUID()
        let c = UUID()

        XCTAssertThrowsError(try TaskDependency(taskID: a, dependsOnTaskID: a)) { error in
            XCTAssertEqual(error as? DomainError, .selfDependency(taskID: a))
        }

        let d1 = try TaskDependency(taskID: a, dependsOnTaskID: b)
        let d2 = try TaskDependency(taskID: b, dependsOnTaskID: c)
        let cycle = try TaskDependency(taskID: c, dependsOnTaskID: a)

        XCTAssertThrowsError(try DependencyValidator.validateAdding(cycle, to: [d1, d2])) { error in
            XCTAssertEqual(error as? DomainError, .dependencyCycle(from: c, to: a))
        }

        XCTAssertThrowsError(try DependencyValidator.validateAdding(d1, to: [d1])) { error in
            XCTAssertEqual(error as? DomainError, .duplicateDependency(taskID: a, dependsOnTaskID: b))
        }
    }

    func testProjectProgressMethods() throws {
        var project = try Project(title: "Launch", progressMethod: .taskCount)
        let t1 = try TaskItem(title: "T1", status: .completed, priority: .low, projectID: project.id, estimatedDuration: 3600)
        let t2 = try TaskItem(title: "T2", status: .todo, priority: .urgent, projectID: project.id, estimatedDuration: 7200)
        let m1 = try Milestone(projectID: project.id, title: "Alpha", isCompleted: true)
        let m2 = try Milestone(projectID: project.id, title: "Beta", isCompleted: false)

        XCTAssertEqual(ProjectProgressCalculator.progress(for: project, tasks: [t1, t2], milestones: [m1, m2]), 0.5, accuracy: 0.0001)

        project.progressMethod = .priorityWeighted
        XCTAssertEqual(ProjectProgressCalculator.progress(for: project, tasks: [t1, t2], milestones: [m1, m2]), 1.0 / 5.0, accuracy: 0.0001)

        project.progressMethod = .durationWeighted
        XCTAssertEqual(ProjectProgressCalculator.progress(for: project, tasks: [t1, t2], milestones: [m1, m2]), 1.0 / 3.0, accuracy: 0.0001)

        project.progressMethod = .milestoneBased
        XCTAssertEqual(ProjectProgressCalculator.progress(for: project, tasks: [t1, t2], milestones: [m1, m2]), 0.5, accuracy: 0.0001)

        project.progressMethod = .manual
        project.manualProgress = 0.75
        XCTAssertEqual(ProjectProgressCalculator.progress(for: project, tasks: [t1, t2], milestones: [m1, m2]), 0.75, accuracy: 0.0001)
    }

    func testWorkingHoursValidation() {
        XCTAssertThrowsError(try WorkingHoursRule(weekday: .monday, isWorkingDay: true, startMinutes: 1000, endMinutes: 900))
        XCTAssertNoThrow(try WorkingHoursRule(weekday: .sunday, isWorkingDay: false, startMinutes: 0, endMinutes: 0))
    }

    func testDefaultCategoriesContainExpectedSeeds() {
        let names = Set(Category.defaultCategories.map(\.name))
        XCTAssertTrue(names.contains("Professional"))
        XCTAssertTrue(names.contains("Research"))
        XCTAssertTrue(names.contains("Routines"))
        XCTAssertTrue(names.contains("Household"))
    }

    func testAnchorDayOfMonthValidation() {
        XCTAssertNoThrow(try RecurrenceRule(frequency: .monthly, anchorDayOfMonth: 1).validate())
        XCTAssertNoThrow(try RecurrenceRule(frequency: .quarterly, anchorDayOfMonth: 31).validate())
        XCTAssertNoThrow(try RecurrenceRule(frequency: .yearly, anchorDayOfMonth: 15).validate())
        // Non-applicable frequencies should not fail even if anchorDayOfMonth is unused/out-of-range
        XCTAssertNoThrow(try RecurrenceRule(frequency: .daily, anchorDayOfMonth: 0).validate())

        XCTAssertThrowsError(try RecurrenceRule(frequency: .monthly, anchorDayOfMonth: 0).validate()) { error in
            XCTAssertEqual(error as? DomainError, .invalidAnchorDayOfMonth(0))
        }
        XCTAssertThrowsError(try RecurrenceRule(frequency: .yearly, anchorDayOfMonth: 32).validate()) { error in
            XCTAssertEqual(error as? DomainError, .invalidAnchorDayOfMonth(32))
        }
    }

    func testASuggestedHourIsNeverPastToday() throws {
        let day = try LocalDay(year: 2026, month: 12, day: 26)
        func at(_ hour: Int, _ minute: Int) throws -> Date {
            try LocalDateTime(day: day, hour: hour, minute: minute).date(in: .gmt)
        }
        XCTAssertEqual(day.suggestedHour(usual: 9, now: try at(6, 30), in: .gmt), 9)
        XCTAssertEqual(day.suggestedHour(usual: 9, now: try at(9, 0), in: .gmt), 10)
        XCTAssertEqual(day.suggestedHour(usual: 9, now: try at(18, 45), in: .gmt), 19)
        XCTAssertNil(day.suggestedHour(usual: 9, now: try at(23, 5), in: .gmt))
        XCTAssertEqual(day.adding(days: 1).suggestedHour(usual: 9, now: try at(18, 45), in: .gmt), 9)
    }
}
