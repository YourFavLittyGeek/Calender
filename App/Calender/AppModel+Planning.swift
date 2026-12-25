import Foundation
import Domain
import RecurrenceEngine
import Application

/// Projects, routines, repetition and everything about one task.

struct ProjectCard: Identifiable, Equatable, Sendable {
    let project: Project
    /// From 0 to 1, by the project's own method.
    let progress: Double
    let openTasks: Int
    let milestones: Int
    let completedMilestones: Int
    var id: UUID { project.id }
}

struct ProjectDetails: Equatable, Sendable {
    struct Node: Identifiable, Equatable, Sendable {
        let row: TaskRow
        /// 0 for a task that is not a subtask.
        let depth: Int
        var id: UUID { row.id }
    }

    let card: ProjectCard
    let milestones: [Milestone]
    /// Each task is followed by its subtasks.
    let tasks: [Node]
}

struct RoutineRow: Identifiable, Equatable, Sendable {
    let routine: Routine
    let streak: Int
    let isPaused: Bool
    /// Has no occurrences any more.
    let isStopped: Bool
    /// Not yet completed or skipped, today.
    let openToday: [RecurrenceOccurrence]
    /// Nil if its repetition cannot be calculated by this version.
    let schedule: String?
    var id: UUID { routine.id }
}

struct RoutineDetails: Equatable, Sendable {
    struct Day: Identifiable, Equatable, Sendable {
        enum State: String, Sendable { case completed = "Completed", missed = "Missed", skipped = "Skipped", open = "Open" }

        let originalDay: LocalDay
        /// When it takes place.
        let date: Date
        let state: State
        var id: LocalDay { originalDay }
    }

    let row: RoutineRow
    /// Today and the 13 days before, latest first. Without paused days.
    let days: [Day]
    let next: [Date]
    let progress: SeriesProgress?
}

struct TaskDetails: Equatable, Sendable {
    struct Link: Identifiable, Equatable, Sendable {
        /// Of the dependency.
        let id: UUID
        let task: TaskItem
    }

    let task: TaskItem
    let parent: TaskItem?
    let subtasks: [TaskItem]
    let waitsFor: [Link]
    let blocks: [Link]
    let workBlocks: [ScheduledWorkBlock]
}

/// A task that could become the parent of another, or that it could wait for.
struct TaskChoice: Identifiable, Equatable, Sendable {
    let task: TaskItem
    /// Why it cannot be chosen, such as a circle. Nil if it can.
    let refusal: String?
    var id: UUID { task.id }
}

/// What a new schedule would do. Nothing has changed yet.
struct ScheduleChange: Equatable, Sendable {
    let begins: ScheduleChangeStart
    let next: [Date]
    let streakBefore: Int?
    let streakAfter: Int?
    /// Of the whole series, if it takes place a limited number of times.
    let left: Int?
}

/// A change of a past day, with its effect. Nothing has changed yet.
enum Correction: Sendable {
    case routine(ProposedCorrection<Routine>, Version)
    case task(ProposedCorrection<TaskItem>, Version)

    var preview: RecurrenceChangePreview {
        switch self {
        case .routine(let value, _): value.preview
        case .task(let value, _): value.preview
        }
    }
}

enum PastAction: Equatable, Sendable {
    /// At the time when it was done.
    case complete(Date)
    case skip, undo
    case move(LocalDateTime)
}

// MARK: - Projects

extension AppModel {
    /// Of one area, or of all. Those that are completed come last.
    func projectCards(in area: UUID?) async -> [ProjectCard] {
        let projects = projects.filter { !$0.isTemplate && (area == nil || $0.categoryID == area) }
        return await reading([]) { store in
            var cards: [ProjectCard] = []
            for project in projects { cards.append(try await Self.card(of: project, in: store).card) }
            return cards.filter { $0.project.status != .completed } + cards.filter { $0.project.status == .completed }
        }
    }

    func archivedProjects() async -> [Project] { await reading([]) { try await Self.all(.projects(.archive), in: $0) } }

    private nonisolated static func card(
        of project: Project, in store: any PlanningRepository
    ) async throws -> (card: ProjectCard, milestones: [Milestone]) {
        // Tasks in the archive count too, so archiving never changes the progress.
        var tasks: [TaskItem] = []
        for place in [Place.current, .archive] { tasks += try await all(.tasks(TaskFilter(place: place, project: .to(project.id))), in: store) }
        let milestones: [Milestone] = try await all(.milestones(projectID: project.id), in: store)
        let card = ProjectCard(
            project: project, progress: ProjectProgressCalculator.progress(for: project, tasks: tasks, milestones: milestones),
            openTasks: tasks.filter { !$0.isCompleted && !$0.isArchived }.count,
            milestones: milestones.count, completedMilestones: milestones.filter(\.isCompleted).count
        )
        return (card, milestones)
    }

