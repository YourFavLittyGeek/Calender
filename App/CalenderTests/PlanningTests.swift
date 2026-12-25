import XCTest
import Domain
import RecurrenceEngine
import Application
@testable import Calender

/// Projects, routines and single tasks, on a real database in a folder of its own.
@MainActor
final class PlanningTests: XCTestCase {
    private var model: AppModel!
    private var today: LocalDay { LocalDay(containing: Date(), in: .current) }

    override func setUp() async throws {
        model = AppModel(folder: FileManager.default.temporaryDirectory.appendingPathComponent("app-\(UUID().uuidString)"))
        await model.open()
        XCTAssertEqual(model.state, .ready)
    }

    /// Changes arrive a moment later.
    private func wait(_ text: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), text, line: line)
    }

    private func check(_ isDone: Bool, line: UInt = #line) { XCTAssertTrue(isDone, model.problem ?? "", line: line) }

    private func addTask(_ title: String, to project: Project? = nil, under parent: TaskItem? = nil) async throws -> TaskItem {
        check(await model.addTask(title, to: project, under: parent))
        try await wait("added") { model.openTasks.contains { $0.task.title == title } }
        return try XCTUnwrap(model.openTasks.first { $0.task.title == title }?.task)
    }

    private func addProject(_ title: String) async throws -> Project {
        check(await model.create(try Project(title: title, categoryID: model.categories[0].id)))
        try await wait("project") { model.projects.contains { $0.title == title } }
        return try XCTUnwrap(model.projects.first { $0.title == title })
    }

    /// A routine that began in the past, as if the app had been in use since.
    private func addRoutine(startedDaysAgo days: Int, hour: Int = 0) async throws -> Routine {
        check(await model.addRoutine("Stretch", area: nil, duration: 600, ScheduleDraft(first: try LocalDateTime(day: today.adding(days: -days), hour: hour))))
        try await wait("routine") { !model.routines.isEmpty }
        return model.routines[0]
    }

    // MARK: Projects

    func testAProjectShowsProgressMilestonesAndSubtasksInOrder() async throws {
        let project = try await addProject("Move")
        let boxes = try await addTask("Boxes", to: project), van = try await addTask("Van", to: project)
        let tape = try await addTask("Tape", under: boxes)
        XCTAssertEqual(tape.projectID, project.id)
        XCTAssertEqual(tape.categoryID, project.categoryID)
        check(await model.addMilestone("Keys", on: today, to: project.id))
        check(await model.addMilestone("Done", on: nil, to: project.id))
        await model.setCompleted(van, true)
        let loaded = await model.projectDetails(project.id), details = try XCTUnwrap(loaded)
        XCTAssertEqual(details.tasks.map { "\($0.depth) \($0.row.task.title)" }, ["0 Boxes", "1 Tape", "0 Van"])
        XCTAssertEqual(details.card.progress, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(details.card.openTasks, 2)
        XCTAssertEqual(details.milestones.map(\.title), ["Keys", "Done"])
        await model.setCompleted(details.milestones[0], true)
        try await wait("read") { model.revision > 0 }
        let cards = await model.projectCards(in: project.categoryID), others = await model.projectCards(in: model.categories[1].id)
        XCTAssertEqual(cards.map(\.completedMilestones), [1])
        XCTAssertEqual(others, [])
        await model.setArchived(project, true)
        let archived = await model.archivedProjects()
        XCTAssertEqual(archived.map(\.id), [project.id])
    }

    func testTasksCanBeShownByAreaAndPageByPage() async throws {
        let area = model.categories[2]
        for index in 0..<120 { check(await model.addTask("Task \(index)")) }
        let one = try await addTask("Task 0")
        await model.setCategory(one, area)
        await model.show(area: nil)
        XCTAssertEqual(model.openTasks.count, 100)
        XCTAssertTrue(model.hasMoreOpenTasks)
        await model.showMoreOpenTasks()
        XCTAssertEqual(model.openTasks.count, 121)
        XCTAssertFalse(model.hasMoreOpenTasks)
        await model.show(area: area.id)
        XCTAssertEqual(model.openTasks.map(\.id), [one.id])
        // A deleted area cannot stay chosen.
        await model.moveToTrash(area.recordID)
        try await wait("all again") { model.area == nil && model.openTasks.count == 100 }
    }

    // MARK: One task

    func testCirclesAreRefusedWithAReason() async throws {
        let parent = try await addTask("Parent"), child = try await addTask("Child", under: parent)
        let first = try await addTask("First"), second = try await addTask("Second")
        check(await model.addDependency(of: second.id, on: first.id))

        func refusals(_ id: UUID, _ relation: AppModel.Relation) async -> [String: String?] {
            let choices = await model.choices(for: id, as: relation, matching: "")
            return Dictionary(uniqueKeysWithValues: choices.map { ($0.task.title, $0.refusal) })
        }
        let parents = await refusals(parent.id, .parent)
        XCTAssertEqual(parents, ["Child": "This would make the task a subtask of itself.", "First": nil, "Second": nil])
        let waiting = await refusals(first.id, .dependency)
        XCTAssertEqual(waiting, ["Parent": nil, "Child": nil, "Second": "These tasks would wait for each other."])
        let family = await refusals(child.id, .dependency)
        XCTAssertEqual(family["Parent"], "A task cannot wait for its own subtask, or the other way round.")
        let again = await refusals(second.id, .dependency)
        XCTAssertEqual(again["First"], "It already waits for this task.")
        // A subtask of a task cannot wait for it, also if the dependency was there first.
        let under = await refusals(second.id, .parent)
        XCTAssertEqual(under["First"], "A task cannot wait for its own subtask, or the other way round.")
        let found = await model.choices(for: first.id, as: .dependency, matching: "PAR")
        XCTAssertEqual(found.map(\.task.title), ["Parent"])

        // The database refuses it too.
        let isSaved = await model.addDependency(of: first.id, on: second.id)
        XCTAssertFalse(isSaved)
        XCTAssertEqual(model.problem, "These tasks would wait for each other.")

        let loaded = await model.taskDetails(second.id), details = try XCTUnwrap(loaded)
        XCTAssertEqual(details.waitsFor.map(\.task.title), ["First"])
        let other = await model.taskDetails(first.id)
        XCTAssertEqual(other?.blocks.map(\.task.title), ["Second"])
        await model.removeDependency(details.waitsFor[0].id)
        let after = await model.taskDetails(second.id)
        XCTAssertEqual(after?.waitsFor, [])
    }

    func testDaysDeadlineAndTimesAreSeparate() async throws {
        let task = try await addTask("Report"), day = today
        let start = day.adding(days: 1).start(in: .current) + 36_000
        await model.edit(task.id) { $0.plannedDay = day }
        await model.edit(task.id) { $0.deadline = Deadline(due: .day(day.adding(days: 3)), isHard: true) }
        check(await model.addWorkBlock(for: task, from: start, to: start + 3_600))
        let loaded = await model.taskDetails(task.id), details = try XCTUnwrap(loaded)
        XCTAssertEqual(details.task.plannedDay, day)
        XCTAssertEqual(details.task.deadline, Deadline(due: .day(day.adding(days: 3)), isHard: true))
        XCTAssertEqual(details.workBlocks.map(\.startDate), [start])
        check(await model.move(details.workBlocks[0], from: start + 3_600, to: start + 7_200))
        let isWrong = await model.move(details.workBlocks[0], from: start, to: start - 60)
        XCTAssertFalse(isWrong)
        let moved = await model.taskDetails(task.id)
        XCTAssertEqual(moved?.workBlocks.map(\.startDate), [start + 3_600])
        XCTAssertEqual(moved?.task.plannedDay, day)
        let isEmpty = await model.edit(task.id) { $0.title = "" }
        XCTAssertFalse(isEmpty)
    }

    func testCompletingAParentAsksAboutItsSubtasks() async throws {
        let parent = try await addTask("Parent"), child = try await addTask("Child", under: parent)
        await model.setCompleted(parent, true)
        XCTAssertEqual(model.completionQuestion, .init(task: parent, openSubtasks: 1))
        XCTAssertNil(model.problem)
        await model.complete(parent, withSubtasks: false)
        try await wait("only the parent") { model.openTasks.map(\.id) == [child.id] }
        await model.undo()
        try await wait("both open") { model.openTasks.count == 2 }
        await model.complete(parent, withSubtasks: true)
        try await wait("both done") { model.openTasks.isEmpty }
    }

    // MARK: Routines

    func testARoutineIsCompletedSkippedPausedAndEnded() async throws {
        let routine = try await addRoutine(startedDaysAgo: 0)
        try await wait("in Today") { model.today?.schedule.isEmpty == false }
        await model.act(.complete, on: routine.recordID, today)
        var row = await model.routineRows(in: nil)[0]
        XCTAssertEqual(row.streak, 1)
        XCTAssertEqual(row.openToday, [])
        await model.act(.undo, on: routine.recordID, today)
        await model.act(.skip, on: routine.recordID, today)
        let details = await model.routineDetails(routine.id)
        XCTAssertEqual(details?.days.map(\.state), [.skipped])
        XCTAssertEqual(details?.next.count, 3)

        check(await model.pause(routine))
        row = await model.routineRows(in: nil)[0]
        XCTAssertTrue(row.isPaused)
        check(await model.resume(routine))
        row = await model.routineRows(in: nil)[0]
        XCTAssertFalse(row.isPaused)
        check(await model.stopRepeating(routine.recordID))
        row = await model.routineRows(in: nil)[0]
        XCTAssertTrue(row.isStopped)
    }

    func testAPastDayIsComparedBeforeItIsChanged() async throws {
        let routine = try await addRoutine(startedDaysAgo: 3)
        await model.act(.complete, on: routine.recordID, today)
        let yesterday = today.adding(days: -1)
        // The direct way is refused.
        let isDirect = await model.act(.complete, on: routine.recordID, yesterday)
        XCTAssertFalse(isDirect)
        model.problem = nil
        let proposed = await model.correction(.complete(yesterday.start(in: .current) + 60), of: routine.recordID, on: yesterday)
        let correction = try XCTUnwrap(proposed)
        XCTAssertEqual(correction.preview.before.streak, 1)
        XCTAssertEqual(correction.preview.after.streak, 2)
        // Looking changes nothing.
        var details = await model.routineDetails(routine.id)
        XCTAssertEqual(details?.days.map(\.state), [.completed, .missed, .missed, .missed])
        check(await model.save(correction))
        details = await model.routineDetails(routine.id)
        XCTAssertEqual(details?.days.map(\.state), [.completed, .completed, .missed, .missed])
        XCTAssertEqual(details?.row.streak, 2)
        // The comparison is out of date now.
        let isRepeated = await model.save(correction)
        XCTAssertFalse(isRepeated)
        // A day on which it does not take place.
        let none = await model.correction(.skip, of: routine.recordID, on: today.adding(days: -30))
        XCTAssertNil(none)
        XCTAssertNotNil(model.problem)
    }

    func testANewScheduleShowsWhenItBeginsAndKeepsToday() async throws {
        let routine = try await addRoutine(startedDaysAgo: 0)
        await model.act(.complete, on: routine.recordID, today)
        let loaded = await model.plan(of: routine.recordID, on: today), plan = try XCTUnwrap(loaded)
        var draft = try XCTUnwrap(ScheduleDraft(plan, from: today))
        draft.interval = 2
        draft.setFirst(try LocalDateTime(day: today, hour: 7))
        let shown = try await model.previewChange(of: routine.recordID, to: draft, replacingUpcoming: false), change = try XCTUnwrap(shown)
        XCTAssertEqual(change.begins, routineStart(.todayAlreadyCompleted, today.adding(days: 1)))
        let expected = [1, 3, 5].map { today.adding(days: $0).start(in: .current) + 7 * 3_600 }
        // A change of the clocks can move the time by an hour, but not the day.
        XCTAssertEqual(change.next.map { LocalDay(containing: $0, in: .current) }, expected.map { LocalDay(containing: $0, in: .current) })
        XCTAssertEqual(change.streakBefore, change.streakAfter)
        check(await model.changeSchedule(of: routine.recordID, to: draft, begins: change.begins.day, replacingUpcoming: false))
        let details = await model.routineDetails(routine.id)
        XCTAssertEqual(details?.next, change.next)
        XCTAssertEqual(details?.days.map(\.state), [.completed])

        // Another one for later: the first is already planned, so it has to be replaced on purpose.
        do {
            _ = try await model.previewChange(of: routine.recordID, to: draft, replacingUpcoming: false)
            XCTFail("not refused")
        } catch { XCTAssertEqual(error as? DomainError, .conflictingScheduleChange(existing: today.adding(days: 1))) }
        let replacing = try await model.previewChange(of: routine.recordID, to: draft, replacingUpcoming: true)
        XCTAssertNotNil(replacing)
    }

    private func routineStart(_ reason: ScheduleChangeStart.Reason, _ day: LocalDay) -> ScheduleChangeStart {
        // Has no public initializer, so ask for one.
        var routine = try! Routine(title: "x", recurrenceRule: RecurrenceRule(frequency: .daily), start: LocalDateTime(day: today, hour: 0))
        if reason == .todayAlreadyCompleted { try! routine.completeOccurrence(on: today, today: today, at: Date()) }
        let start = routine.scheduleChangeStart(effectiveFrom: reason == .laterDay ? day : today, today: today)!
        XCTAssertEqual(start.day, day)
        return start
    }

    func testATaskCanRepeatAndStop() async throws {
        let task = try await addTask("Bins")
        check(await model.startRepeating(task, ScheduleDraft(first: try LocalDateTime(day: today, hour: 23, minute: 59))))
        try await wait("in Today") { model.today?.schedule.count == 1 }
        guard case .occurrence(let row)? = model.today?.schedule.first else { return XCTFail("no occurrence") }
        await model.act(.move(try LocalDateTime(day: today.adding(days: 2), hour: 9)), on: row.owner, row.occurrence.id.originalDay)
        try await wait("moved") { model.today?.schedule.isEmpty == true }
        check(await model.stopRepeating(task.recordID))
        await model.setCompleted(task, true)
        XCTAssertNil(model.problem)
    }

    func testFocusBelongsToATaskAndRunsOnce() async throws {
        let task = try await addTask("Write")
        await model.startFocus(on: task.id)
        try await wait("running") { model.activeFocusSession?.taskID == task.id }
        await model.startFocus(on: nil)
        XCTAssertEqual(model.problem, "A focus session is already running.")
        await model.focus(.pause, try XCTUnwrap(model.activeFocusSession))
        try await wait("paused") { model.activeFocusSession?.isPaused == true }
        await model.focus(.finish, try XCTUnwrap(model.activeFocusSession))
        try await wait("ended") { model.activeFocusSession == nil }
    }

    func testTheRingCountsEachThingOnce() async throws {
        let task = try await addTask("A"), other = try await addTask("B"), start = today.start(in: .current)
        await model.plan(other, daysFromToday: 0)
        check(await model.addWorkBlock(for: task, from: start, to: start + 600))
        check(await model.addWorkBlock(for: task, from: start + 600, to: start + 1_200))
        _ = try await addRoutine(startedDaysAgo: 0)
        try await wait("all") { model.today?.schedule.count == 3 && model.today?.toDo.count == 1 }
        XCTAssertEqual(DayProgress(try XCTUnwrap(model.today)).total, 3)
        await model.setCompleted(task, true)
        try await wait("one done") { model.today?.done.count == 1 }
        let progress = DayProgress(try XCTUnwrap(model.today))
        XCTAssertEqual([progress.done, progress.total], [1, 3])
    }
}

final class RepetitionTests: XCTestCase {
    private func day(_ year: Int, _ month: Int, _ day: Int) -> LocalDay { try! LocalDay(year: year, month: month, day: day) }
    private func start(_ day: LocalDay) -> LocalDateTime { try! LocalDateTime(day: day, hour: 9) }

    func testTheFormGivesTheSameRuleBack() throws {
        let first = start(day(2026, 1, 31)), later = day(2026, 5, 10)
        let rules = [
            RecurrenceRule(frequency: .daily, interval: 3), RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.monday, .thursday]),
            RecurrenceRule(frequency: .monthly, end: .onDay(day(2027, 1, 1)), anchorDayOfMonth: 31),
            RecurrenceRule(frequency: .monthly, interval: 2, monthlyPosition: .lastBusinessDay),
            RecurrenceRule(frequency: .quarterly, monthlyPosition: .weekday(.last, .saturday)), RecurrenceRule(frequency: .yearly, anchorDayOfMonth: 31)
        ]
        for rule in rules {
            let draft = try XCTUnwrap(ScheduleDraft(RecurrencePlan(start: first, rule: rule), from: later))
            XCTAssertEqual(draft.rule(), rule)
            XCTAssertGreaterThanOrEqual(draft.first.day, later)
            XCTAssertEqual(draft.first.hour, 9)
            XCTAssertNoThrow(try draft.rule().validateForSaving())
        }
        // The next month in which each takes place, as the engine sees it.
        func begins(_ rule: RecurrenceRule) -> LocalDay? { ScheduleDraft(RecurrencePlan(start: first, rule: rule), from: later)?.first.day }
        XCTAssertEqual(begins(rules[2]), day(2026, 5, 31))
        XCTAssertEqual(begins(rules[4]), day(2026, 7, 25))
        XCTAssertEqual(begins(rules[5]), day(2027, 1, 31))
        // Weekly keeps its weekday, although it begins again on another one.
        let weekly = ScheduleDraft(RecurrencePlan(start: first, rule: RecurrenceRule(frequency: .weekly)), from: later)
        XCTAssertEqual(weekly?.rule(), RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.saturday]))
        XCTAssertNil(ScheduleDraft(RecurrencePlan(start: first, rule: RecurrenceRule(frequency: .custom)), from: later))
        // How often counts for the whole series, so a change leaves it alone.
        var limited = ScheduleDraft(first: first)
        limited.end = .afterTimes
        XCTAssertEqual(limited.rule().occurrenceLimit, 10)
        XCTAssertNil(limited.rule(keepsLimit: true).occurrenceLimit)
    }

    func testInWords() {
        let first = day(2026, 9, 29)
        func text(_ rule: RecurrenceRule) -> String { rule.text(first: first) }
        XCTAssertEqual(text(RecurrenceRule(frequency: .daily)), "Every day")
        XCTAssertEqual(text(RecurrenceRule(frequency: .everyXDays, interval: 3)), "Every 3 days")
        XCTAssertEqual(text(RecurrenceRule(frequency: .weekly, interval: 2)), "Every 2 weeks on Tuesday")
        XCTAssertEqual(text(RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.thursday, .monday])), "Every Monday and Thursday")
        XCTAssertEqual(text(RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])), "Every weekday")
        XCTAssertEqual(text(RecurrenceRule(frequency: .monthly, monthlyPosition: ScheduleDraft.position(of: first))), "Every month on the last Tuesday")
        XCTAssertEqual(text(RecurrenceRule(frequency: .yearly)), "Every year in September on day 29")
    }
}
