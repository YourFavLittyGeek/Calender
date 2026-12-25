import XCTest
import Domain
import RecurrenceEngine
@testable import Application

final class PlanningListsTests: XCTestCase {
    /// Thursday, 14 May 2026, 10:00 in New York.
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let today = try! LocalDay(year: 2026, month: 5, day: 14)
    private let now = at(0, 10)
    private lazy var store = makeTestStore()
    private var actions: PlanningActions { PlanningActions(store) }
    private var lists: PlanningLists { PlanningLists(store) }

    private static func day(_ offset: Int) -> LocalDay { today.adding(days: offset) }
    private static func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Moment {
        Moment(try! LocalDateTime(day: day(offset), hour: hour, minute: minute).date(in: zone), in: zone)
    }

    @discardableResult
    private func add(_ title: String, under parent: TaskItem? = nil, _ change: (inout TaskItem) -> Void = { _ in }) async throws -> TaskItem {
        var task = try TaskItem(title: title, parentTaskID: parent?.id, createdAt: now.date, updatedAt: now.date)
        change(&task)
        try await actions.create(task, at: now)
        return task
    }

    @discardableResult
    private func block(_ task: TaskItem?, _ start: Moment, minutes: Double, title: String = "Block") async throws -> ScheduledWorkBlock {
        let block = try ScheduledWorkBlock(
            taskID: task?.id, title: title, startDate: start.date, endDate: start.date + minutes * 60, createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(block, at: now)
        return block
    }

    private func event(_ title: String, _ timing: CalendarEventSnapshot.Timing, busy: Bool = true) async throws {
        let event = try CalendarEventSnapshot(calendarSourceID: UUID(), provider: .appleEventKit, title: title, timing: timing, isBusy: busy)
        try await actions.create(event, at: now)
    }

    private func repeating(_ title: String, from offset: Int, hour: Int, estimate: Double? = nil) async throws -> TaskItem {
        try await add(title) {
            $0.estimatedDuration = estimate.map { $0 * 60 }
            try! $0.startRepeating(.init(frequency: .daily), start: LocalDateTime(day: Self.day(offset), hour: hour), at: now.date)
        }
    }

    private func names(_ entries: [Today.Entry]) -> [String] {
        entries.map {
            switch $0 {
            case .event(let event): event.title
            case .block(let block, let isDone): block.title + (isDone ? "✓" : "")
            case .occurrence(let row): row.title + (row.occurrence.isCompleted ? "✓" : "")
            }
        }
    }

    private func names(_ entries: [Today.Overdue]) -> [String] {
        entries.map {
            switch $0 {
            case .task(let row): row.task.title
            case .occurrence(let row): "\(row.title) \(LocalDay(containing: row.occurrence.effectiveDate, in: Self.zone).day)"
            }
        }
    }

    // MARK: Inbox

    func testInboxHoldsOnlyWhatIsNotOrganized() async throws {
        let project = try Project(title: "P", createdAt: now.date, updatedAt: now.date)
        try await actions.create(project, at: now)
        let old = try await add("Old") { $0.createdAt = Self.at(-1, 9).date }
        try await add("New")
        try await add("Child", under: old)
        try await add("Project") { $0.projectID = project.id }
        let categorized = try await add("Category")
        try await actions.create(Domain.Category.defaultCategories[0], at: now)
        try await actions.edit(TaskItem.self, [categorized.id], action: "x", at: now) { $0.categoryID = Domain.Category.defaultCategories[0].id }
        try await add("Planned") { $0.plannedDay = Self.today }
        try await add("Deadline") { $0.deadline = Deadline(due: .day(Self.today)) }
        let scheduled = try await add("Scheduled")
        // Also a block in the past: it has been dealt with once.
        let past = try await block(scheduled, Self.at(-3, 9), minutes: 30)
        _ = try await repeating("Repeating", from: 0, hour: 9)
        let done = try await add("Done")
        _ = try await actions.complete([done.id], at: now)
        let inbox = try await lists.inbox(at: now), today = try await lists.today(at: now)
        XCTAssertEqual(inbox.map(\.task.title), ["New", "Old"])
        XCTAssertEqual(inbox[1].subtaskCount, 1)
        XCTAssertEqual(today.inboxCount, 2)
        // Without the block it is not organized any more.
        try await actions.trash([past.recordID], at: now)
        let inboxAfter = try await lists.inbox(at: now), after = try await lists.today(at: now)
        XCTAssertEqual(Set(inboxAfter.map(\.task.title)), ["New", "Old", "Scheduled"])
        XCTAssertEqual(after.inboxCount, 3)
    }

    // MARK: Today

    func testEachTaskIsInItsSection() async throws {
        try await add("Soft old") { $0.deadline = Deadline(due: .day(Self.day(-5)), isHard: false) }
        try await add("Hard new") { $0.deadline = Deadline(due: .day(Self.day(-1))) }
        try await add("Hard old") { $0.deadline = Deadline(due: .moment(Self.at(-3, 9).date)); $0.plannedDay = Self.today }
        try await add("Due at 9") { $0.deadline = Deadline(due: .moment(Self.at(0, 9).date)) }
        try await add("Due at 11") { $0.deadline = Deadline(due: .moment(Self.at(0, 11).date)) }
        try await add("Due today") { $0.deadline = Deadline(due: .day(Self.today)); $0.priority = .low }
        // A planned day never makes anything overdue.
        try await add("Planned Tue") { $0.plannedDay = Self.day(-2); $0.priority = .urgent }
        try await add("Planned, due later") { $0.plannedDay = Self.today; $0.deadline = Deadline(due: .day(Self.day(3))) }
        try await add("Due in 7") { $0.deadline = Deadline(due: .day(Self.day(7))) }
        try await add("Due in 1") { $0.deadline = Deadline(due: .day(Self.day(1))) }
        try await add("Due in 8") { $0.deadline = Deadline(due: .day(Self.day(8))) }
        try await add("Planned tomorrow") { $0.plannedDay = Self.day(1) }
        let withBlock = try await add("With block") { $0.plannedDay = Self.today }
        try await block(withBlock, Self.at(0, 14), minutes: 30)
        let withLater = try await add("Block tomorrow") { $0.plannedDay = Self.today }
        try await block(withLater, Self.at(1, 14), minutes: 30)
        let first = try await add("Done first"), last = try await add("Done last"), before = try await add("Done before")
        _ = try await actions.complete([before.id], at: Self.at(-1, 23))
        _ = try await actions.complete([first.id], at: Self.at(0, 1))
        _ = try await actions.complete([last.id], at: Self.at(0, 2))

        let today = try await lists.today(at: now)
        XCTAssertEqual(names(today.overdue), ["Hard old", "Hard new", "Due at 9", "Soft old"])
        XCTAssertEqual(today.toDo.map(\.task.title), ["Planned Tue", "Due at 11", "Planned, due later", "Block tomorrow", "Due today"])
        XCTAssertEqual(today.comingUp.map(\.task.title), ["Due in 1", "Due in 7"])
        XCTAssertEqual(today.done.map(\.task.title), ["Done last", "Done first"])
    }

    func testScheduleIsTheWholeDayAndTomorrowEndsAtTheSameTime() async throws {
        let task = try await add("Task")
        try await block(task, Self.at(0, 8), minutes: 30, title: "Early")
        try await block(nil, Self.at(0, 23), minutes: 120, title: "Over midnight")
        try await block(nil, Self.at(1, 9), minutes: 30, title: "Next morning")
        try await block(nil, Self.at(1, 10), minutes: 30, title: "Too late")
        try await block(nil, Self.at(-1, 9), minutes: 30, title: "Yesterday")
        try await event("Holiday", .allDay(first: Self.today, last: Self.today))
        try await event("Trip", .allDay(first: Self.day(1), last: Self.day(2)))
        let routine = try Routine(title: "Run", recurrenceRule: .init(frequency: .daily), start: LocalDateTime(day: Self.day(-9), hour: 7), createdAt: now.date, updatedAt: now.date)
        try await actions.create(routine, at: now)
        try await actions.occurrence(.complete, of: Routine.self, routine.id, on: Self.today, at: now)
        _ = try await actions.complete([task.id], at: now)
        let today = try await lists.today(at: now)
        XCTAssertEqual(names(today.schedule), ["Holiday", "Run✓", "Early✓", "Over midnight"])
        XCTAssertEqual(names(today.tomorrow), ["Trip", "Run", "Next morning"])
        // Missed days of a routine end the streak, and are not overdue.
        XCTAssertEqual(today.overdue, [])
    }

    func testTheHorizonFollowsTheClockWhenItChanges() async throws {
        // New York, 8 March 2026: 02:00 becomes 03:00, so the day has 23 hours.
        let zone = Self.zone
        func moment(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Moment {
            Moment(try LocalDateTime(day: LocalDay(year: 2026, month: 3, day: day), hour: hour, minute: minute).date(in: zone), in: zone)
        }
        try await block(nil, try moment(8, 9, 59), minutes: 5, title: "In")
        try await block(nil, try moment(8, 10), minutes: 5, title: "Out")
        let today = try await lists.today(at: try moment(7, 10))
        XCTAssertEqual(names(today.tomorrow), ["In"])
    }

    func testMissedOccurrencesOfATaskAreOverdue() async throws {
        let rent = try await repeating("Rent", from: -3, hour: 9)
        try await actions.occurrence(.complete, of: TaskItem.self, rent.id, on: Self.day(-2), at: Self.at(-2, 12))
        var today = try await lists.today(at: now)
        // Today's own is still in time.
        XCTAssertEqual(names(today.overdue), ["Rent 11", "Rent 13"])
        XCTAssertEqual(names(today.schedule), ["Rent"])
        XCTAssertEqual(today.toDo, [])
        // Once the series is over and the task is completed, nothing is left.
        try await actions.edit(TaskItem.self, [rent.id], action: "stopped", at: now) { try $0.stopRepeating(from: Self.today, today: Self.today, at: Self.at(0, 10).date) }
        _ = try await actions.complete([rent.id], at: now)
        today = try await lists.today(at: now)
        XCTAssertEqual(today.overdue, [])
    }

    func testOneUnreadableItemDoesNotHideTheRest() async throws {
        // It can come from an import or a newer version.
        let custom = try TaskItem(
            title: "Custom", recurrenceRule: RecurrenceRule(frequency: .custom, customRuleKey: "x"),
            recurrenceStart: LocalDateTime(day: Self.today, hour: 9), createdAt: now.date, updatedAt: now.date
        )
        try await actions.create(custom, at: now)
        _ = try await repeating("Fine", from: 0, hour: 12)
        let today = try await lists.today(at: now)
        XCTAssertEqual(today.unreadable, [custom.recordID])
        XCTAssertEqual(names(today.schedule), ["Fine"])
    }

    func testWorkload() async throws {
        var today = try await lists.today(at: now)
        XCTAssertNil(today.workload.free)
        try await actions.create(WorkingHoursRule(weekday: .thursday, startMinutes: 9 * 60, endMinutes: 17 * 60), at: now)
        try await event("Meeting", .timed(start: Self.at(0, 9, 30).date, end: Self.at(0, 11).date))
        try await event("Free", .timed(start: Self.at(0, 13).date, end: Self.at(0, 14).date), busy: false)
        // Half of it is over.
        let running = try await add("Running") { $0.plannedDay = Self.today; $0.estimatedDuration = 600 * 60 }
        try await block(running, Self.at(0, 9, 30), minutes: 60)
        let done = try await add("Done")
        try await block(done, Self.at(0, 15), minutes: 60)
        _ = try await actions.complete([done.id], at: now)
        try await add("Planned") { $0.plannedDay = Self.today; $0.estimatedDuration = 45 * 60 }
        try await add("Overdue") { $0.deadline = Deadline(due: .day(Self.day(-1))); $0.estimatedDuration = 15 * 60 }
        try await add("Unknown") { $0.plannedDay = Self.today }
        _ = try await repeating("Chore", from: 0, hour: 18, estimate: 20)
        try await add("Not today") { $0.plannedDay = Self.day(1); $0.estimatedDuration = 999 * 60 }
        today = try await lists.today(at: now)
        XCTAssertEqual(today.workload.planned, (30 + 45 + 15 + 20) * 60)
        XCTAssertEqual(today.workload.available, 6 * 3600)
        XCTAssertEqual(today.workload.free, 6 * 3600 - 110 * 60)
        XCTAssertEqual(today.workload.withoutEstimate, 1)
    }

    // MARK: Lists

    func testRowsShowWhatATaskWaitsForAndItsNextBlock() async throws {
        let parent = try await add("Parent"), child = try await add("Child", under: parent)
        try await add("Child 2", under: parent)
        let first = try await add("First"), done = try await add("Done")
        for other in [first, done] { try await actions.addDependency(of: parent.id, on: other.id, at: now) }
        _ = try await actions.complete([child.id, done.id], at: now)
        try await block(parent, Self.at(0, 8), minutes: 60)
        try await block(parent, Self.at(3, 8), minutes: 60)
        let next = try await block(parent, Self.at(2, 8), minutes: 60)
        let list = try await lists.tasks(at: now)
        let row = try XCTUnwrap(list.groups[0].rows.first { $0.id == parent.id })
        XCTAssertEqual(row.waitingFor.map(\.id), [first.id])
        XCTAssertEqual(row.nextBlock, next)
        XCTAssertEqual([row.subtaskCount, row.completedSubtaskCount], [2, 1])

        var options = TaskListOptions()
        options.filter.isBlocked = true
        let blocked = try await lists.tasks(options, at: now)
        XCTAssertEqual(blocked.groups.flatMap(\.rows).map(\.id), [parent.id])
        XCTAssertEqual(blocked.hiddenByFilter, 4)
        options.filter = .init()
        options.filter.isScheduled = true
        let scheduled = try await lists.tasks(options, at: now)
        XCTAssertEqual(scheduled.groups.flatMap(\.rows).map(\.id), [parent.id])
    }

    func testSortingGroupingAndFiltering() async throws {
        let project = try Project(title: "P", createdAt: now.date, updatedAt: now.date)
        try await actions.create(project, at: now)
        try await add("b 10") { $0.priority = .high; $0.deadline = Deadline(due: .day(Self.day(2))) }
        try await add("B 9") { $0.projectID = project.id; $0.plannedDay = Self.day(1) }
        try await add("ä") { $0.priority = .urgent; $0.deadline = Deadline(due: .moment(Self.at(2, 9).date)); $0.sensitivity = .sensitive }
        let c = try await add("c") { $0.priority = .urgent; $0.estimatedDuration = 60; $0.deadline = Deadline(due: .day(Self.day(-1))) }
        try await add("child", under: c)
        func titles(_ change: (inout TaskListOptions) -> Void) async throws -> [[String]] {
            var options = TaskListOptions()
            change(&options)
            return try await lists.tasks(options, at: now).groups.map { $0.rows.map(\.task.title) }
        }
        var found = try await titles { $0.sorting = .title }
        XCTAssertEqual(found, [["ä", "B 9", "b 10", "c", "child"]])
        found = try await titles { $0.sorting = .deadline; $0.showsSubtasks = false }
        XCTAssertEqual(found, [["c", "ä", "b 10", "B 9"]])
        found = try await titles { $0.grouping = .priority; $0.sorting = .title }
        XCTAssertEqual(found, [["ä", "c"], ["b 10"], ["B 9", "child"]])
        found = try await titles { $0.grouping = .deadline; $0.showsSubtasks = false; $0.sorting = .title }
        XCTAssertEqual(found, [["c"], ["ä", "b 10"], ["B 9"]])
        found = try await titles { $0.grouping = .project; $0.showsSubtasks = false; $0.sorting = .title }
        XCTAssertEqual(found, [["B 9"], ["ä", "b 10", "c"]])
        // "Or" within a condition, "and" between them.
        found = try await titles { $0.filter.priorities = [.high, .urgent]; $0.filter.isOverdue = false; $0.sorting = .title }
        XCTAssertEqual(found, [["ä", "b 10"]])
        found = try await titles { $0.filter.projects = [nil]; $0.filter.hasEstimate = true }
        XCTAssertEqual(found, [["c"]])
        found = try await titles { $0.filter.plannedDays = Self.today...Self.day(1) }
        XCTAssertEqual(found, [["B 9"]])
        found = try await titles { $0.filter.deadlineDays = Self.today...Self.day(2); $0.filter.isSensitive = true }
        XCTAssertEqual(found, [["ä"]])
        found = try await titles { $0.filter.hasDeadline = false; $0.filter.statuses = [.completed] }
        XCTAssertEqual(found, [])

        _ = try await actions.complete([c.id], openSubtasks: .leaveOpen, at: now)
        found = try await titles { $0.sorting = .priority; $0.showsSubtasks = false }
        XCTAssertEqual(found, [["ä", "b 10", "B 9", "c"]])
        found = try await titles { $0.showsCompleted = false; $0.showsSubtasks = false }
        XCTAssertEqual(found.first?.contains("c"), false)
    }

    /// Today reads only some tasks. It must show the same as if it had read all of them.
    func testTodayMissesNothing() async throws {
        var random = SeededRandom(state: 21)
        func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &random) < percent }
        func day() -> LocalDay { Self.day(Int.random(in: -10...10, using: &random)) }
        func time() -> Moment { Self.at(Int.random(in: -9...9, using: &random), Int.random(in: 0...23, using: &random)) }
        var values: [any Storable] = [], tasks: [TaskItem] = []
        for number in 0..<600 {
            var task = try TaskItem(
                title: "\(number)", priority: Priority.allCases.randomElement(using: &random)!,
                parentTaskID: chance(25) ? tasks.randomElement(using: &random)?.id : nil, plannedDay: chance(25) ? day() : nil,
                deadline: chance(30) ? Deadline(due: chance(50) ? .day(day()) : .moment(time().date), isHard: chance(50)) : nil,
                estimatedDuration: chance(50) ? 600 : nil, sortOrder: number, createdAt: time().date, updatedAt: now.date
            )
            if chance(10) {
                let first = day()
                try task.startRepeating(.init(frequency: .weekly), start: LocalDateTime(day: first, hour: 9), at: now.date)
                if chance(40) { try task.stopRepeating(from: first.adding(days: 1), today: first, at: now.date) }
            } else if chance(20) {
                let moment = time()
                try task.complete(at: moment.date, today: moment.today)
            }
            if chance(8) { task.archive(at: now.date) }
            for _ in 0..<2 where chance(12) {
                let start = time().date
                values.append(try ScheduledWorkBlock(taskID: task.id, title: "B\(number)", startDate: start, endDate: start + 5_400, createdAt: now.date, updatedAt: now.date))
            }
            if chance(20), task.parentTaskID == nil, let other = tasks.randomElement(using: &random) {
                values.append(try TaskDependency(taskID: task.id, dependsOnTaskID: other.id, createdAt: time().date))
            }
            tasks.append(task)
        }
        values += tasks as [any Storable]
        try await store.apply(ChangeSet(action: "x", edits: values.map { Edit.create($0) }, at: now.date))
        for zone in ["Pacific/Kiritimati", "Pacific/Niue", "America/New_York"] {
            for offset in [-6, 0, 5] {
                let moment = Moment(Self.at(offset, 10).date, in: TimeZone(identifier: zone)!)
                let all = try await TaskContext.everything(in: store, moment)
                let expected = try await lists.today(at: moment, from: all), today = try await lists.today(at: moment)
                XCTAssertEqual(today, expected, "\(zone) \(offset)")
                let inbox = try await lists.inbox(at: moment)
                XCTAssertEqual(today.inboxCount, inbox.count)
                if offset == 0 {
                    // Page by page, a list shows the same rows.
                    var paged: [TaskRow] = [], cursor: PageCursor?
                    repeat {
                        let page = try await lists.rows(TaskFilter(), after: cursor, limit: 70, at: moment)
                        paged += page.rows
                        cursor = page.next
                    } while cursor != nil
                    XCTAssertEqual(paged, all.rows)
                }
                let rows = today.toDo + today.comingUp + today.done
                XCTAssertTrue(rows.contains { $0.nextBlock != nil } && rows.contains { !$0.waitingFor.isEmpty } && rows.contains { $0.subtaskCount > 0 })
                XCTAssertGreaterThan(today.inboxCount, 20)
            }
        }
    }