    /// Nil if it is gone.
    func projectDetails(_ id: UUID) async -> ProjectDetails? {
        await reading(nil) { store in
            guard let project = try await store.find(Project.self, id)?.value, project.deletedAt == nil else { return nil }
            let (card, milestones) = try await Self.card(of: project, in: store)
            var rows: [TaskRow] = []
            var cursor: PageCursor?
            repeat {
                let page = try await lists(store).rows(TaskFilter(project: .to(id)), after: cursor, limit: 200, at: now)
                rows += page.rows
                cursor = page.next
            } while cursor != nil
            return ProjectDetails(card: card, milestones: milestones, tasks: Self.tree(rows))
        }
    }

    /// Open ones first on every level.
    nonisolated static func tree(_ rows: [TaskRow]) -> [ProjectDetails.Node] {
        let ids = Set(rows.map(\.id))
        // A subtask whose parent is not listed, for example in the archive, stands on its own.
        let children = Dictionary(grouping: rows) { row in row.task.parentTaskID.flatMap { ids.contains($0) ? $0 : nil } }
        var nodes: [ProjectDetails.Node] = []
        func add(_ parent: UUID?, _ depth: Int) {
            let level = children[parent] ?? []
            for row in level.filter({ !$0.task.isCompleted }) + level.filter(\.task.isCompleted) {
                nodes.append(.init(row: row, depth: depth))
                add(row.id, depth + 1)
            }
        }
        add(nil, 0)
        return nodes
    }

    func create(_ project: Project) async -> Bool { await change("Project added") { try await $0.create(project, at: now) } }

    func edit(_ project: Project, _ text: String = "Changed", _ edit: @escaping @Sendable (inout Project) throws -> Void) async -> Bool {
        await change(text) { try await $0.edit(Project.self, [project.id], action: "projectChanged", at: now, edit) }
    }

    func setArchived(_ project: Project, _ isArchived: Bool) async {
        let date = now.date
        _ = await edit(project, isArchived ? "Archived" : "Taken out of the archive") {
            if isArchived { $0.archive(at: date) } else { $0.unarchive(at: date) }
        }
    }

    func addMilestone(_ title: String, on day: LocalDay?, to projectID: UUID) async -> Bool {
        let last = await milestones(of: projectID).last?.sortOrder
        return await change("Milestone added") {
            try await $0.create(
                Milestone(projectID: projectID, title: title, targetDay: day, sortOrder: last.map { $0 + 1 } ?? 0,
                          createdAt: now.date, updatedAt: now.date),
                at: now
            )
        }
    }

    func setCompleted(_ milestone: Milestone, _ isCompleted: Bool) async {
        let date = now.date
        await change(isCompleted ? "Milestone completed" : "Milestone reopened") {
            try await $0.edit(Milestone.self, [milestone.id], action: "milestoneChanged", at: now) {
                if isCompleted { $0.complete(at: date) } else { $0.reopen(at: date) }
            }
        }
    }
}

// MARK: - One task

extension AppModel {
    /// Nil if it is gone.
    func taskDetails(_ id: UUID) async -> TaskDetails? {
        await reading(nil) { store in
            guard let task = try await store.find(TaskItem.self, id)?.value, task.deletedAt == nil else { return nil }
            let dependencies: [TaskDependency] = try await Self.all(.dependencies(taskID: id), in: store)
            let others: [TaskItem] = try await Self.all(
                .tasksWithIDs(Set(dependencies.flatMap { [$0.taskID, $0.dependsOnTaskID] }).subtracting([id])), in: store
            )
            func links(_ other: (TaskDependency) -> UUID?) -> [TaskDetails.Link] {
                dependencies.compactMap { dependency in
                    others.first { $0.id == other(dependency) }.map { TaskDetails.Link(id: dependency.id, task: $0) }
                }
            }
            var parent: TaskItem?
            if let parentID = task.parentTaskID { parent = try await store.find(TaskItem.self, parentID)?.value }
            return TaskDetails(
                task: task, parent: parent,
                subtasks: try await Self.all(.tasks(TaskFilter(parent: .to(id))), in: store),
                waitsFor: links { $0.taskID == id ? $0.dependsOnTaskID : nil },
                blocks: links { $0.dependsOnTaskID == id ? $0.taskID : nil },
                workBlocks: try await Self.all(.workBlocksOfTask(id), in: store)
            )
        }
    }

