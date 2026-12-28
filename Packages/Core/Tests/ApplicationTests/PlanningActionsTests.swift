import XCTest
import Domain
import RecurrenceEngine
import Application

final class PlanningActionsTests: XCTestCase {
    private let now = Moment(Date(timeIntervalSince1970: 1_800_000_000), in: .gmt)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }

    private func later(days: Double) -> Moment { Moment(now.date + days * 86_400, in: now.timeZone) }

    @discardableResult
    private func add(_ title: String, under parent: TaskItem? = nil, in project: Project? = nil) async throws -> TaskItem {
        let task = try TaskItem(title: title, projectID: project?.id, parentTaskID: parent?.id, createdAt: now.date, updatedAt: now.date)
        try await actions.create(task, at: now)
        return task
    }

    private func project(_ title: String = "P") async throws -> Project {
        let project = try Project(title: title, createdAt: now.date, updatedAt: now.date)
        try await actions.create(project, at: now)
        return project
    }

    private func block(_ task: TaskItem, project: Project? = nil) async throws -> ScheduledWorkBlock {
        let block = try ScheduledWorkBlock(
            taskID: task.id, projectID: project?.id, title: "B", startDate: now.date, endDate: now.date + 60,
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(block, at: now)
        return block
    }

    private func current<Value: Storable>(_ value: Value) async throws -> Value {
        let found = try await store.find(Value.self, value.id)
        return try XCTUnwrap(found?.value)
    }

    private func titles(_ filter: TaskFilter = TaskFilter()) async throws -> [String] {
        try await store.page(TaskItem.self, .tasks(filter), limit: 200).items.map(\.value.title)
    }

    private func trashEntries() async throws -> [TrashEntry] {
        try await store.page(TrashEntry.self, .trash).items.map(\.value)
    }

    private func assertThrows<E: Error & Equatable>(_ expected: E, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch { XCTAssertEqual(error as? E, expected, "\(error)", line: line) }
    }

    /// All records, to compare the state before an action with the state after undoing it.
    private func everything(_ ids: [RecordID]) async throws -> [Record?] {
        var records: [Record?] = []
        for id in ids { records.append(try await store.record(id)?.value) }
        return records
    }

    // MARK: Completing

    func testCompletingAsksAboutOpenSubtasksAndGuessesNothing() async throws {
        let parent = try await add("Parent"), child = try await add("Child", under: parent)
        let grandchild = try await add("Grandchild", under: child)
        let asked = try await actions.complete([parent.id], at: now)
        XCTAssertEqual(asked, .hasOpenSubtasks([child.id, grandchild.id]))
        var parentNow = try await current(parent)
        XCTAssertFalse(parentNow.isCompleted)

        guard case .completed(let entry, _) = try await actions.complete([parent.id], openSubtasks: .completeToo, at: now) else {
            return XCTFail("Not completed")
        }
        XCTAssertEqual(entry.changes.count, 3)
        let done = try await titles(TaskFilter(statuses: [.completed]))
        XCTAssertEqual(done.count, 3)
        // One undo for all of them.
        try await store.undo(entry.id, at: now.date)
        parentNow = try await current(parent)
        XCTAssertEqual(parentNow, parent)

        guard case .completed = try await actions.complete([parent.id], openSubtasks: .leaveOpen, at: now) else { return XCTFail("Not completed") }
        let open = try await titles(TaskFilter(statuses: [.todo]))
        XCTAssertEqual(Set(open), ["Child", "Grandchild"])
        let again = try await actions.complete([parent.id], openSubtasks: .leaveOpen, at: now)
        XCTAssertEqual(again, .alreadyCompleted)
    }

    func testCompletingABlockedTaskSaysWhatItWaitedFor() async throws {
        let first = try await add("First"), second = try await add("Second"), third = try await add("Third")
        try await actions.addDependency(of: second.id, on: first.id, at: now)
        try await actions.addDependency(of: third.id, on: second.id, at: now)
        guard case .completed(let entry, let waiting) = try await actions.complete([second.id], at: now) else { return XCTFail("Not completed") }
        XCTAssertEqual(waiting, [first.id])
        try await store.undo(entry.id, at: now.date)
        // Completed together, none of them was skipped over.
        guard case .completed(_, let together) = try await actions.complete([first.id, second.id], at: now) else { return XCTFail("Not completed") }
        XCTAssertEqual(together, [])
    }

    func testARepeatingTaskIsNotCompletedAsAWhole() async throws {
        let parent = try await add("Parent"), child = try await add("Child", under: parent)
        let start = LocalDateTime(now.date, in: .gmt), date = now.date
        try await actions.edit(TaskItem.self, [child.id], action: "repeat", at: now) {
            try $0.startRepeating(RecurrenceRule(frequency: .daily), start: start, at: date)
        }
        await assertThrows(DomainError.cannotCompleteRepeatingTask(taskID: child.id)) {
            _ = try await self.actions.complete([parent.id], openSubtasks: .completeToo, at: self.now)
        }
        let untouched = try await current(parent)
        XCTAssertFalse(untouched.isCompleted)

        try await actions.occurrence(.complete, of: TaskItem.self, child.id, on: now.today, at: now)
        let occurrences = try await RecurrenceEngine(calendar: .gmt).occurrences(for: current(child), within: DateInterval(start: now.date, duration: 60))
        XCTAssertEqual(occurrences.map(\.isCompleted), [true])
        await assertThrows(DomainError.occurrenceInPast(day: now.today, today: now.today.adding(days: 1))) {
            try await self.actions.occurrence(.undo, of: TaskItem.self, child.id, on: self.now.today, at: self.later(days: 1))
        }
    }

    func testACorrectionFromAnOutdatedComparisonIsRefused() async throws {
        let day = now.today
        let routine = try Routine(title: "R", recurrenceRule: .init(frequency: .daily), start: LocalDateTime(day: day, hour: 8), createdAt: now.date, updatedAt: now.date)
        try await actions.create(routine, at: now)
        let after = later(days: 3)
        let foundRead = try await store.find(Routine.self, routine.id)
        let read = try XCTUnwrap(foundRead)
        let correction = try RecurrenceEngine(calendar: .gmt).proposeCorrection(of: read.value, asOf: after.date) {
            try $0.confirmPastCompletion(on: day, completedAt: after.date, today: after.today, at: after.date)
        }
        try await actions.occurrence(.complete, of: Routine.self, routine.id, on: after.today, at: after)
        do {
            try await actions.save(correction, basedOn: read.version)
            XCTFail("Overwrote a newer change")
        } catch { guard case StoreError.changedMeanwhile = error else { return XCTFail("\(error)") } }
        let foundFresh = try await store.find(Routine.self, routine.id)
        let fresh = try XCTUnwrap(foundFresh)
        let again = try RecurrenceEngine(calendar: .gmt).proposeCorrection(of: fresh.value, asOf: after.date) {
            try $0.confirmPastCompletion(on: day, completedAt: after.date, today: after.today, at: after.date)
        }
        let saved = try await actions.save(again, basedOn: fresh.version)
        XCTAssertEqual(saved.action, "completedInPast")
    }

    // MARK: Editing several

    func testEditingSeveralIsAllOrNothingAndNamesEachReason() async throws {
        let a = try await add("A"), b = try await add("B"), c = try await add("C")
        await assertThrows(ActionError.someFailed([b.id: .emptyTitle, c.id: .emptyTitle])) {
            try await self.actions.edit(TaskItem.self, [a.id, b.id, c.id], action: "x", at: self.now) {
                $0.priority = .urgent
                if $0.title != "A" { $0.title = "" }
            }
        }
        let untouched = try await current(a)
        XCTAssertEqual(untouched.priority, .medium)
        await assertThrows(DomainError.emptyTitle) {
            try await self.actions.edit(TaskItem.self, [a.id], action: "x", at: self.now) { $0.title = "" }
        }
        let entry = try await actions.edit(TaskItem.self, [a.id, b.id], action: "priority", at: later(days: 1)) { $0.priority = .urgent }
        let changed = try await current(b)
        XCTAssertEqual(changed.priority, .urgent)
        XCTAssertEqual(changed.updatedAt, later(days: 1).date)
        XCTAssertEqual(entry.changes.count, 2)
    }

    // MARK: Blocked and ready

    func testOnlyOpenTasksOutsideTrashBlock() async throws {
        let a = try await add("A"), b = try await add("B"), c = try await add("C")
        try await actions.addDependency(of: c.id, on: a.id, at: now)
        try await actions.addDependency(of: c.id, on: b.id, at: now)
        func blockers() async throws -> Set<UUID> { try await actions.blockers(of: c.id) }
        var found = try await blockers()
        XCTAssertEqual(found, [a.id, b.id])
        let none = try await actions.blockers(of: a.id)
        XCTAssertEqual(none, [])
        _ = try await actions.complete([a.id], at: now)
        let trash = try await actions.trash([b.recordID], at: now)
        found = try await blockers()
        XCTAssertEqual(found, [])
        // Restoring blocks again.
        try await store.undo(trash.id, at: now.date)
        found = try await blockers()
        XCTAssertEqual(found, [b.id])
    }

    // MARK: Moving

    func testMovingTakesSubtasksAndWorkBlocksAlong() async throws {
        let from = try await project("From"), to = try await project("To")
        let parent = try await add("Parent", in: from), child = try await add("Child", under: parent)
        let childNow = try await current(child)
        XCTAssertEqual(childNow.projectID, from.id)
        let work = try await block(child, project: from)
        try await actions.move([parent.id], toProject: to.id, at: now)
        let moved = try await current(child), movedBlock = try await current(work)
        XCTAssertEqual([moved.projectID, moved.parentTaskID, movedBlock.projectID], [to.id, parent.id, to.id])

        // On its own it leaves its parent. Together they stay together.
        try await actions.move([parent.id, child.id], toProject: nil, at: now)
        var after = try await current(child)
        XCTAssertEqual([after.projectID, after.parentTaskID], [nil, parent.id])
        try await actions.move([child.id], toProject: to.id, at: now)
        after = try await current(child)
        XCTAssertEqual([after.projectID, after.parentTaskID], [to.id, nil])
        try await actions.move([child.id], under: parent.id, at: now)
        after = try await current(child)
        XCTAssertEqual([after.projectID, after.parentTaskID], [nil, parent.id])
        await assertThrows(DomainError.parentCycle(taskID: parent.id, parentID: child.id)) {
            try await self.actions.move([parent.id], under: child.id, at: self.now)
        }
    }

    func testOrderMatchesASimpleList() async throws {
        var random = SeededRandom(state: 3)
        var model: [TaskItem] = []
        for number in 0..<12 { model.append(try await add("\(number)")) }
        try await add("Elsewhere", under: model[0])
        for _ in 0..<150 {
            let item = model.remove(at: Int.random(in: model.indices, using: &random))
            // Mostly the same place, so that the room between two neighbors runs out.
            let index = Bool.random(using: &random) ? 1 : Int.random(in: 0...model.count, using: &random)
            model.insert(item, at: index)
            try await actions.reorder(item.id, after: index == 0 ? nil : model[index - 1].id, at: now)
            let stored = try await titles(TaskFilter(parent: .none))
            XCTAssertEqual(stored, model.map(\.title))
        }
    }

    func testAProjectTakesTheTasksOfItsAreaAlong() async throws {
        let areas = try ["A", "B", "C"].map { try Domain.Category(name: $0, colorHex: "#2563EB") }
        for area in areas { try await actions.create(area, at: now) }
        let project = try Project(title: "P", categoryID: areas[0].id)
        try await actions.create(project, at: now)
        let tasks = try [areas[0].id, areas[2].id, nil].map { try TaskItem(title: "T", categoryID: $0, projectID: project.id) }
        let outside = try TaskItem(title: "O", categoryID: areas[0].id)
        for task in tasks + [outside] { try await actions.create(task, at: now) }
        func area(_ task: TaskItem) async throws -> UUID? { try await store.find(TaskItem.self, task.id)?.value.categoryID }

        let entry = try await actions.move(project: project.id, toCategory: areas[1].id, at: now)
        var found = try await store.find(Project.self, project.id)
        XCTAssertEqual(found?.value.categoryID, areas[1].id)
        var after: [UUID?] = []
        for task in tasks + [outside] { after.append(try await area(task)) }
        XCTAssertEqual(after, [areas[1].id, areas[2].id, nil, areas[0].id])

        _ = try await store.undo(entry.id, at: now.date)
        found = try await store.find(Project.self, project.id)
        XCTAssertEqual(found?.value.categoryID, areas[0].id)
        let first = try await area(tasks[0])
        XCTAssertEqual(first, areas[0].id)
    }

    // MARK: Archive

    func testFinishedTreesAreArchivedAfterSevenDays() async throws {
        let parent = try await add("Parent"), child = try await add("Child", under: parent)
        let half = try await add("Half"), open = try await add("Open", under: half)
        let single = try await add("Single")
        _ = try await actions.complete([parent.id, half.id, single.id], openSubtasks: .leaveOpen, at: now)
        _ = try await actions.complete([child.id], at: later(days: 2))
        _ = open
        // Late in the evening of day 6 it is not yet day 7.
        let early = try await actions.archiveFinished(at: Moment(now.today.adding(days: 7).start(in: .gmt) - 1, in: .gmt))
        XCTAssertNil(early)
        let first = try await actions.archiveFinished(at: later(days: 7))
        XCTAssertEqual(first?.actor, .automation)
        var archived = try await titles(TaskFilter(place: .archive))
        XCTAssertEqual(archived, ["Single"])
        try await actions.archiveFinished(at: later(days: 9))
        archived = try await titles(TaskFilter(place: .archive))
        XCTAssertEqual(Set(archived), ["Single", "Parent", "Child"])
        let nothing = try await actions.archiveFinished(at: later(days: 100))
        XCTAssertNil(nothing)
        try await actions.unarchive([parent.id], at: now)
        archived = try await titles(TaskFilter(place: .archive))
        XCTAssertEqual(archived, ["Single"])
        try await actions.reopen([single.id], at: now)
        let reopened = try await current(single)
        XCTAssertFalse(reopened.isArchived || reopened.isCompleted)
    }

    func testNothingOpenIsArchived() async throws {
        let parent = try await add("Parent"), child = try await add("Child", under: parent)
        _ = try await actions.complete([parent.id], openSubtasks: .leaveOpen, at: now)
        await assertThrows(ActionError.notCompleted([child.id])) { try await self.actions.archive([parent.id], at: self.now) }
        _ = try await actions.complete([child.id], at: now)
        try await actions.archive([parent.id], at: now)
        let archived = try await titles(TaskFilter(place: .archive))
        XCTAssertEqual(archived.count, 2)
    }

    // MARK: Trash

    func testAProjectGoesToTrashAndComesBackAsItWas() async throws {
        let project = try await project()
        let parent = try await add("Parent", in: project), child = try await add("Child", under: parent)
        let old = try await add("Old", in: project), other = try await add("Other")
        _ = try await actions.complete([old.id], at: now)
        try await actions.archive([old.id], at: now)
        let milestone = try Milestone(projectID: project.id, title: "M", createdAt: now.date, updatedAt: now.date)
        try await actions.create(milestone, at: now)
        let work = try await block(child, project: project)
        // Deleted before, so it is not part of this deletion.
        let earlier = try await add("Earlier", in: project)
        try await actions.trash([earlier.recordID], at: now)

        let ids = [project.recordID, parent.recordID, child.recordID, old.recordID, milestone.recordID, work.recordID]
        let before = try await everything(ids)
        let entry = try await actions.trash([project.recordID], at: now)
        let left = try await titles()
        XCTAssertEqual(left, [other.title])
        var entries = try await trashEntries()
        let deletion = try XCTUnwrap(entries.first { $0.roots == [project.recordID] })
        XCTAssertEqual(deletion.members, Set(ids))

        try await store.undo(entry.id, at: now.date)
        let undone = try await everything(ids)
        XCTAssertEqual(undone, before)

        try await actions.trash([project.recordID], at: now)
        entries = try await trashEntries()
        let second = try XCTUnwrap(entries.first { $0.roots == [project.recordID] })
        guard case .restored = try await actions.restore(second.id, at: now) else { return XCTFail("Not restored") }
        let restored = try await everything(ids)
        XCTAssertEqual(restored, before)  // Same moment, so even `updatedAt` is equal.
        entries = try await trashEntries()
        XCTAssertEqual(entries.map(\.roots), [[earlier.recordID]])
    }

    func testRestoringAsksWhenTheProjectIsInTrashToo() async throws {
        let project = try await project()
        let task = try await add("Task", in: project), sibling = try await add("Sibling", in: project)
        try await actions.trash([task.recordID], at: now)
        let taskEntry = try await trashEntries()[0]
        let deletion = try await actions.trash([project.recordID], at: later(days: 1))
        let asked = try await actions.restore(taskEntry.id, at: now)
        XCTAssertEqual(asked, .needsPlace([project.recordID]))

        guard case .restored(let alone) = try await actions.restore(taskEntry.id, place: .inbox, at: now) else { return XCTFail("Not restored") }
        let inInbox = try await current(task)
        XCTAssertNil(inInbox.projectID)
        try await store.undo(alone.id, at: now.date)

        guard case .restored = try await actions.restore(taskEntry.id, place: .withContainers, at: now) else { return XCTFail("Not restored") }
        let inProject = try await current(task), other = try await current(sibling), projectNow = try await current(project)
        XCTAssertEqual(inProject.projectID, project.id)
        XCTAssertNil(other.deletedAt)
        XCTAssertNil(projectNow.deletedAt)
        let entries = try await trashEntries()
        XCTAssertEqual(entries, [])
        _ = deletion
    }

    func testAMilestoneNeedsItsProject() async throws {
        let project = try await project()
        let milestone = try Milestone(projectID: project.id, title: "M", createdAt: now.date, updatedAt: now.date)
        try await actions.create(milestone, at: now)
        try await actions.trash([milestone.recordID], at: now)
        let entry = try await trashEntries()[0]
        try await actions.trash([project.recordID], at: later(days: 1))
        let result = try await actions.restore(entry.id, place: .inbox, at: now)
        XCTAssertEqual(result, .needsPlace([project.recordID]))
        guard case .restored = try await actions.restore(entry.id, place: .withContainers, at: now) else { return XCTFail("Not restored") }
        let back = try await current(milestone)
        XCTAssertNil(back.deletedAt)
    }

    func testTrashIsRemovedAfterItsTimeAndNeverEarlier() async throws {
        let project = try await project()
        let task = try await add("Secret", in: project), waiting = try await add("Waiting"), kept = try await add("Kept", in: project)
        try await actions.addDependency(of: waiting.id, on: task.id, at: now)
        let session = try await actions.startFocus(on: task.id, at: now)
        try await actions.trash([task.recordID], at: now)
        try await actions.trash([kept.recordID], keepDays: nil, at: now)
        let early = try await actions.removeExpiredTrash(at: Moment(later(days: 30).date - 1, in: .gmt))
        XCTAssertNil(early)
        let removed = try await actions.removeExpiredTrash(at: later(days: 30))
        XCTAssertEqual(removed?.actor, .automation)
        let gone = try await store.find(TaskItem.self, task.id)
        XCTAssertNil(gone)
        let links = try await store.page(TaskDependency.self, .dependencies(taskID: waiting.id))
        XCTAssertEqual(links.items, [])
        let focus = try await store.record(session.changes[0].id)
        XCTAssertEqual(focus?.value.references, [])
        let entries = try await trashEntries()
        XCTAssertEqual(entries.map(\.members), [[kept.recordID]])
        let history = try await store.history(of: nil, before: nil, limit: 200)
        XCTAssertFalse("\(history)".contains("Secret"))

        // The project goes for good before its task, which was to be kept forever.
        try await actions.trash([project.recordID], at: now)
        try await actions.removeExpiredTrash(at: later(days: 30))
        let orphan = try await current(kept)
        XCTAssertNil(orphan.projectID)
        guard case .restored = try await actions.restore(entries[0].id, at: now) else { return XCTFail("Not restored") }
    }

    func testAMilestoneGoesForGoodWithItsProject() async throws {
        let project = try await project()
        let milestone = try Milestone(projectID: project.id, title: "Secret", createdAt: now.date, updatedAt: now.date)
        try await actions.create(milestone, at: now)
        try await actions.trash([milestone.recordID], keepDays: nil, at: now)
        try await actions.trash([project.recordID], at: now)
        try await actions.removeExpiredTrash(at: later(days: 30))
        let gone = try await store.record(milestone.recordID)
        XCTAssertNil(gone)
        let entries = try await trashEntries()
        XCTAssertEqual(entries, [])
        let history = try await store.history(of: nil, before: nil, limit: 200)
        XCTAssertFalse("\(history)".contains("Secret"))
    }

    func testChangingTheTimeNeverDeletesEarlier() async throws {
        let task = try await add("A")
        try await actions.trash([task.recordID], keepDays: 30, at: now)
        let shorter = try await actions.keepTrash(forDays: 7, at: now)
        XCTAssertNil(shorter)
        try await actions.keepTrash(forDays: 60, at: now)
        var entry = try await trashEntries()[0]
        XCTAssertEqual(entry.keepUntil, later(days: 60).date)
        try await actions.keepTrash(forDays: nil, at: now)
        entry = try await trashEntries()[0]
        XCTAssertNil(entry.keepUntil)
    }

    func testACategoryInTrashLeavesItsTasksAlone() async throws {
        let category = try Category(name: "Own", colorHex: "#3B82F6", iconName: "star", createdAt: now.date, updatedAt: now.date)
        try await actions.create(category, at: now)
        let task = try TaskItem(title: "A", categoryID: category.id, createdAt: now.date, updatedAt: now.date)
        try await actions.create(task, at: now)
        try await actions.trash([category.recordID], at: now)
        var after = try await current(task)
        XCTAssertEqual(after.categoryID, category.id)
        XCTAssertNil(after.deletedAt)
        try await actions.removeExpiredTrash(at: later(days: 30))
        after = try await current(task)
        XCTAssertNil(after.categoryID)
        let hours = try WorkingHoursRule(weekday: .monday, startMinutes: 0, endMinutes: 60)
        try await actions.create(hours, at: now)
        await assertThrows(ActionError.cannotTrash(hours.recordID)) { try await self.actions.trash([hours.recordID], at: self.now) }
    }

    // MARK: Focus

    func testFocusCountsOnlyTheTimeItRuns() async throws {
        func at(_ minutes: Double) -> Moment { Moment(now.date + minutes * 60, in: .gmt) }
        let task = try await add("A")
        try await actions.startFocus(on: task.id, at: now)
        let foundSession = try await actions.activeFocus()
        let session = try XCTUnwrap(foundSession?.value)
        await assertThrows(ActionError.focusAlreadyActive(session.id)) { try await self.actions.startFocus(on: nil, at: self.now) }
        XCTAssertEqual(session.endsAt, at(25).date)
        try await actions.focus(.pause, session.id, at: at(10))
        var focus = try await current(session)
        XCTAssertNil(focus.endsAt)
        XCTAssertEqual(focus.remaining(at: at(100).date), 15 * 60)
        await assertThrows(DomainError.focusNotRunning(id: session.id)) { try await self.actions.focus(.pause, session.id, at: at(11)) }
        try await actions.focus(.resume, session.id, at: at(30))
        await assertThrows(DomainError.focusNotPaused(id: session.id)) { try await self.actions.focus(.resume, session.id, at: at(31)) }
        try await actions.focus(.extend(300), session.id, at: at(31))
        focus = try await current(session)
        XCTAssertEqual(focus.endsAt, at(50).date)
        XCTAssertEqual(try JSONDecoder().decode(FocusSession.self, from: JSONEncoder().encode(focus)), focus)
        try await actions.focus(.finish, session.id, at: at(55))
        focus = try await current(session)
        XCTAssertEqual(focus.focused(at: at(999).date), 35 * 60)
        XCTAssertEqual(focus.remaining(at: at(999).date), 0)
        let active = try await actions.activeFocus()
        XCTAssertNil(active)
        await assertThrows(DomainError.focusFinished(id: session.id)) { try await self.actions.focus(.extend(60), session.id, at: at(56)) }
        XCTAssertThrowsError(try FocusSession(plannedDuration: 0, startingAt: now.date))
        // Clocks can be set back.
        var other = try FocusSession(plannedDuration: 60, startingAt: now.date)
        XCTAssertThrowsError(try other.pause(at: now.date - 1))
    }

    // MARK: Everything can be undone

    func testRandomActionsUndoToTheStart() async throws {
        var random = SeededRandom(state: 11)
        let p = try await project()
        var tasks: [TaskItem] = []
        for number in 0..<8 {
            let parent = Bool.random(using: &random) ? tasks.randomElement(using: &random) : nil
            tasks.append(try await add("\(number)", under: parent, in: parent == nil ? p : nil))
        }
        let ids = tasks.map(\.recordID) + [p.recordID]
        for _ in 0..<40 {
            let before = try await everything(ids)
            var entries: [UUID] = []
            for step in 0..<8 {
                let id = tasks.randomElement(using: &random)!.id, other = tasks.randomElement(using: &random)!.id
                let moment = later(days: Double(step))
                var entry: HistoryEntry?
                // Refused actions are fine: they must leave nothing behind.
                switch Int.random(in: 0..<8, using: &random) {
                case 0: if case .completed(let done, _)? = try? await actions.complete([id], openSubtasks: .completeToo, at: moment) { entry = done }
                case 1: entry = try? await actions.reopen([id], at: moment)
                case 2: entry = try? await actions.archive([id], at: moment)
                case 3: entry = try? await actions.move([id], under: other, at: moment)
                case 4: entry = try? await actions.move([id], toProject: Bool.random(using: &random) ? p.id : nil, at: moment)
                case 5: entry = try? await actions.trash([RecordID(.task, id)], at: moment)
                case 6: entry = try? await actions.reorder(id, after: nil, at: moment)
                default:
                    if let first = try await trashEntries().first,
                       case .restored(let done)? = try? await actions.restore(first.id, place: .withContainers, at: moment) { entry = done }
                }
                if let entry { entries.append(entry.id) }
            }
            XCTAssertFalse(entries.isEmpty)
            for id in entries.reversed() { try await store.undo(id, at: now.date) }
            let after = try await everything(ids)
            XCTAssertEqual(after, before)
        }
    }

    // MARK: Moving a booked time

    func testMovingABookingGoesToThatDayFromAnyDay() async throws {
        let task = try await add("A")
        let booked = try await block(task)
        let today = LocalDay(containing: now.date, in: .gmt)
        for days in [6, 1, -2] {
            try await actions.moveBlock(booked.id, to: today.adding(days: days), at: now)
            let moved = try await current(booked)
            XCTAssertEqual(moved.startDate, booked.startDate + Double(days) * 86_400)
            XCTAssertEqual(moved.endDate, booked.endDate + Double(days) * 86_400)
        }
        let after = try await current(task)
        XCTAssertNil(after.plannedDay)
    }

    func testMovingABookingTakesTheDayItsTaskWasPlannedFor() async throws {
        let today = LocalDay(containing: now.date, in: .gmt)
        for (planned, expected) in [(today, today.adding(days: 1)), (today.adding(days: 5), today.adding(days: 5))] {
            let task = try await add("A")
            try await actions.edit(TaskItem.self, [task.id], action: "plan", at: now) { $0.plannedDay = planned }
            let booked = try await block(task)
            try await actions.moveBlock(booked.id, to: today.adding(days: 1), at: now)
            let after = try await current(task)
            XCTAssertEqual(after.plannedDay, expected)
        }
    }

    func testMovingAnAllDayBookingAcrossAClockChangeStaysAllDay() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let first = try LocalDay(year: 2027, month: 3, day: 13), target = first.adding(days: 1)
        let booked = try ScheduledWorkBlock(
            title: "Trip", startDate: first.start(in: zone), endDate: first.adding(days: 1).start(in: zone),
            createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(booked, at: now)
        try await actions.moveBlock(booked.id, to: target, at: Moment(now.date, in: zone))
        let moved = try await current(booked)
        XCTAssertEqual(moved.startDate, target.start(in: zone))
        XCTAssertEqual(moved.endDate, target.adding(days: 1).start(in: zone))
    }
}

private extension Calendar {
    static var gmt: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
}
