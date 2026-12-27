import XCTest
import Domain
import Application

final class AssistantTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }

    private func day(_ day: Int) throws -> LocalDay { try LocalDay(year: 2027, month: 1, day: day) }
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        try LocalDateTime(day: self.day(day), hour: hour, minute: minute).date(in: .gmt)
    }

    @discardableResult
    private func add(_ title: String, _ change: (inout TaskItem) -> Void = { _ in }) async throws -> TaskItem {
        var task = try TaskItem(title: title, createdAt: now.date, updatedAt: now.date)
        change(&task)
        try await actions.create(task, at: now)
        return task
    }

    private func plan(_ requests: AssistantRequest..., projects: [Project] = []) async throws -> AssistantPlanner.Result {
        var options = TaskListOptions()
        options.showsCompleted = false
        let rows = try await PlanningLists(store).tasks(options, at: now).groups.flatMap(\.rows)
        return AssistantPlanner(rows: rows, projects: projects).plan(requests, at: now)
    }

    private func only(_ request: AssistantRequest, line: UInt = #line) async throws -> AssistantProposal {
        let result = try await plan(request)
        XCTAssertEqual(result.notes, [], line: line)
        return try XCTUnwrap(result.proposals.first, line: line)
    }

    private func blocks(_ id: UUID) async throws -> [ScheduledWorkBlock] {
        try await store.page(ScheduledWorkBlock.self, .workBlocksOfTasks([id])).items.map(\.value)
    }

    private func when(_ words: String) async throws -> TypedEntry.When? {
        guard case .add(let when, _, _, _) = try await plan(.init(.add, "X", when: words)).proposals.first?.change else { return nil }
        return when
    }

    func testANewTaskWithATimeAndAReminderIsOneStep() async throws {
        let proposal = try await only(.init(.add, "Call Mia", when: "tomorrow at 3", minutesBefore: 10))
        XCTAssertEqual(proposal.change, .add(.init(.scheduled, try day(16), .init(hour: 15, minute: 0)), projectID: nil, categoryID: nil, .before(minutes: 10)))
        let entry = try await actions.carryOut(proposal, at: now)
        XCTAssertEqual(entry.changes.count, 3)
        let notices = try await ReminderPlanner(store).next(at: now).notices
        XCTAssertEqual(notices.map(\.date), [try date(16, 14, 50)])
        XCTAssertEqual(notices.first?.title, "Call Mia")
        _ = try await store.undo(entry.id, at: now.date)
        let left = try await store.page(TaskItem.self, .tasks(TaskFilter())).items.count + store.page(Reminder.self, .allReminders).items.count
        XCTAssertEqual(left, 0)
    }

    func testTimesAsPeopleSayThem() async throws {
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> TypedEntry.When? {
            .init(.scheduled, try self.day(day), .init(hour: hour, minute: minute))
        }
        for (words, expected) in try [
            ("tomorrow at 9", at(16, 9)), ("tomorrow evening at 8", at(16, 20)), ("this afternoon at 4", at(15, 16)), ("tomorrow at 7 in the evening", at(16, 19)), ("Monday at 12", at(18, 12)), ("at 5 p.m.", at(15, 17)),
            ("3:30 PM tomorrow", at(16, 15, 30)), ("in 20 minutes", at(15, 8, 20)), ("in an hour", at(15, 9)), ("tomorrow at 15:00", at(16, 15)),
            ("on Friday", .init(.plannedDay, day(22))), ("by Friday", .init(.deadline, day(22))), ("January 20", .init(.plannedDay, day(20)))
        ] {
            let found = try await when(words)
            XCTAssertEqual(found, expected, words)
        }
    }

    func testUnclearOrPastTimesAreSaidNotGuessed() async throws {
        for words in ["the day after tomorrow", "every Friday", "soon", "today at 7am"] {
            let result = try await plan(.init(.add, "X", when: words))
            XCTAssertEqual(result.proposals, [], words)
            XCTAssertEqual(result.notes.count, 1, words)
        }
        // What a model writes for nothing is nothing.
        let proposal = try await only(.init(.add, "X", when: "none", place: "null"))
        XCTAssertEqual(proposal.change, .add(nil, projectID: nil, categoryID: nil, nil))
    }

    func testMovingKeepsWhatWasNotSaid() async throws {
        let task = try await add("Cardio")
        try await actions.carryOut(try await only(.init(.move, "cardio", when: "Monday at 10")), at: now)
        try await actions.carryOut(try await only(.init(.move, "the Cardio", when: "to 5pm")), at: now)
        var found = try await blocks(task.id)
        XCTAssertEqual(found.map(\.startDate), [try date(18, 17)])
        try await actions.carryOut(try await only(.init(.move, "Cardio", when: "to Wednesday")), at: now)
        found = try await blocks(task.id)
        XCTAssertEqual(found.map(\.startDate), [try date(20, 17)])
        XCTAssertEqual(found.map(\.endDate), [try date(20, 17, 30)])
    }

    func testMovingAPlannedDayAndADeadline() async throws {
        let today = now.today
        let task = try await add("Report") { $0.plannedDay = today }
        try await actions.carryOut(try await only(.init(.move, "Report", when: "tomorrow")), at: now)
        try await actions.carryOut(try await only(.init(.move, "Report", when: "by Friday")), at: now)
        var saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved?.plannedDay, try day(16))
        XCTAssertEqual(saved?.deadline?.due, .day(try day(22)))
        // With a time, the plan follows, so it is not on two days.
        try await actions.carryOut(try await only(.init(.move, "Report", when: "Monday 9am")), at: now)
        saved = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(saved?.plannedDay, try day(18))
        let starts = try await blocks(task.id).map(\.startDate)
        XCTAssertEqual(starts, [try date(18, 9)])
    }

    func testNamesOfTasks() async throws {
        try await add("Review cardio lectures")
        try await add("Cardio practice")
        try await add("Cardio")
        try await add("Water plants")
        try await add("water plants")
        let exact = try await only(.init(.finish, "cardio"))
        XCTAssertEqual(exact.title, "Cardio")
        let words = try await only(.init(.finish, "cardio lectures"))
        XCTAssertEqual(words.title, "Review cardio lectures")
        let unclear = try await plan(.init(.finish, "water plants"), .init(.finish, "Nephro"), .init(.finish, " "), .init(.other, "How is my day?"))
        XCTAssertEqual(unclear.proposals, [])
        XCTAssertEqual(unclear.notes.count, 3)
        XCTAssertTrue(unclear.hasOther)
    }

    func testRemindersOfTasksThatExistAndThatDoNot() async throws {
        let task = try await add("Pay rent")
        let known = try await only(.init(.remind, "pay rent", remindAt: "tomorrow at 9am"))
        XCTAssertEqual(known.change, .remind(task.id, .at(try date(16, 9))))
        try await actions.carryOut(known, at: now)
        let impossible = try await plan(.init(.remind, "pay rent", minutesBefore: 10))
        XCTAssertEqual(impossible.proposals, [])
        XCTAssertEqual(impossible.notes.count, 1)
        // A new one is planned for the day of its reminder.
        for request in [AssistantRequest(.remind, "Call Mom", when: "5pm"), .init(.add, "Call Mom", remindAt: "5pm")] {
            let new = try await only(request)
            XCTAssertEqual(new.change, .add(.init(.plannedDay, now.today), projectID: nil, categoryID: nil, .at(try date(15, 17))))
        }
        let dates = try await ReminderPlanner(store).next(at: now).notices.map(\.date)
        XCTAssertEqual(dates, [try date(16, 9)])
    }

    func testFinishingRefusesOpenSubtasksAndStaleTasks() async throws {
        let parent = try await add("Trip")
        try await add("Pack") { $0.parentTaskID = parent.id }
        let trip = try await only(.init(.finish, "Trip"))
        do { try await actions.carryOut(trip, at: now); XCTFail("Finished") } catch { XCTAssertEqual(error as? AssistantError, .hasOpenSubtasks) }
        let pack = try await only(.init(.move, "Pack", when: "tomorrow"))
        _ = try await actions.complete([parent.id], openSubtasks: .completeToo, at: now)
        do { try await actions.carryOut(pack, at: now); XCTFail("Moved") } catch { XCTAssertNotNil(error as? ActionError) }
    }

    func testProjectsAreFoundByNameAndNeverCreated() async throws {
        let project = try Project(title: "Website relaunch", createdAt: now.date, updatedAt: now.date)
        let result = try await plan(
            .init(.add, "Draft", place: "website relaunch project"), .init(.add, "Sketch", place: "Garden"), projects: [project]
        )
        XCTAssertEqual(result.proposals.map(\.change), [
            .add(nil, projectID: project.id, categoryID: nil, nil), .add(nil, projectID: nil, categoryID: nil, nil)
        ])
        XCTAssertEqual(result.notes.count, 1)
    }
}