    @discardableResult
    func edit(_ id: UUID, _ text: String = "Changed", _ edit: @escaping @Sendable (inout TaskItem) throws -> Void) async -> Bool {
        await change(text) { try await $0.edit(TaskItem.self, [id], action: "taskChanged", at: now, edit) }
    }

    /// With the area of what it belongs to.
    func addTask(_ title: String, to project: Project? = nil, under parent: TaskItem? = nil) async -> Bool {
        await change("Added") {
            try await $0.create(
                TaskItem(title: title, categoryID: parent?.categoryID ?? project?.categoryID, projectID: parent?.projectID ?? project?.id,
                         parentTaskID: parent?.id, createdAt: now.date, updatedAt: now.date),
                at: now
            )
        }
    }

    /// Its subtasks and work blocks go along.
    func move(_ id: UUID, toProject projectID: UUID?) async { await change("Moved") { try await $0.move([id], toProject: projectID, at: now) } }

    func move(_ id: UUID, under parent: TaskItem) async -> Bool { await change("Moved") { try await $0.move([id], under: parent.id, at: now) } }

    func addDependency(of id: UUID, on other: UUID) async -> Bool {
        await change("Dependency added") { try await $0.addDependency(of: id, on: other, at: now) }
    }

    func removeDependency(_ id: UUID) async { await change("Dependency removed") { try await $0.removeDependency(id, at: now) } }

    enum Relation: Sendable { case parent, dependency }

    /// Open tasks whose title contains `text`, at most 50, each with the reason why it cannot be chosen.
    func choices(for id: UUID, as relation: Relation, matching text: String) async -> [TaskChoice] {
        await reading([]) { store in try await Self.choices(for: id, as: relation, matching: text, in: store) }
    }

    private nonisolated static func choices(
        for id: UUID, as relation: Relation, matching text: String, in store: any PlanningRepository
    ) async throws -> [TaskChoice] {
        var tasks: [TaskItem] = []
        for place in [Place.current, .archive] { tasks += try await all(.tasks(TaskFilter(place: place)), in: store) }
        let dependencies: [TaskDependency] = try await all(.allDependencies, in: store)
        let text = text.trimmingCharacters(in: .whitespaces)
        let found = tasks.lazy.filter { task in
            task.id != id && !task.isCompleted && !task.isArchived && (text.isEmpty || task.title.localizedStandardContains(text))
        }
        return try found.prefix(50).map { task in
            do {
                switch relation {
                case .parent:
                    try TaskHierarchyValidator.validateParent(task.id, for: id, in: tasks, dependencies: dependencies)
                case .dependency:
                    let new = try TaskDependency(taskID: id, dependsOnTaskID: task.id)
                    try TaskHierarchyValidator.validate(new, in: tasks)
                    try DependencyValidator.validateAdding(new, to: dependencies)
                }
                return TaskChoice(task: task, refusal: nil)
            } catch let error as DomainError {
                return TaskChoice(task: task, refusal: ErrorText.text(for: error))
            }
        }
    }

    func addWorkBlock(for task: TaskItem, from start: Date, to end: Date) async -> Bool {
        await change("Time added") {
            try await $0.create(
                ScheduledWorkBlock(taskID: task.id, projectID: task.projectID, title: task.title, startDate: start, endDate: end,
                                   createdAt: now.date, updatedAt: now.date),
                at: now
            )
        }
    }

    func move(_ block: ScheduledWorkBlock, from start: Date, to end: Date) async -> Bool {
        await change("Time changed") {
            try await $0.edit(ScheduledWorkBlock.self, [block.id], action: "workBlockMoved", at: now) {
                ($0.startDate, $0.endDate) = (start, end)
            }
        }
    }
}

// MARK: - Repetition

extension AppModel {
    private var engine: RecurrenceEngine {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = now.timeZone
        return RecurrenceEngine(calendar: calendar, firstWeekday: firstWeekday)
    }

    /// Of one area, or of all. Those that have ended come last.
    func routineRows(in area: UUID?) async -> [RoutineRow] {
        let routines = routines.filter { area == nil || $0.categoryID == area }
        let rows = await Self.rows(of: routines, engine, now)
        return rows.filter { !$0.isStopped } + rows.filter(\.isStopped)
    }

