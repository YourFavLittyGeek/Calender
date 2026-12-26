import Foundation
import Domain
import Application

/// Invented data of every kind, connected as in real use, also in the archive and Trash.
struct Example {
    private(set) var ids: [RecordID] = []
    private var steps: [[Edit]] = []
    private var tasks: [TaskItem] = []
    private var projects: [Project] = []
    private var categories: [Domain.Category] = []
    private var trashed: [RecordID] = []
    private let now: Date

    init(now: Date) throws {
        var random = SeededRandom(state: 1)
        try self.init(now: now, copies: 1, using: &random)
    }

    init(now: Date, copies: Int, using random: inout SeededRandom) throws {
        self.now = now
        var values: [any Storable] = []
        func date() -> Date { now + Double(Int.random(in: -50...50, using: &random)) * 3_600.1 }
        // Few different values, so that many share a place in the order.
        func order() -> Int { Int.random(in: -3...3, using: &random) }
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        for copy in 0..<copies {
            let category = try Domain.Category(
                name: "Category \(copy)", colorHex: "#3B82F6", iconName: "star", sortOrder: order(), createdAt: date(), updatedAt: now
            )
            var project = try Project(
                title: "Größe \"\(copy)\" 🎯\n/", categoryID: category.id, budgetAmount: Decimal(string: "1234567890.123456789"),
                currencyCode: "EUR", createdAt: date(), updatedAt: now
            )
            if copy % 4 == 3 { project.archivedAt = now }
            let milestone = try Milestone(projectID: project.id, title: "M", sortOrder: order(), createdAt: now, updatedAt: now)
            var task = try TaskItem(
                title: "Task \(copy)", notes: "é e\u{301} \u{0} \\", priority: .high, categoryID: Bool.random(using: &random) ? category.id : nil,
                projectID: project.id, tags: copy % 2 == 0 ? ["alpha", "beta"] : ["alpha"],
                plannedDay: day.adding(days: order()), deadline: Deadline(due: .day(day)),
                estimatedDuration: 0.1 + 0.2, sortOrder: order(), createdAt: date(), updatedAt: now
            )
            if copy % 5 == 4 { task.archive(at: now) }
            let done = try TaskItem(title: "Done", status: .completed, sortOrder: order(), completedAt: date(), createdAt: now, updatedAt: now)
            let undated = try TaskItem(title: "Done some time", status: .completed, createdAt: now, updatedAt: now)
            let loose = try TaskItem(title: "Loose", createdAt: date(), updatedAt: now)
            let dueAtNoon = try TaskItem(title: "Due", deadline: Deadline(due: .moment(date())), createdAt: now, updatedAt: now)
            let looseBlock = try ScheduledWorkBlock(taskID: loose.id, title: "L", startDate: now, endDate: now + 60, createdAt: now, updatedAt: now)
            var repeating = try TaskItem(title: "Repeating", sortOrder: order(), createdAt: date(), updatedAt: now)
            try repeating.startRepeating(.init(frequency: .daily), start: LocalDateTime(day: day, hour: 9), at: now)
            let child = try TaskItem(title: "Child", parentTaskID: task.id, tags: ["beta"], sortOrder: order(), createdAt: date(), updatedAt: now)
            let routine = try Routine(
                title: "R", categoryID: category.id, recurrenceRule: .init(frequency: .daily),
                start: LocalDateTime(day: day, hour: 8), createdAt: date(), updatedAt: now
            )
            let start = date()
            let timed = try CalendarEventSnapshot(
                calendarSourceID: UUID(), provider: .appleEventKit, title: "E", timing: .timed(start: start, end: start + 5_400),
                syncState: copy % 6 == 5 ? .deletedRemotely : .synced
            )
            let first = day.adding(days: order())
            let allDay = try CalendarEventSnapshot(
                calendarSourceID: UUID(), provider: .appleEventKit, title: "D", timing: .allDay(first: first, last: first.adding(days: 1))
            )
            let blockStart = date()
            let block = try ScheduledWorkBlock(
                taskID: task.id, projectID: project.id, title: "W", startDate: blockStart, endDate: blockStart + 3_600.3,
                linkedCalendarEventID: timed.id, createdAt: now, updatedAt: now
            )
            let reminder = try Reminder(targetType: .task, targetID: task.id, triggerDate: now, createdAt: date(), updatedAt: now)
            var session = try FocusSession(taskID: task.id, plannedDuration: 1_500, startingAt: date())
            if copy > 0 { try session.finish(at: session.startedAt + 100.7) }
            values += [category, project, milestone, task, repeating, child, routine, timed, allDay, block, reminder, session] as [any Storable]
            values += [done, undated, loose, dueAtNoon] as [any Storable]
            if copy % 2 == 1 { values.append(looseBlock) }
            values.append(try TaskDependency(taskID: repeating.id, dependsOnTaskID: child.id, createdAt: date()))
            if copy < 7 { values.append(try WorkingHoursRule(weekday: Weekday(rawValue: 7 - copy)!, startMinutes: 540, endMinutes: 1_080)) }
            tasks += [task, repeating, child, done, undated, loose, dueAtNoon]
            projects.append(project)
            categories.append(category)
        }
        ids = values.map(\.recordID)
        steps = [values.map { Edit.create($0) }]
        trashed = projects.indices.filter { $0 % 3 == 0 }.map { projects[$0].recordID }
            + tasks.indices.filter { $0 % 9 == 7 }.map { tasks[$0].recordID }
    }

