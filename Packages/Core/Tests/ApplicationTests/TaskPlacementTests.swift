import XCTest
import Domain
import Application

final class TaskPlacementTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }
    private var today: LocalDay { now.today }

    private func add(planned: LocalDay? = nil, bookedInHours hours: [Double] = []) async throws -> TaskItem {
        let task = try TaskItem(title: "A", plannedDay: planned, createdAt: now.date, updatedAt: now.date)
        try await actions.create(task, at: now)
        for hour in hours {
            let start = now.date + hour * 3600
            try await actions.create(try ScheduledWorkBlock(
                taskID: task.id, title: "A", startDate: start, endDate: start + 3600, createdAt: now.date, updatedAt: now.date
            ), at: now)
        }
        return task
    }

    private func state(_ task: TaskItem) async throws -> (task: TaskItem, blocks: [ScheduledWorkBlock]) {
        let found = try await store.find(TaskItem.self, task.id)
        let blocks = try await store.page(ScheduledWorkBlock.self, .workBlocksOfTasks([task.id]), limit: 50).items.map(\.value)
        return (try XCTUnwrap(found?.value), blocks.sorted { $0.startDate < $1.startDate })
    }

    func testANewDayTakesTheBookedTimeAlongWhateverDayWasPlanned() async throws {
        let friday = today.adding(days: 7)
        for planned in [nil, today, today.adding(days: 3)] {
            let task = try await add(planned: planned, bookedInHours: [1])
            try await actions.place(task.id, .day(friday), at: now)
            let after = try await state(task)
            XCTAssertEqual(after.blocks.map(\.startDate), [now.date + 3600 + 7 * 86_400])
            XCTAssertEqual(after.task.plannedDay, planned == nil ? nil : friday)
        }
    }

    func testAMissedTimeMovesToo() async throws {
        let task = try await add(bookedInHours: [-3])
        try await actions.place(task.id, .day(today.adding(days: 1)), at: now)
        let after = try await state(task)
        XCTAssertEqual(after.blocks.map(\.startDate), [now.date - 3 * 3600 + 86_400])
    }

    func testAMissedTimeStaysOnceTheTaskIsPlannedForLater() async throws {
        let task = try await add(planned: today, bookedInHours: [-30])
        try await actions.place(task.id, .day(today.adding(days: 1)), at: now)
        let after = try await state(task)
        XCTAssertEqual(after.blocks.map(\.startDate), [now.date - 30 * 3600])
        XCTAssertEqual(after.task.plannedDay, today.adding(days: 1))
    }

    func testOfSeveralTimesOnlyTheNextOneMoves() async throws {
        let task = try await add(planned: today.adding(days: 1), bookedInHours: [-30, 2, 24])
        try await actions.place(task.id, .day(today.adding(days: 5)), at: now)
        let after = try await state(task)
        XCTAssertEqual(after.blocks.map { $0.startDate.timeIntervalSince(now.date) / 3600 }, [-30, 24, 122])
        XCTAssertEqual(after.task.plannedDay, today.adding(days: 1))
    }

    func testANewTimeChangesOrMakesTheBooking() async throws {
        for hours in [[], [1.0]] {
            let task = try await add(planned: today, bookedInHours: hours)
            let start = now.date + 2 * 86_400
            try await actions.place(task.id, .time(start, length: 1800), at: now)
            let after = try await state(task)
            XCTAssertEqual(after.blocks.map(\.startDate), [start])
            XCTAssertEqual(after.blocks.map(\.endDate), [start + 1800])
            XCTAssertEqual(after.task.plannedDay, today.adding(days: 2))
        }
    }

    func testTakingTheTimeAwayAndUndo() async throws {
        let task = try await add(bookedInHours: [1])
        let before = try await state(task)
        let entry = try await actions.place(task.id, .dayOnly(today), at: now)
        var after = try await state(task)
        XCTAssertEqual(after.blocks, [])
        XCTAssertEqual(after.task.plannedDay, today)
        try await store.undo(entry.id, at: now.date)
        after = try await state(task)
        XCTAssertEqual(after.blocks.map(\.startDate), before.blocks.map(\.startDate))
        XCTAssertNil(after.task.plannedDay)
        try await actions.place(task.id, .nowhere, at: now)
        after = try await state(task)
        XCTAssertEqual(after.blocks, [])
        XCTAssertNil(after.task.plannedDay)
    }

    func testANewTitleReachesTheBooking() async throws {
        let task = try await add(bookedInHours: [1])
        try await actions.place(task.id, nil, at: now) { $0.title = "B" }
        let after = try await state(task)
        XCTAssertEqual(after.blocks.map(\.title), ["B"])
        XCTAssertEqual(after.blocks.map(\.startDate), [now.date + 3600])
    }
}