    private nonisolated static func rows(of routines: [Routine], _ engine: RecurrenceEngine, _ now: Moment) async -> [RoutineRow] {
        routines.map { row(of: $0, engine, now) }
    }

    private nonisolated static func row(of routine: Routine, _ engine: RecurrenceEngine, _ now: Moment) -> RoutineRow {
        let today = now.today, isPaused = routine.isPaused(on: today)
        let day = DateInterval(start: today.start(in: now.timeZone), end: today.adding(days: 1).start(in: now.timeZone))
        let streak = try? engine.currentStreak(for: routine, asOf: now.date)
        let versions = routine.schedule?.versions ?? []
        let plan = routine.schedule?.version(on: today)?.plan ?? versions.last { $0.plan != nil }?.plan
        return RoutineRow(
            routine: routine, streak: streak ?? 0, isPaused: isPaused,
            isStopped: !(routine.schedule?.repeats(onOrAfter: today) ?? false),
            openToday: ((try? engine.occurrences(for: routine, within: day)) ?? []).filter { !$0.isCompleted && day.contains($0.effectiveDate) },
            schedule: streak == nil ? nil : plan?.text
        )
    }

    /// Nil if it is gone.
    func routineDetails(_ id: UUID) async -> RoutineDetails? {
        let (engine, now) = (engine, now)
        return await reading(nil) { store in
            guard let routine = try await store.find(Routine.self, id)?.value, routine.deletedAt == nil else { return nil }
            return try await Self.details(of: routine, engine, now)
        }
    }

    private nonisolated static func details(of routine: Routine, _ engine: RecurrenceEngine, _ now: Moment) async throws -> RoutineDetails {
        let row = row(of: routine, engine, now), today = now.today, zone = now.timeZone
        guard row.schedule != nil else { return RoutineDetails(row: row, days: [], next: [], progress: nil) }
        let start = today.adding(days: -13).start(in: zone), dayStart = today.start(in: zone)
        let range = DateInterval(start: start, end: today.adding(days: 1).start(in: zone))
        var days = try engine.occurrences(for: routine, within: range).filter { range.start <= $0.effectiveDate && $0.effectiveDate < range.end }.map {
            RoutineDetails.Day(
                originalDay: $0.id.originalDay, date: $0.effectiveDate,
                state: $0.isCompleted ? .completed : $0.effectiveDate < dayStart ? .missed : .open
            )
        }
        // The engine leaves skipped ones out.
        for record in routine.exceptions where record.kind == .skipped {
            let time = routine.schedule?.version(on: record.originalDay)?.plan?.start ?? routine.start
            let date = (record.overrideStart ?? time.on(record.originalDay)).date(in: zone)
            if range.start <= date, date < range.end { days.append(.init(originalDay: record.originalDay, date: date, state: .skipped)) }
        }
        return RoutineDetails(
            row: row, days: days.sorted { $0.date > $1.date },
            next: try next(3, after: now.date, today: today, in: zone) { try engine.occurrences(for: routine, within: $0) },
            progress: try engine.seriesProgress(for: routine, asOf: now.date).last
        )
    }

    /// The next open occurrences. Looks further and further ahead, because a yearly one is far away and a daily one is not.
    private nonisolated static func next(
        _ count: Int, after date: Date, today: LocalDay, in zone: TimeZone, _ occurrences: (DateInterval) throws -> [RecurrenceOccurrence]
    ) throws -> [Date] {
        var found: [Date] = []
        for days in [31, 400, 1_500] {
            found = try occurrences(DateInterval(start: date, end: today.adding(days: days).start(in: zone)))
                .filter { !$0.isCompleted && $0.effectiveDate >= date }.map(\.effectiveDate).sorted()
            if found.count >= count { break }
        }
        return Array(found.prefix(count))
    }

    func addRoutine(_ title: String, area: UUID?, duration: TimeInterval?, _ draft: ScheduleDraft) async -> Bool {
        await change("Routine added") {
            let rule = draft.rule()
            try rule.validateForSaving()
            return try await $0.create(
                Routine(title: title, categoryID: area, recurrenceRule: rule, estimatedDuration: duration, start: draft.first,
                        createdAt: now.date, updatedAt: now.date),
                at: now
            )
        }
    }