    func testMoreTasksThanOnePage() async throws {
        let edits = try (0..<450).map { number in
            Edit.create(try TaskItem(title: "\(number)", sortOrder: number, createdAt: now.date, updatedAt: now.date))
        }
        try await store.apply(ChangeSet(action: "x", edits: edits, at: now.date))
        let list = try await lists.tasks(at: now)
        XCTAssertEqual(list.groups[0].rows.map(\.task.title), (0..<450).map(String.init))
    }

    // MARK: Search

    func testSearchFindsEveryWordBestFirst() async throws {
        try await add("Notes only") { $0.notes = "about the café bill" }
        try await add("Decafé")
        try await add("The café bill")
        try await add("Cafe BILL")
        try await add("Bill")
        let gone = try await add("Café bill, archived"), trashed = try await add("Café bill, trashed")
        _ = try await actions.complete([gone.id], at: now)
        try await actions.archive([gone.id], at: now)
        try await actions.trash([trashed.recordID], at: now)
        try await actions.create(Project(title: "Café", summary: "bill", createdAt: now.date, updatedAt: now.date), at: now)
        try await event("Café with Bill", .timed(start: Self.at(1, 9).date, end: Self.at(1, 10).date))

        let results = try await lists.search("cafe bill", at: now)
        XCTAssertEqual(results.groups.map(\.kind), [.task, .project, .event])
        XCTAssertEqual(results.groups[0].hits.map(\.title), ["Cafe BILL", "The café bill", "Notes only"])
        XCTAssertEqual(results.groups[0].hits.map { hit in hit.matches.map { String(hit.title[$0]) } }, [["Cafe", "BILL"], ["café", "bill"], []])
        XCTAssertEqual([results.inArchive, results.inTrash], [1, 1])
        let limited = try await lists.search("café", limit: 2, at: now)
        XCTAssertEqual(limited.groups[0].hits.count, 2)
        XCTAssertEqual(limited.groups[0].total, 4)
        let inside = try await lists.search("afé", at: now)
        XCTAssertEqual(inside.groups[0].total, 4)
        let archive = try await lists.search("café", in: .archive, at: now)
        XCTAssertEqual(archive.groups.flatMap(\.hits).map(\.title), ["Café bill, archived"])
        let nothing = try await lists.search("  ", at: now), none = try await lists.search("zebra", at: now)
        XCTAssertEqual([nothing.groups, none.groups], [[], []])
    }

