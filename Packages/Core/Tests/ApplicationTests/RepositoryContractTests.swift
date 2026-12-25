import XCTest
import Domain
import SchedulingEngine
import Application
import InMemoryStore

/// What every `PlanningRepository` must do. A database runs the same tests by overriding `makeStore`.
class RepositoryContractTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func makeStore() async throws -> any PlanningRepository { InMemoryStore() }

    // MARK: Helpers

    func task(_ title: String, parent: UUID? = nil, order: Int = 0) throws -> TaskItem {
        try TaskItem(title: title, parentTaskID: parent, sortOrder: order, createdAt: now, updatedAt: now)
    }

    @discardableResult
    func save(_ values: any Storable..., in store: any PlanningRepository) async throws -> HistoryEntry {
        try await store.apply(ChangeSet(action: "test", edits: values.map { Edit.create($0) }, at: now))
    }

    func get<Value: Storable>(_ value: Value, in store: any PlanningRepository) async throws -> Versioned<Value> {
        let found = try await store.find(Value.self, value.id)
        return try XCTUnwrap(found)
    }

    func change(_ edits: Edit..., action: String = "test") -> ChangeSet { ChangeSet(action: action, edits: edits, at: now) }

    func assertThrows<E: Error & Equatable>(
        _ expected: E, line: UInt = #line, _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, "\(error)", line: line)
        }
    }

    /// Everything that a failed change could leave behind.
    func snapshot(_ store: any PlanningRepository) async throws -> [Versioned<TaskItem>] {
        try await store.page(TaskItem.self, .tasks(TaskFilter()), limit: 200).items
    }

    // MARK: Writing

    func testEveryKindIsStoredAndFoundAgain() async throws {
        let store = try await makeStore()
        let category = try Category(name: "Own", colorHex: "#3B82F6", iconName: "star", createdAt: now, updatedAt: now)
        let project = try Project(title: "P", categoryID: category.id, createdAt: now, updatedAt: now)
        let milestone = try Milestone(projectID: project.id, title: "M", createdAt: now, updatedAt: now)
        let first = try TaskItem(title: "A", categoryID: category.id, projectID: project.id, createdAt: now, updatedAt: now)
        let second = try task("B")
        let dependency = try TaskDependency(taskID: second.id, dependsOnTaskID: first.id, createdAt: now)
        let routine = try Routine(
            title: "R", categoryID: category.id, recurrenceRule: .init(frequency: .daily),
            start: LocalDateTime(day: LocalDay(year: 2026, month: 1, day: 1), hour: 8), createdAt: now, updatedAt: now
        )
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        let event = try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "E", timing: .allDay(first: day, last: day)
        )
        let block = try ScheduledWorkBlock(
            taskID: first.id, projectID: project.id, title: "W", startDate: now, endDate: now + 3600,
            linkedCalendarEventID: event.id, createdAt: now, updatedAt: now
        )
        let hours = try WorkingHoursRule(weekday: .monday, startMinutes: 540, endMinutes: 1080)
        let reminder = try Reminder(targetType: .routine, targetID: routine.id, triggerDate: now, createdAt: now, updatedAt: now)
        let session = try FocusSession(taskID: first.id, plannedDuration: 1500, startingAt: now)
        // Each comes before what it refers to: the order within a change set does not matter.
        let all: [any Storable] = [
            session, reminder, hours, block, event, routine, dependency, second, first, milestone, project, category
        ]
        try await store.apply(ChangeSet(action: "test", edits: all.map { Edit.create($0) }, at: now))
        for value in all {
            let found = try await store.record(value.recordID)
            XCTAssertEqual(found?.value, value.record)
        }
        // Trash entries only come from deleting something.
        XCTAssertEqual(Set(all.map(\.recordID.kind)).union([.trashEntry]), Set(Record.Kind.allCases))
    }

    func testAFailedChangeSetLeavesNothingBehind() async throws {
        let store = try await makeStore()
        let kept = try task("Kept")
        try await save(kept, in: store)
        let before = try await snapshot(store)

        var renamed = try await get(kept, in: store)
        renamed.value.title = "Renamed"
        let new = try task("New")
        var invalid = try task("Invalid")
        invalid.title = " "
        let missing = UUID()
        let orphan = try TaskItem(title: "Orphan", projectID: missing, createdAt: now, updatedAt: now)
        let failing: [(Edit, StoreError?)] = [
            (.create(invalid), nil),
            (.create(orphan), .missingReference(from: orphan.recordID, to: RecordID(.project, missing))),
            (.create(kept), .repeatedRecord(kept.recordID))
        ]
        for (edit, expected) in failing {
            let set = change(.update(renamed), .create(new), edit)
            if let expected {
                await assertThrows(expected) { try await store.apply(set) }
            } else {
                await assertThrows(DomainError.emptyTitle) { try await store.apply(set) }
            }
            let after = try await snapshot(store)
            XCTAssertEqual(after, before)
            let entries = try await store.history(of: nil, before: nil, limit: 10)
            XCTAssertEqual(entries.count, 1)
            await assertThrows(StoreError.unknownHistoryEntry(set.id)) { _ = try await store.undoState(of: set.id) }
        }
    }

    func testAStaleEditIsRefusedWithBothVersions() async throws {
        let store = try await makeStore()
        let item = try task("A")
        try await save(item, in: store)
        let old = try await get(item, in: store)
        var newer = old
        newer.value.title = "B"
        try await store.apply(change(.update(newer)))
        let current = try await get(item, in: store)
        XCTAssertGreaterThan(current.version, old.version)

        let stale = StoreError.changedMeanwhile(item.recordID, basedOn: old.version, current: current.version)
        await assertThrows(stale) { try await store.apply(self.change(.update(old))) }
        await assertThrows(stale) { try await store.apply(self.change(.remove(old))) }
        await assertThrows(StoreError.changedMeanwhile(item.recordID, basedOn: nil, current: current.version)) {
            try await store.apply(self.change(.create(item)))
        }
        let unchanged = try await get(item, in: store)
        XCTAssertEqual(unchanged, current)

        // Removed and created again: the old version must not fit the new record.
        try await store.apply(change(.remove(current)))
        await assertThrows(StoreError.changedMeanwhile(item.recordID, basedOn: current.version, current: nil)) {
            try await store.apply(self.change(.remove(current)))
        }
        try await store.apply(change(.create(item)))
        let again = try await get(item, in: store)
        XCTAssertGreaterThan(again.version, current.version)
    }

    func testAChangeSetIsAppliedOnlyOnceAndNeverEmpty() async throws {
        let store = try await makeStore()
        let set = change(.create(try task("A")))
        try await store.apply(set)
        await assertThrows(StoreError.alreadyApplied(set.id)) { try await store.apply(set) }
        await assertThrows(StoreError.emptyChangeSet) { try await store.apply(self.change()) }
        // Also after its history was removed.
        try await store.removeHistory(before: now + 1)
        await assertThrows(StoreError.alreadyApplied(set.id)) { try await store.apply(set) }
    }

    func testNothingInUseCanBeRemoved() async throws {
        let store = try await makeStore()
        let parent = try task("Parent"), child = try task("Child", parent: parent.id)
        try await save(parent, child, in: store)
        let storedParent = try await get(parent, in: store), storedChild = try await get(child, in: store)
        await assertThrows(StoreError.missingReference(from: child.recordID, to: parent.recordID)) {
            try await store.apply(self.change(.remove(storedParent)))
        }
        try await store.apply(change(.remove(storedParent), .remove(storedChild)))
        let rest = try await snapshot(store)
        XCTAssertEqual(rest, [])
    }

    func testOneRuleForEachWeekday() async throws {
        let store = try await makeStore()
        let rule = try WorkingHoursRule(weekday: .monday, startMinutes: 540, endMinutes: 1020)
        try await save(rule, in: store)
        await assertThrows(StoreError.duplicateWorkingHours(.monday)) {
            try await self.save(WorkingHoursRule(weekday: .monday, startMinutes: 0, endMinutes: 60), in: store)
        }
        var longer = try await get(rule, in: store)
        longer.value.endMinutes = 1080
        try await store.apply(change(.update(longer)))
    }

    // MARK: Hierarchy and dependencies

    func testCirclesAreRefusedAlsoThroughTrash() async throws {
        let store = try await makeStore()
        let a = try task("A"), b = try task("B", parent: a.id), c = try task("C", parent: b.id)
        try await save(a, b, c, in: store)
        var top = try await get(a, in: store)
        top.value.parentTaskID = c.id
        let circle = change(.update(top))
        await assertThrows(DomainError.parentCycle(taskID: a.id, parentID: c.id)) { try await store.apply(circle) }

        await assertThrows(DomainError.dependencyWithinHierarchy(taskID: c.id, dependsOnTaskID: a.id)) {
            try await self.save(TaskDependency(taskID: c.id, dependsOnTaskID: a.id), in: store)
        }
        // x waits for y, which is in Trash. y waiting for x would be a circle once y is restored.
        let x = try task("X"), y = try task("Y")
        try await save(x, y, try TaskDependency(taskID: x.id, dependsOnTaskID: y.id), in: store)
        var trashed = try await get(y, in: store)
        trashed.value.deletedAt = now
        try await store.apply(change(.update(trashed)))
        await assertThrows(DomainError.dependencyCycle(from: y.id, to: x.id)) {
            try await self.save(TaskDependency(taskID: y.id, dependsOnTaskID: x.id), in: store)
        }
    }

    /// Two devices or two actions at once: each change alone is valid, both together are a circle.
    func testTwoWritersCannotCreateACircleTogether() async throws {
        for _ in 0..<50 {
            let store = try await makeStore()
            let a = try task("A"), b = try task("B")
            try await save(a, b, in: store)
            let edges = [
                try TaskDependency(taskID: a.id, dependsOnTaskID: b.id), try TaskDependency(taskID: b.id, dependsOnTaskID: a.id)
            ]
            let sets = edges.map { change(.create($0)) }
            let accepted = await withTaskGroup(of: Bool.self) { group in
                for set in sets { group.addTask { (try? await store.apply(set)) != nil } }
                return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
            XCTAssertEqual(accepted, 1)
            let kept = try await store.page(TaskDependency.self, .dependencies(taskID: a.id))
            let every = try await store.page(TaskDependency.self, .allDependencies)
            XCTAssertEqual(Set(every.items.map(\.value.id)).isSuperset(of: kept.items.map(\.value.id)), true)
            XCTAssertEqual(kept.items.count, 1)
        }
    }

    // MARK: Trash

    func testNothingStaysOutsideTrashWithoutWhatItBelongsTo() async throws {
        let store = try await makeStore()
        let project = try Project(title: "P", createdAt: now, updatedAt: now)
        let task = try TaskItem(title: "A", projectID: project.id, createdAt: now, updatedAt: now)
        try await save(project, task, in: store)
        var trashedProject = try await get(project, in: store), trashedTask = try await get(task, in: store)
        trashedProject.value.deletedAt = now
        trashedTask.value.deletedAt = now
        let alone = change(.update(trashedProject))
        await assertThrows(StoreError.belongsToTrash(from: task.recordID, to: project.recordID)) { try await store.apply(alone) }
        try await store.apply(change(.update(trashedProject), .update(trashedTask)))
        await assertThrows(StoreError.belongsToTrash(from: task.recordID, to: project.recordID)) {
            var back = try await self.get(task, in: store)
            back.value.deletedAt = nil
            try await store.apply(self.change(.update(back)))
        }
    }

    func testOnlyOneFocusSessionIsActive() async throws {
        let store = try await makeStore()
        let first = try FocusSession(plannedDuration: 60, startingAt: now), second = try FocusSession(plannedDuration: 60, startingAt: now)
        try await save(first, in: store)
        await assertThrows(StoreError.secondActiveFocusSession(first.id)) { try await self.save(second, in: store) }
        var stored = try await get(first, in: store)
        try stored.value.finish(at: now)
        try await store.apply(change(.update(stored), .create(second)))
    }

    // MARK: Undo and history

    func testUndoReturnsTheExactEarlierState() async throws {
        let store = try await makeStore()
        let a = try task("A"), b = try task("B")
        try await save(a, b, in: store)
        let stored = try await get(a, in: store), other = try await get(b, in: store)
        var changed = stored
        changed.value.title = "Changed"
        changed.value.updatedAt = now + 60
        let new = try task("New")
        let entry = try await store.apply(change(.update(changed), .remove(other), .create(new), action: "mixed"))
        XCTAssertEqual(entry.changes.map(\.id), [a.recordID, b.recordID, new.recordID])
        XCTAssertEqual(entry.changes.map(\.before), [.task(a), .task(b), nil])
        XCTAssertEqual(entry.changes.map(\.after), [.task(changed.value), nil, .task(new)])

        let undone = try await store.undo(entry.id, at: now + 120)
        XCTAssertEqual(undone.undoes, entry.id)
        let restored = try await get(a, in: store), restoredOther = try await get(b, in: store)
        XCTAssertEqual(restored.value, a)
        XCTAssertEqual(restoredOther.value, b)
        let gone = try await store.find(TaskItem.self, new.id)
        XCTAssertNil(gone)

        // Undoing twice is refused. Undoing the undo does the change again.
        let state = try await store.undoState(of: entry.id)
        XCTAssertEqual(state, .changedSince)
        await assertThrows(StoreError.cannotUndo(entry.id, .changedSince)) { try await store.undo(entry.id, at: self.now) }
        try await store.undo(undone.id, at: now + 180)
        let redone = try await get(a, in: store)
        XCTAssertEqual(redone.value, changed.value)
        let history = try await store.history(of: nil, before: nil, limit: 50)
        XCTAssertEqual(history.count, 4)
        XCTAssertEqual(history.map(\.version), history.map(\.version).sorted(by: >))
    }

    func testStepsAreUndoneAndRedoneOneByOne() async throws {
        let store = try await makeStore()
        let a = try task("0")
        var entries = [try await save(a, in: store)]
        for number in 1...3 {
            var item = try await get(a, in: store)
            item.value.title = "\(number)"
            entries.append(try await store.apply(change(.update(item))))
        }
        func title() async throws -> String? { try await store.find(TaskItem.self, a.id)?.value.title }
        var undone: [HistoryEntry] = []
        for (entry, expected) in zip(entries.reversed(), ["2", "1", "0", nil]) {
            undone.append(try await store.undo(entry.id, at: now))
            let found = try await title()
            XCTAssertEqual(found, expected)
        }
        for (entry, expected) in zip(undone.reversed(), ["0", "1", "2", "3"]) {
            try await store.undo(entry.id, at: now)
            let found = try await title()
            XCTAssertEqual(found, expected)
        }
        // Out of order, a step in the middle is refused.
        await assertThrows(StoreError.cannotUndo(entries[1].id, .changedSince)) { try await store.undo(entries[1].id, at: self.now) }
        // After undoing, a new change cuts off what was undone.
        let back = try await store.undo(entries[3].id, at: now)
        var item = try await get(a, in: store)
        item.value.title = "new"
        try await store.apply(change(.update(item)))
        await assertThrows(StoreError.cannotUndo(back.id, .changedSince)) { try await store.undo(back.id, at: self.now) }
    }

    func testUndoIsRefusedOnceAnythingInItChanged() async throws {
        let store = try await makeStore()
        let a = try task("A"), b = try task("B")
        let entry = try await save(a, b, in: store)
        var later = try await get(b, in: store)
        later.value.title = "Later"
        let second = try await store.apply(change(.update(later)))
        await assertThrows(StoreError.cannotUndo(entry.id, .changedSince)) { try await store.undo(entry.id, at: self.now) }
        let untouched = try await store.find(TaskItem.self, a.id)
        XCTAssertNotNil(untouched)
        let state = try await store.undoState(of: second.id)
        XCTAssertEqual(state, .available)
    }

    func testHistoryOfOneRecordInPages() async throws {
        let store = try await makeStore()
        let a = try task("0")
        try await save(a, in: store)
        try await save(try task("Other"), in: store)
        for number in 1...4 {
            var current = try await get(a, in: store)
            current.value.title = "\(number)"
            try await store.apply(change(.update(current)))
        }
        let first = try await store.history(of: a.recordID, before: nil, limit: 3)
        let rest = try await store.history(of: a.recordID, before: first.last?.version, limit: 3)
        let titles = (first + rest).map { entry -> String? in
            guard case .task(let task)? = entry.changes[0].after else { return nil }
            return task.title
        }
        XCTAssertEqual(titles, ["4", "3", "2", "1", "0"])
    }

    func testRemovingOldHistoryKeepsRecordsAndNewerEntries() async throws {
        let store = try await makeStore()
        let a = try task("A")
        let old = try await save(a, in: store)
        let new = try await store.apply(ChangeSet(action: "new", edits: [.create(try task("B"))], at: now + 100))
        try await store.removeHistory(before: now + 100)
        let left = try await store.history(of: nil, before: nil, limit: 10)
        XCTAssertEqual(left.map(\.id), [new.id])
        await assertThrows(StoreError.unknownHistoryEntry(old.id)) { try await store.undo(old.id, at: self.now) }
        let tasks = try await snapshot(store)
        XCTAssertEqual(tasks.count, 2)
    }

    func testPermanentDeletionErasesTheValuesEverywhere() async throws {
        let store = try await makeStore()
        let secret = try task("Secret"), other = try task("Other")
        let created = try await store.apply(ChangeSet(
            action: "created", summary: "Secret and Other", edits: [.create(secret), .create(other)], at: now
        ))
        await assertThrows(StoreError.notInTrash(secret.recordID)) {
            try await store.deletePermanently([secret.recordID], by: .user, at: self.now)
        }
        var trashed = try await get(secret, in: store)
        let proposal = Proposal(action: "x", edits: [.update(trashed)], reason: "Secret", origin: .automation, createdAt: now)
        try await store.propose(proposal)
        trashed.value.deletedAt = now
        try await store.apply(change(.update(trashed)))
        let deletion = try await store.deletePermanently([secret.recordID], by: .automation, at: now + 1)
        XCTAssertEqual(deletion.actor, .automation)

        let found = try await store.find(TaskItem.self, secret.id)
        XCTAssertNil(found)
        let history = try await store.history(of: nil, before: nil, limit: 10)
        XCTAssertEqual(history.count, 3)
        XCTAssertFalse("\(history)".contains("Secret"))
        XCTAssertTrue("\(history)".contains("Other"))
        let kept = try await store.proposal(proposal.id)
        XCTAssertNil(kept)
        for id in [deletion.id, created.id] {
            await assertThrows(StoreError.cannotUndo(id, .erased)) { try await store.undo(id, at: self.now) }
        }
    }

    func testACorrectionIsSavedWithItsEntry() async throws {
        let store = try await makeStore()
        let day = try LocalDay(year: 2027, month: 1, day: 4)
        let routine = try Routine(
            title: "R", recurrenceRule: .init(frequency: .daily), start: LocalDateTime(day: day, hour: 8),
            createdAt: now, updatedAt: now
        )
        try await save(routine, in: store)
        var stored = try await get(routine, in: store)
        let entry = try stored.value.confirmPastSkip(on: day, today: day.adding(days: 3), at: now)
        let saved = try await store.apply(ChangeSet(entry, edits: [.update(stored)]))
        XCTAssertEqual(saved.action, entry.action)
        XCTAssertEqual(saved.summary, entry.summary)
    }

    // MARK: Proposals

    func testAProposalChangesNothingUntilItIsApproved() async throws {
        let store = try await makeStore()
        let a = try task("A"), b = try task("B")
        let proposal = Proposal(
            action: "plan", edits: [.create(a), .create(b)], reason: "Because", origin: .aiApproved, createdAt: now,
            expiresAt: now + 100
        )
        try await store.propose(proposal)
        await assertThrows(StoreError.alreadyApplied(proposal.id)) { try await store.propose(proposal) }
        var tasks = try await snapshot(store)
        XCTAssertEqual(tasks, [])
        var waiting = try await store.waitingProposals(at: now, limit: 10)
        XCTAssertEqual(waiting, [proposal])
        waiting = try await store.waitingProposals(at: now + 100, limit: 10)
        XCTAssertEqual(waiting, [])
        await assertThrows(StoreError.proposalExpired(proposal.id)) { try await store.approve(proposal.id, at: self.now + 100) }
        await assertThrows(StoreError.emptyChangeSet) { try await store.approve(proposal.id, only: [], at: self.now) }
        let stranger = RecordID(.task, UUID())
        await assertThrows(StoreError.notInProposal(stranger)) { try await store.approve(proposal.id, only: [stranger], at: self.now) }

        let entry = try await store.approve(proposal.id, only: [b.recordID], at: now + 50)
        XCTAssertEqual(entry.actor, .aiApproved)
        XCTAssertEqual(entry.summary, "Because")
        tasks = try await snapshot(store)
        XCTAssertEqual(tasks.map(\.value), [b])
        let decided = try await store.proposal(proposal.id)
        XCTAssertEqual(decided?.state, .approved(historyEntry: entry.id))
        await assertThrows(StoreError.proposalAlreadyDecided(proposal.id)) { try await store.approve(proposal.id, at: self.now) }
        await assertThrows(StoreError.proposalAlreadyDecided(proposal.id)) { try await store.decline(proposal.id) }
        try await store.undo(entry.id, at: now + 60)
        tasks = try await snapshot(store)
        XCTAssertEqual(tasks, [])
    }

    func testAnOutdatedOrDeclinedProposalCannotBeApproved() async throws {
        let store = try await makeStore()
        let a = try task("A")
        try await save(a, in: store)
        var stored = try await get(a, in: store)
        let outdated = Proposal(action: "x", edits: [.update(stored)], reason: "", origin: .automation, createdAt: now)
        try await store.propose(outdated)
        stored.value.title = "Mine"
        try await store.apply(change(.update(stored)))
        do {
            try await store.approve(outdated.id, at: now)
            XCTFail("Overwrote a newer change")
        } catch { guard case StoreError.changedMeanwhile = error else { return XCTFail("\(error)") } }
        // Still waiting, so that it can be declined.
        try await store.decline(outdated.id)
        await assertThrows(StoreError.proposalAlreadyDecided(outdated.id)) { try await store.approve(outdated.id, at: self.now) }
        let kept = try await get(a, in: store)
        XCTAssertEqual(kept.value.title, "Mine")
    }

    // MARK: Lists

    func testPagesNeitherSkipNorRepeatWhileThingsChange() async throws {
        let store = try await makeStore()
        // Many share a position, so the order must be settled by more than that.
        let tasks = try (0..<30).map { try task("\($0)", order: $0 / 10) }
        try await store.apply(ChangeSet(action: "test", edits: tasks.map { .create($0) }, at: now))
        var seen: [UUID] = []
        var cursor: PageCursor?
        var round = 0
        repeat {
            let page = try await store.page(TaskItem.self, .tasks(TaskFilter()), after: cursor, limit: 7)
            XCTAssertLessThanOrEqual(page.items.count, 7)
            seen += page.items.map(\.value.id)
            cursor = page.next
            // Remove one already seen and add one before everything seen.
            let first = try await store.find(TaskItem.self, seen[round])
            try await store.apply(change(.remove(try XCTUnwrap(first)), .create(try task("new", order: -1))))
            round += 1
        } while cursor != nil
        let expected = tasks.sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }.map(\.id)
        XCTAssertEqual(seen, expected)
    }

    func testNoListReturnsEverything() async throws {
        let store = try await makeStore()
        let tasks = try (0..<250).map { try task("\($0)") }
        try await store.apply(ChangeSet(action: "test", edits: tasks.map { .create($0) }, at: now))
        let page = try await store.page(TaskItem.self, .tasks(TaskFilter()), limit: .max)
        XCTAssertEqual(page.items.count, 200)
        XCTAssertNotNil(page.next)
        let rest = try await store.page(TaskItem.self, .tasks(TaskFilter()), after: page.next, limit: 200)
        XCTAssertEqual(rest.items.count, 50)
        XCTAssertNil(rest.next)
    }

    func testListsContainWhatTheySay() async throws {
        let store = try await makeStore()
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        let project = try Project(title: "P", createdAt: now, updatedAt: now)
        let planned = try TaskItem(title: "planned", projectID: project.id, plannedDay: day, createdAt: now, updatedAt: now)
        var archived = try task("archived"), trashed = try task("trashed")
        archived.archive(at: now)
        trashed.archive(at: now)
        trashed.deletedAt = now
        let child = try task("child", parent: planned.id)
        try await save(project, planned, archived, trashed, child, in: store)
        func titles(_ filter: TaskFilter) async throws -> Set<String> {
            Set(try await store.page(TaskItem.self, .tasks(filter)).items.map(\.value.title))
        }
        let checks: [(TaskFilter, Set<String>)] = [
            (TaskFilter(), ["planned", "child"]),
            (TaskFilter(place: .archive), ["archived"]),
            (TaskFilter(place: .trash), ["trashed"]),
            (TaskFilter(project: .to(project.id)), ["planned"]),
            (TaskFilter(project: .none), ["child"]),
            (TaskFilter(parent: .none), ["planned"]),
            (TaskFilter(parent: .to(planned.id)), ["child"]),
            (TaskFilter(statuses: [.completed]), []),
            (TaskFilter(plannedDays: day...day), ["planned"]),
            (TaskFilter(plannedDays: day.adding(days: 1)...day.adding(days: 9)), [])
        ]
        for (filter, expected) in checks {
            let found = try await titles(filter)
            XCTAssertEqual(found, expected, "\(filter)")
        }
    }

    func testWorkBlocksAndEventsByTime() async throws {
        let store = try await makeStore()
        func block(_ title: String, _ from: Double, _ to: Double) throws -> ScheduledWorkBlock {
            try ScheduledWorkBlock(title: title, startDate: now + from, endDate: now + to, createdAt: now, updatedAt: now)
        }
        var trashed = try block("trash", 0, 100)
        trashed.deletedAt = now
        try await save(try block("before", -100, 0), try block("into", -50, 10), try block("in", 20, 30),
                       try block("after", 100, 200), trashed, in: store)
        let blocks = try await store.page(ScheduledWorkBlock.self, .workBlocks(DateInterval(start: now, duration: 100)))
        XCTAssertEqual(blocks.items.map(\.value.title), ["into", "in"])

        // The same day begins at different moments in Tokyo and New York.
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        try await save(try CalendarEventSnapshot(
            calendarSourceID: UUID(), provider: .appleEventKit, title: "E", timing: .allDay(first: day, last: day)
        ), in: store)
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")), york = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let hour = DateInterval(start: day.start(in: tokyo), duration: 3600)
        let inTokyo = try await store.page(CalendarEventSnapshot.self, .events(hour, tokyo))
        let inYork = try await store.page(CalendarEventSnapshot.self, .events(hour, york))
        XCTAssertEqual([inTokyo.items.count, inYork.items.count], [1, 0])
    }

    // MARK: Signals

    func testChangesAreAnnouncedOnlyWhenTheyHappened() async throws {
        let store = try await makeStore()
        let stream = await store.changes()
        let a = try task("A"), b = try task("B")
        try await save(a, in: store)
        await assertThrows(StoreError.emptyChangeSet) { try await store.apply(self.change()) }
        let entry = try await save(b, in: store)
        try await store.undo(entry.id, at: now)
        var iterator = stream.makeAsyncIterator()
        var received: [Set<RecordID>?] = []
        for _ in 0..<3 { received.append(await iterator.next()) }
        XCTAssertEqual(received, [[a.recordID], [b.recordID], [b.recordID]])
    }

    // MARK: Random operations against a simple model

    func testRandomChangesMatchASimpleModel() async throws {
        var random = SeededRandom(state: 7)
        for _ in 0..<20 {
            let store = try await makeStore()
            var states: [[UUID: TaskItem]] = [[:]]  // One after each accepted change.
            var last: HistoryEntry?
            for step in 0..<60 {
                var model = states.last!
                if let entry = last, Int.random(in: 0..<4, using: &random) == 0 {
                    last = try await store.undo(entry.id, at: now)
                    states.append(states[states.count - 2])
                } else {
                    var edits: [Edit] = []
                    var isValid = true
                    let ids = model.keys.sorted { $0.uuidString < $1.uuidString }.shuffled(using: &random).prefix(Int.random(in: 0...3, using: &random))
                    for id in ids {
                        var item = try await get(model[id]!, in: store)
                        if Bool.random(using: &random) {
                            item.value.title = Int.random(in: 0..<6, using: &random) == 0 ? "" : "\(step)"
                            isValid = isValid && !item.value.title.isEmpty
                            model[id] = item.value
                            edits.append(.update(item))
                        } else {
                            model[id] = nil
                            edits.append(.remove(item))
                        }
                    }
                    let new = try task("new \(step)")
                    model[new.id] = new
                    edits.append(.create(new))
                    if isValid {
                        last = try await store.apply(ChangeSet(action: "test", edits: edits, at: now))
                        states.append(model)
                    } else {
                        let set = ChangeSet(action: "test", edits: edits, at: now)
                        await assertThrows(DomainError.emptyTitle) { try await store.apply(set) }
                    }
                }
                let stored = try await snapshot(store)
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: stored.map { ($0.value.id, $0.value) }), states.last!)
            }
        }
    }
}

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 32)
    }
}