    func edit(_ routine: Routine, _ text: String = "Changed", _ edit: @escaping @Sendable (inout Routine) throws -> Void) async -> Bool {
        await change(text) { try await $0.edit(Routine.self, [routine.id], action: "routineChanged", at: now, edit) }
    }

    /// - Parameter lastDay: Nil until you resume it.
    func pause(_ routine: Routine, through lastDay: LocalDay? = nil) async -> Bool {
        let now = now
        return await edit(routine, "Paused") { try $0.pause(from: now.today, through: lastDay, today: now.today, at: now.date) }
    }

    func resume(_ routine: Routine) async -> Bool {
        let now = now
        return await edit(routine, "Resumed") { try $0.resume(on: now.today, today: now.today, at: now.date) }
    }

    /// Of a routine or a repeating task. What was done stays.
    func stopRepeating(_ owner: RecordID) async -> Bool {
        let now = now
        return await onOwner(owner, "Repetition ended") {
            try $0.stopRepeating(today: now.today, at: now.date)
        } task: {
            try $0.stopRepeating(today: now.today, at: now.date)
        }
    }

    func startRepeating(_ task: TaskItem, _ draft: ScheduleDraft) async -> Bool {
        let date = now.date
        return await edit(task.id, "Repeats now") { try $0.startRepeating(draft.rule(), start: draft.first, at: date) }
    }

    // MARK: One occurrence

    /// For today and later. A past day needs `correction`.
    @discardableResult
    func act(_ action: PlanningActions.OccurrenceAction, on owner: RecordID, _ day: LocalDay) async -> Bool {
        let text = switch action {
        case .complete: "Completed"
        case .skip: "Skipped"
        case .undo: "Undone"
        case .move(let time): "Moved to \(time.text)"
        }
        return await change(text) {
            owner.kind == .routine
                ? try await $0.occurrence(action, of: Routine.self, owner.id, on: day, at: now)
                : try await $0.occurrence(action, of: TaskItem.self, owner.id, on: day, at: now)
        }
    }

    /// What changing a past day would do. Nil if it is refused; `problem` says why.
    func correction(_ action: PastAction, of owner: RecordID, on day: LocalDay) async -> Correction? {
        let (engine, now) = (engine, now)
        return await reading(nil) { store in
            if owner.kind == .routine {
                guard let item = try await store.find(Routine.self, owner.id) else { return nil }
                return .routine(try engine.proposeCorrection(of: item.value, asOf: now.date) { try Self.apply(action, to: &$0, day, now) }, item.version)
            }
            guard let item = try await store.find(TaskItem.self, owner.id) else { return nil }
            return .task(try engine.proposeCorrection(of: item.value, asOf: now.date) { try Self.apply(action, to: &$0, day, now) }, item.version)
        }
    }

    private nonisolated static func apply(
        _ action: PastAction, to item: inout some RepeatingItem, _ day: LocalDay, _ now: Moment
    ) throws -> ActivityLogEntry {
        switch action {
        case .complete(let date): try item.confirmPastCompletion(on: day, completedAt: date, today: now.today, at: now.date)
        case .skip: try item.confirmPastSkip(on: day, today: now.today, at: now.date)
        case .undo: try item.confirmPastUndo(on: day, today: now.today, at: now.date)
        case .move(let time): try item.confirmPastMove(on: day, to: time, today: now.today, at: now.date)
        }
    }

    /// After the user has seen the comparison and agreed.
    func save(_ correction: Correction) async -> Bool {
        await change("Corrected") {
            switch correction {
            case .routine(let value, let version): try await $0.save(value, basedOn: version)
            case .task(let value, let version): try await $0.save(value, basedOn: version)
            }
        }
    }

    // MARK: All future ones

    /// The schedule that is valid on `day`, or the last one before it.
    func plan(of owner: RecordID, on day: LocalDay) async -> RecurrencePlan? {
        await reading(nil) { store in
            let schedule = owner.kind == .routine
                ? try await store.find(Routine.self, owner.id)?.value.schedule : try await store.find(TaskItem.self, owner.id)?.value.schedule
            return schedule?.version(on: day)?.plan ?? schedule?.versions.last { $0.plan != nil }?.plan
        }
    }