    func testSearchFilters() async throws {
        let category = Domain.Category.defaultCategories[0]
        try await actions.create(category, at: now)
        let project = try Project(title: "A project", createdAt: now.date, updatedAt: now.date)
        try await actions.create(project, at: now)
        try await add("A in project") { $0.projectID = project.id; $0.priority = .urgent }
        try await add("A in category") { $0.categoryID = category.id; $0.plannedDay = Self.day(1) }
        try await event("A until midnight", .timed(start: Self.at(0, 22).date, end: Self.at(1, 0).date))
        try await event("A long", .allDay(first: Self.day(-3), last: Self.day(5)))
        func titles(_ change: (inout SearchFilter) -> Void) async throws -> Set<String> {
            var filter = SearchFilter()
            change(&filter)
            return Set(try await lists.search("a", filter, at: now).groups.flatMap(\.hits).map(\.title))
        }
        var found = try await titles { $0.projects = [project.id] }
        XCTAssertEqual(found, ["A project", "A in project"])
        found = try await titles { $0.categories = [category.id] }
        XCTAssertEqual(found, ["A in category"])
        found = try await titles { $0.priorities = [.urgent] }
        XCTAssertEqual(found, ["A in project"])
        found = try await titles { $0.days = Self.day(1)...Self.day(1) }
        XCTAssertEqual(found, ["A in category", "A long"])
        found = try await titles { $0.kinds = [.project] }
        XCTAssertEqual(found, ["A project"])
    }
}