    /// Creates everything, changes one task and moves some things to Trash.
    func fill(_ store: any PlanningRepository) async throws {
        for step in steps { try await store.apply(ChangeSet(action: "test", edits: step, at: now)) }
        var task = try await store.find(TaskItem.self, tasks[1].id)!
        task.value.title = "Changed"
        try await store.apply(ChangeSet(action: "test", summary: "S", edits: [.update(task)], at: now))
        for id in trashed where try await store.record(id)?.value.deletedAt == nil {
            try await PlanningActions(store).trash([id], at: Moment(now, in: .gmt))
        }
    }

    func queries(using random: inout SeededRandom) throws -> [RecordQuery] {
        let zones = ["Pacific/Kiritimati", "Pacific/Niue", "America/New_York"].map { TimeZone(identifier: $0)! }
        let day = try LocalDay(year: 2027, month: 1, day: 15)
        var queries: [RecordQuery] = [
            .allDependencies, .allReminders, .workingHours, .trash, .activeFocusSessions,
            .workBlocks(DateInterval(start: .distantPast, end: .distantFuture)), .tasks(TaskFilter(statuses: [])),
            .tasksWithIDs([]), .openTasks(mattersBefore: .distantPast), .openTasks(mattersBefore: .distantFuture)
        ]
        for place in Place.allCases { queries += [.projects(place), .routines(place), .categories(place), .tasks(TaskFilter(place: place))] }
        for project in projects { queries += [.milestones(projectID: project.id), .workBlocksOfProject(project.id)] }
        for task in tasks {
            queries += [
                .dependencies(taskID: task.id), .workBlocksOfTask(task.id), .reminders(targetID: task.id), .focusSessions(taskID: task.id)
            ]
        }
        for _ in 0..<60 {
            func link(_ ids: [UUID]) -> TaskFilter.Link {
                switch Int.random(in: 0..<5, using: &random) {
                case 0: .none
                case 1: .to(ids.randomElement(using: &random)!)
                default: .any
                }
            }
            let start = day.adding(days: Int.random(in: -3...3, using: &random))
            queries.append(.tasks(TaskFilter(
                place: Place.allCases.randomElement(using: &random)!,
                statuses: Bool.random(using: &random) ? Set(TaskStatus.allCases) : [.todo], category: link(categories.map(\.id)),
                project: link(projects.map(\.id)), parent: link(tasks.map(\.id)),
                plannedDays: Bool.random(using: &random) ? start...start.adding(days: 2) : nil,
                tags: [[], ["alpha"], ["alpha", "beta"], ["missing"]].randomElement(using: &random)!
            )))
            let range = DateInterval(
                start: now + Double(Int.random(in: -60...60, using: &random)) * 3_600.1,
                duration: Double(Int.random(in: 0...30, using: &random)) * 3_600
            )
            let some = Set(tasks.shuffled(using: &random).prefix(Int.random(in: 1...30, using: &random)).map(\.id))
            queries += [
                .openTasks(mattersBefore: range.start), .tasksCompleted(range), .tasksWithIDs(some), .dependenciesOf(some),
                .workBlocksOfTasks(some), .tasks(TaskFilter(parent: .toAny(some)))
            ]
            queries += [.workBlocks(range), .events(range, zones.randomElement(using: &random)!)]
        }
        return queries
    }
}