    /// What a new schedule would do. Throws what the form has to say, such as another change that is already planned.
    func previewChange(of owner: RecordID, to draft: ScheduleDraft, replacingUpcoming: Bool) async throws -> ScheduleChange? {
        guard let store = store else { return nil }
        let (engine, now) = (engine, now)
        func compare<Item: RepeatingItem>(
            _ item: Item, _ preview: (Item, Item) throws -> RecurrenceChangePreview, _ occurrences: (Item, DateInterval) throws -> [RecurrenceOccurrence]
        ) throws -> ScheduleChange? {
            guard let begins = item.scheduleChangeStart(effectiveFrom: draft.first.day, today: now.today) else { return nil }
            var changed = item
            try Self.change(&changed, to: draft, begins.day, replacingUpcoming, now)
            let effect = try preview(item, changed)
            let start = max(now.date, begins.day.start(in: now.timeZone))
            return ScheduleChange(
                begins: begins,
                next: try Self.next(3, after: start, today: max(now.today, begins.day), in: now.timeZone) { try occurrences(changed, $0) },
                streakBefore: effect.before.streak, streakAfter: effect.after.streak, left: effect.after.series.last?.remaining
            )
        }
        if owner.kind == .routine {
            guard let item = try await store.find(Routine.self, owner.id)?.value else { return nil }
            return try compare(item) { try engine.preview(from: $0, to: $1, asOf: now.date) } _: { try engine.occurrences(for: $0, within: $1) }
        }
        guard let item = try await store.find(TaskItem.self, owner.id)?.value else { return nil }
        return try compare(item) { try engine.preview(from: $0, to: $1, asOf: now.date) } _: { try engine.occurrences(for: $0, within: $1) }
    }

    /// - Parameter begins: From the preview that the user saw.
    func changeSchedule(of owner: RecordID, to draft: ScheduleDraft, begins: LocalDay, replacingUpcoming: Bool) async -> Bool {
        let now = now
        return await onOwner(owner, "Schedule changed") {
            try Self.change(&$0, to: draft, begins, replacingUpcoming, now)
        } task: {
            try Self.change(&$0, to: draft, begins, replacingUpcoming, now)
        }
    }

    private nonisolated static func change(
        _ item: inout some RepeatingItem, to draft: ScheduleDraft, _ begins: LocalDay, _ replacingUpcoming: Bool, _ now: Moment
    ) throws {
        let rule = draft.rule(keepsLimit: true)
        try rule.validateForSaving()
        try item.changeSchedule(
            to: rule, start: draft.first.on(max(begins, draft.first.day)), effectiveFrom: begins, today: now.today,
            replacingUpcoming: replacingUpcoming, at: now.date
        )
    }

    private func onOwner(
        _ owner: RecordID, _ text: String, routine: @escaping @Sendable (inout Routine) throws -> Void,
        task: @escaping @Sendable (inout TaskItem) throws -> Void
    ) async -> Bool {
        await change(text) {
            owner.kind == .routine
                ? try await $0.edit(Routine.self, [owner.id], action: "routineScheduleChanged", at: now, routine)
                : try await $0.edit(TaskItem.self, [owner.id], action: "taskScheduleChanged", at: now, task)
        }
    }
}

// MARK: - Focus

extension AppModel {
    /// - Parameter taskID: Nil for a routine: a session can only belong to a task.
    func startFocus(on taskID: UUID?) async { await change("Focus started") { try await $0.startFocus(on: taskID, at: now) } }

    func focus(_ action: PlanningActions.FocusAction, _ session: FocusSession) async {
        let text = switch action {
        case .pause: "Focus paused"
        case .resume: "Focus resumed"
        case .finish: "Focus ended"
        case .extend: "Focus extended"
        }
        await change(text) { try await $0.focus(action, session.id, at: now) }
    }
}

// MARK: - Today

/// The ring in the header: how much of what today asks for is done. Each task counts once.
struct DayProgress: Equatable {
    let done: Int
    let total: Int

    init(_ today: Today) {
        var completed = Set(today.done.map(\.id)), open = Set(today.toDo.map(\.id))
        var occurrences = (done: 0, open: 0)
        for entry in today.schedule {
            switch entry {
            case .block(let block, let isDone): if let id = block.taskID { if isDone { completed.insert(id) } else { open.insert(id) } }
            case .occurrence(let row): if row.occurrence.isCompleted { occurrences.done += 1 } else { occurrences.open += 1 }
            case .event: break
            }
        }
        for item in today.overdue {
            switch item {
            case .task(let row): open.insert(row.id)
            case .occurrence: occurrences.open += 1
            }
        }
        done = completed.count + occurrences.done
        total = done + open.subtracting(completed).count + occurrences.open
    }
}