final class SwipePlanTests: XCTestCase {
    /// Friday, 15 January 2027, 08:00.
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private var today: LocalDay { now.today }
    private var tomorrow: LocalDay { today.adding(days: 1) }

    private func plan(
        planned: LocalDay? = nil, project: UUID? = UUID(), bookedInHours hours: Double? = nil, isWaiting: Bool = false,
        _ change: (inout TaskItem) -> Void = { _ in }
    ) throws -> SwipePlan {
        var task = try TaskItem(title: "A", projectID: project, plannedDay: planned)
        change(&task)
        let booking = try hours.map {
            try ScheduledWorkBlock(taskID: task.id, title: "A", startDate: now.date + $0 * 3600, endDate: now.date + $0 * 3600 + 60)
        }
        return SwipePlan.task(task, booking: booking, isWaiting: isWaiting, at: now)
    }

    func testRightMovesATaskToTodayOrFromTodayToTomorrow() throws {
        XCTAssertEqual(try plan(), SwipePlan(left: .complete, .focus, right: .move(today), .delete))
        XCTAssertEqual(try plan(planned: today).rightShort, .move(tomorrow))
        XCTAssertEqual(try plan(planned: today.adding(days: -2)).rightShort, .move(today))
        XCTAssertEqual(try plan(planned: today.adding(days: 4)).rightShort, .move(today))
    }

    func testABookedTimeThatHasPassedTodayGoesToTomorrow() throws {
        XCTAssertEqual(try plan(bookedInHours: 2).rightShort, .move(tomorrow))
        XCTAssertEqual(try plan(bookedInHours: 50).rightShort, .move(today), "Sunday 10:00 is still to come today")
        XCTAssertEqual(try plan(bookedInHours: 46).rightShort, .move(tomorrow), "06:00 has passed today")
        XCTAssertEqual(try plan(bookedInHours: 40).rightShort, .move(today), "All day has no time to pass")
    }

    func testEveryOpenTaskCanBeDeleted() throws {
        for project in [nil, UUID()] {
            XCTAssertEqual(try plan(project: project).rightLong, .delete)
            XCTAssertEqual(try plan(planned: today, project: project, bookedInHours: 2, isWaiting: true).rightLong, .delete)
        }
    }

    func testWhatWaitsIsNotStartedAndWhatIsDoneIsPutAway() throws {
        XCTAssertEqual(try plan(isWaiting: true).leftLong, .complete)
        XCTAssertEqual(
            try plan { ($0.status, $0.completedAt) = (.completed, now.date) }, SwipePlan(left: .reopen, right: .archive, .delete)
        )
    }

    func testOccurrencesAndEvents() throws {
        let later = now.date + 3 * 86_400
        XCTAssertEqual(
            SwipePlan.occurrence(on: later, isCompleted: false, isPaused: false, isTask: false, at: now),
            SwipePlan(left: .complete, right: .move(today.adding(days: 4)), .skip)
        )
        XCTAssertEqual(
            SwipePlan.occurrence(on: now.date - 86_400, isCompleted: false, isPaused: false, isTask: true, at: now),
            SwipePlan(left: .complete, .focus, right: .move(tomorrow), .skip)
        )
        XCTAssertNil(SwipePlan.occurrence(on: later, isCompleted: false, isPaused: true, isTask: true, at: now).leftShort)
        let event = try ScheduledWorkBlock(title: "E", startDate: later, endDate: later + 60)
        XCTAssertEqual(
            SwipePlan.event(event, at: now), SwipePlan(left: .edit, right: .move(today.adding(days: 4)), .delete)
        )
    }
}
