import XCTest
@testable import Domain
@testable import RecurrenceEngine

/// One regression test per defect in docs/phase-0-plan.md, section 1.
/// Written against the pre-repair API and observed failing before any fix.
final class DefectRegressionTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()
    private var engine: RecurrenceEngine { RecurrenceEngine(calendar: calendar) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func days(_ occurrences: [RecurrenceOccurrence]) -> [Int] {
        occurrences.map { calendar.component(.day, from: $0.effectiveDate) }
    }

    func testD1AllDayDeadlineIsNotOverdueUntilTheDayEnds() throws {
        let task = try TaskItem(title: "Tax", deadline: Deadline(dueDate: date(2026, 1, 5, 0), isAllDay: true))
        XCTAssertFalse(task.isOverdue(asOf: date(2026, 1, 5, 10)))
        XCTAssertFalse(task.isOverdue(asOf: date(2026, 1, 5, 23)))
        XCTAssertTrue(task.isOverdue(asOf: date(2026, 1, 6, 0)))
    }

    func testD2TodayIsPendingInStreakUntilTheDayEnds() throws {
        let routine = try Routine(
            title: "Walk",
            recurrenceRule: RecurrenceRule(frequency: .daily),
            startDate: date(2026, 5, 1),
            completionHistory: [date(2026, 5, 1), date(2026, 5, 2), date(2026, 5, 3)]
        )
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: date(2026, 5, 4, 10)), 3)
        XCTAssertEqual(try engine.currentStreak(for: routine, asOf: date(2026, 5, 5, 0)), 0)
    }

    func testD3OccurrenceMovedEarlierIntoWindowIsReturned() throws {
        let moved = RecurrenceException(
            ownerID: UUID(), originalDate: date(2026, 3, 10), kind: .rescheduled, overrideDate: date(2026, 3, 5, 15)
        )
        let occurrences = try engine.occurrences(
            for: RecurrenceRule(frequency: .weekly),
            startDate: date(2026, 3, 3),
            within: DateInterval(start: date(2026, 3, 4), end: date(2026, 3, 6)),
            exceptions: [moved]
        )
        XCTAssertEqual(occurrences.map(\.effectiveDate), [date(2026, 3, 5, 15)])
        XCTAssertEqual(occurrences.map(\.originalDate), [date(2026, 3, 10)])
    }

    func testD4NoOccurrenceBeforeStartAndLimitIsNotConsumed() throws {
        let occurrences = try engine.occurrences(
            for: RecurrenceRule(frequency: .monthly, occurrenceLimit: 2, anchorDayOfMonth: 15),
            startDate: date(2026, 1, 31),
            within: DateInterval(start: date(2026, 1, 1), end: date(2026, 12, 31))
        )
        XCTAssertEqual(occurrences.map(\.effectiveDate), [date(2026, 2, 15), date(2026, 3, 15)])
    }

    func testD5OldRulesStillProduceOccurrences() throws {
        let occurrences = try engine.occurrences(
            for: RecurrenceRule(frequency: .daily),
            startDate: date(1996, 1, 1),
            within: DateInterval(start: date(2026, 1, 1, 0), end: date(2026, 1, 3, 23))
        )
        XCTAssertEqual(days(occurrences), [1, 2, 3])
    }

    func testD6CustomRuleIsRefusedInsteadOfActingAsEveryNDays() {
        XCTAssertThrowsError(try engine.occurrences(
            for: RecurrenceRule(frequency: .custom, customRuleKey: "last-friday"),
            startDate: date(2026, 1, 1),
            within: DateInterval(start: date(2026, 1, 1), end: date(2026, 1, 5))
        ))
    }

    func testD7DefaultCategoriesAreStable() {
        XCTAssertEqual(Domain.Category.defaultCategories, Domain.Category.defaultCategories)
        XCTAssertEqual(Set(Domain.Category.defaultCategories.map(\.id)).count, 9)
    }

    func testD8UnestimatedOpenTaskPreventsFullDurationProgress() throws {
        let project = try Project(title: "P", progressMethod: .durationWeighted)
        let done = try TaskItem(title: "A", status: .completed, projectID: project.id, estimatedDuration: 60)
        let open = try TaskItem(title: "B", projectID: project.id)
        XCTAssertEqual(
            ProjectProgressCalculator.progress(for: project, tasks: [done, open], milestones: []), 0.5, accuracy: 0.0001
        )
    }

    func testD9DecodingRejectsInvalidTask() throws {
        var task = try TaskItem(title: "Valid")
        task.title = "  "
        let data = try JSONEncoder().encode(task)
        XCTAssertThrowsError(try JSONDecoder().decode(TaskItem.self, from: data))
    }

    func testD10ArchivedButNeverCompletedTaskIsNotProgress() throws {
        let project = try Project(title: "P", progressMethod: .taskCount)
        // Goes through JSON because the old payload spelled archiving as a status.
        let encoded = try JSONEncoder().encode(try TaskItem(title: "Abandoned", projectID: project.id))
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        payload["status"] = "archived"
        let task = try JSONDecoder().decode(TaskItem.self, from: JSONSerialization.data(withJSONObject: payload))
        for method in [ProjectProgressMethod.taskCount, .priorityWeighted, .durationWeighted] {
            var configured = project
            configured.progressMethod = method
            XCTAssertEqual(ProjectProgressCalculator.progress(for: configured, tasks: [task], milestones: []), 0)
        }
    }
}
