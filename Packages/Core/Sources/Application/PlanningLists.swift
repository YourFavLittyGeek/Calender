import Foundation
import Domain
import RecurrenceEngine
import SchedulingEngine

/// A task with what its row shows.
public struct TaskRow: Identifiable, Equatable, Sendable {
    public let item: Versioned<TaskItem>
    /// The earliest work block that has not ended.
    public let nextBlock: ScheduledWorkBlock?
    /// Open tasks it depends on. Empty means ready.
    public let waitingFor: [TaskItem]
    /// Direct ones, without those in the archive.
    public let subtaskCount: Int
    public let completedSubtaskCount: Int

    public var task: TaskItem { item.value }
    public var id: UUID { task.id }
}

/// One occurrence of a routine or repeating task. Act on it with `PlanningActions.occurrence`, and in Overdue with
/// `RecurrenceEngine.proposeCorrection`.
public struct OccurrenceRow: Identifiable, Equatable, Sendable {
    /// A routine or a task.
    public let owner: RecordID
    public let title: String
    public let estimatedDuration: TimeInterval?
    public let occurrence: RecurrenceOccurrence

    public var id: OccurrenceID { occurrence.id }
}

public struct Today: Equatable, Sendable {
    public enum Overdue: Equatable, Sendable {
        case task(TaskRow)
        /// Of a repeating task. A missed routine is not overdue: it only ends the streak.
        case occurrence(OccurrenceRow)
    }

    public enum Entry: Equatable, Sendable {
        case event(CalendarEventSnapshot)
        case block(ScheduledWorkBlock, isDone: Bool)
        case occurrence(OccurrenceRow)
    }

    public struct Workload: Equatable, Sendable {
        /// Work blocks still ahead today, and estimates of open tasks for today and overdue ones without a block today.
        /// Two blocks at the same time count twice.
        public internal(set) var planned: TimeInterval = 0
        /// Working time left today outside busy events. Nil if no working hours are set.
        public internal(set) var available: TimeInterval?
        /// Tasks that `planned` cannot include.
        public internal(set) var withoutEstimate = 0
        /// Negative if the day is too full.
        public var free: TimeInterval? { available.map { $0 - planned } }
    }

    public internal(set) var workload = Workload()
    public internal(set) var inboxCount = 0
    /// Hard deadlines first, then the oldest. An occurrence counts as soft.
    public internal(set) var overdue: [Overdue] = []
    /// The whole day, by time.
    public internal(set) var schedule: [Entry] = []
    /// Due today, or planned for today or earlier, without a work block today. By priority, then manual order.
    public internal(set) var toDo: [TaskRow] = []
    /// Deadlines in the seven days after today, unless listed above.
    public internal(set) var comingUp: [TaskRow] = []
    /// From midnight until the same time tomorrow.
    public internal(set) var tomorrow: [Entry] = []
    /// Tasks completed today, latest first.
    public internal(set) var done: [TaskRow] = []
    /// Repetition that this version cannot calculate, such as a custom rule. Say so instead of hiding it.
    public internal(set) var unreadable: [RecordID] = []
}

public struct TaskListOptions: Equatable, Sendable {
    public enum Grouping: String, CaseIterable, Sendable { case none, priority, plannedDay, deadline, status, project, category }
    public enum Sorting: String, CaseIterable, Sendable { case manual, priority, plannedDay, deadline, created, title }

    /// Conditions combine with "and", the values of one with "or". Nil means any.
    public struct Filter: Equatable, Sendable {
        public var priorities: Set<Priority>?
        public var statuses: Set<TaskStatus>?
        /// A nil in the set stands for tasks without one.
        public var categories: Set<UUID?>?
        public var projects: Set<UUID?>?
        public var plannedDays: ClosedRange<LocalDay>?
        public var deadlineDays: ClosedRange<LocalDay>?
        public var isOverdue: Bool?
        public var hasDeadline: Bool?
        /// Has a work block that has not ended.
        public var isScheduled: Bool?
        public var isBlocked: Bool?
        public var hasEstimate: Bool?
        public var isSensitive: Bool?

        public init() {}
    }

    public var filter = Filter()
    public var grouping = Grouping.none
    /// Equal tasks keep their manual order. Those without a value come last.
    public var sorting = Sorting.manual
    public var showsCompleted = true
    public var showsSubtasks = true

    public init() {}
}

public struct TaskList: Equatable, Sendable {
    public enum GroupKey: Hashable, Sendable {
        case all
        case priority(Priority)
        case day(LocalDay?)
        case status(TaskStatus)
        case project(UUID?)
        case category(UUID?)
    }

    public struct Group: Equatable, Sendable {
        public let key: GroupKey
        /// Completed ones at the end.
        public let rows: [TaskRow]
    }

    /// Without empty ones.
    public let groups: [Group]
    /// Tasks that only the filter keeps away, so that a list never looks empty without a reason.
    public let hiddenByFilter: Int
}

/// The lists that screens show. Reads only. To stay current, read again after `PlanningRepository.changes()`.
public struct PlanningLists: Sendable {
    let store: any PlanningRepository
    private let firstWeekday: Weekday

    public init(_ store: any PlanningRepository, firstWeekday: Weekday = .monday) {
        self.store = store
        self.firstWeekday = firstWeekday
    }

    // MARK: Inbox

    /// Open tasks without project, category, deadline, planned day, work block or repetition, newest first. Subtasks stay
    /// with their parent.
    public func inbox(at now: Moment) async throws -> [TaskRow] {
        try await TaskContext.everything(in: store, now).inbox()
    }

    // MARK: Today

    public func today(at now: Moment) async throws -> Today {
        try await today(at: now, from: .forToday(in: store, now))
    }

    /// Of all tasks in `context`, uses only those that belong to today.
    func today(at now: Moment, from context: TaskContext) async throws -> Today {
        let today = now.today, dayStart = today.start(in: now.timeZone), dayEnd = today.adding(days: 1).start(in: now.timeZone)
        // The same time on the clock, also when the clocks change.
        let horizon = max(dayEnd, LocalDateTime(now.date, in: now.timeZone).on(today.adding(days: 1)).date(in: now.timeZone))
        let wholeRange = DateInterval(start: dayStart, end: horizon)
        let events = try await store.all(CalendarEventSnapshot.self, .events(wholeRange, now.timeZone)).map(\.value)
        let blocks = try await store.all(ScheduledWorkBlock.self, .workBlocks(wholeRange)).map(\.value)
        let completed = try await context.completed(among: Set(blocks.compactMap(\.taskID)), in: store)
        func isDone(_ block: ScheduledWorkBlock) -> Bool { block.taskID.map(completed.contains) ?? false }

        var result = Today()
        result.inboxCount = try await context.inboxCount(in: store)

        // Occurrences
        let engine = RecurrenceEngine(calendar: now.calendar, firstWeekday: firstWeekday)
        var occurrences: [OccurrenceRow] = []
        var openTaskOccurrences: [OccurrenceRow] = []
        for routine in try await store.all(Routine.self, .routines(.current)).map(\.value) {
            do {
                occurrences += try engine.occurrences(for: routine, within: wholeRange).map {
                    OccurrenceRow(owner: routine.recordID, title: routine.title, estimatedDuration: routine.estimatedDuration, occurrence: $0)
                }
            } catch { result.unreadable.append(routine.recordID) }
        }
        for task in context.rows.map(\.task) where task.schedule != nil && !task.isCompleted {
            do {
                let all = try engine.occurrences(for: task, within: DateInterval(start: .distantPast, end: horizon)).map {
                    OccurrenceRow(owner: task.recordID, title: task.title, estimatedDuration: task.estimatedDuration, occurrence: $0)
                }
                occurrences += all.filter { $0.occurrence.effectiveDate >= dayStart }
                openTaskOccurrences += all.filter { $0.occurrence.effectiveDate < dayEnd && !$0.occurrence.isCompleted }
            } catch { result.unreadable.append(task.recordID) }
        }

        // Schedule and tomorrow
        var entries: [(start: Date, title: String, entry: Today.Entry)] = try events.map {
            (try $0.interval(in: now.timeZone).start, $0.title, .event($0))
        }
        entries += blocks.map { ($0.startDate, $0.title, .block($0, isDone: isDone($0))) }
        entries += occurrences.map { ($0.occurrence.effectiveDate, $0.title, .occurrence($0)) }
        entries.sort { ($0.start, $0.title) < ($1.start, $1.title) }
        result.schedule = entries.filter { $0.start < dayEnd }.map(\.entry)
        result.tomorrow = entries.filter { $0.start >= dayEnd && $0.start < horizon }.map(\.entry)

        // Tasks. A repeating one is represented by its occurrences.
        let tasksWithBlockToday = Set(blocks.filter { $0.startDate < dayEnd }.compactMap(\.taskID))
        let soon = today.adding(days: 1)...today.adding(days: 7)
        var overdue: [(isHard: Bool, date: Date, entry: Today.Overdue)] = []
        for row in context.rows where !row.task.isCompleted && !context.isRepeating(row.task) {
            let task = row.task, dueDay = task.deadline?.day(in: now.timeZone)
            if let deadline = task.deadline, deadline.isOverdue(asOf: now.date, in: now.timeZone) {
                overdue.append((deadline.isHard, deadline.end(in: now.timeZone), .task(row)))
            } else if dueDay == today || (task.plannedDay.map { $0 <= today } ?? false) {
                if !tasksWithBlockToday.contains(task.id) { result.toDo.append(row) }
            } else if let dueDay, soon.contains(dueDay) {
                result.comingUp.append(row)
            }
        }
        let missed = openTaskOccurrences.filter { $0.occurrence.effectiveDate < dayStart }
        overdue += missed.map { (false, $0.occurrence.effectiveDate, .occurrence($0)) }
        result.overdue = overdue.enumerated().sorted {
            ($0.element.isHard ? 0 : 1, $0.element.date, $0.offset) < ($1.element.isHard ? 0 : 1, $1.element.date, $1.offset)
        }.map(\.element.entry)
        result.toDo = TaskContext.sort(result.toDo, by: .priority, now)
        result.comingUp = TaskContext.sort(result.comingUp, by: .deadline, now)
        result.done = context.rows.filter { $0.task.completedAt.map { $0 >= dayStart && $0 < dayEnd } ?? false && $0.task.isCompleted }
            .sorted { $0.task.completedAt! > $1.task.completedAt! }

        // Workload
        let rest = DateInterval(start: now.date, end: dayEnd)
        for block in blocks where !isDone(block) {
            result.workload.planned += try block.interval().intersection(with: rest)?.duration ?? 0
        }
        var estimates = result.toDo.map(\.task.estimatedDuration)
        for case .task(let row) in result.overdue where !tasksWithBlockToday.contains(row.id) { estimates.append(row.task.estimatedDuration) }
        estimates += openTaskOccurrences.filter { !tasksWithBlockToday.contains($0.owner.id) }.map(\.estimatedDuration)
        result.workload.planned += estimates.reduce(0) { $0 + ($1 ?? 0) }
        result.workload.withoutEstimate = estimates.filter { $0 == nil }.count
        let hours = try await store.all(WorkingHoursRule.self, .workingHours).map(\.value)
        if !hours.isEmpty {
            result.workload.available = try SchedulingEngine(calendar: now.calendar)
                .availableSlots(within: rest, workingHours: hours, events: events, workBlocks: [])
                .reduce(0) { $0 + $1.duration }
        }
        return result
    }

    // MARK: Lists

    /// One page of these tasks in manual order, with what their rows show. For lists that can be long.
    public func rows(
        _ filter: TaskFilter, after cursor: PageCursor? = nil, limit: Int = Page<TaskItem>.defaultLimit, at now: Moment
    ) async throws -> (rows: [TaskRow], next: PageCursor?) {
        let page = try await store.page(TaskItem.self, .tasks(filter), after: cursor, limit: limit)
        return (try await TaskContext.about(page.items, in: store, now).rows, page.next)
    }

    /// All tasks outside Archive and Trash. Reads every one of them.
    public func tasks(_ options: TaskListOptions = TaskListOptions(), at now: Moment) async throws -> TaskList {
        let context = try await TaskContext.everything(in: store, now)
        let all = context.rows.filter {
            (options.showsCompleted || !$0.task.isCompleted) && (options.showsSubtasks || $0.task.parentTaskID == nil)
        }
        let shown = all.filter { options.filter.matches($0, now) }
        let sorted = TaskContext.sort(shown, by: options.sorting, now)
        let rows = sorted.filter { !$0.task.isCompleted } + sorted.filter(\.task.isCompleted)

        var groups: [TaskList.GroupKey: [TaskRow]] = [:]
        for row in rows { groups[options.grouping.key(of: row.task, now), default: []].append(row) }
        var places: [UUID: Int] = [:]
        switch options.grouping {
        case .project: for (index, item) in try await store.all(Project.self, .projects(.current)).enumerated() { places[item.value.id] = index }
        case .category: for (index, item) in try await store.all(Domain.Category.self, .categories(.current)).enumerated() { places[item.value.id] = index }
        default: break
        }
        let ordered = groups.sorted { $0.key.place(places) < $1.key.place(places) }
        return TaskList(groups: ordered.map { .init(key: $0.key, rows: $0.value) }, hiddenByFilter: all.count - shown.count)
    }
}

// MARK: - Details

extension Moment {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension PlanningRepository {
    /// Every page of a query.
    func all<Value: Storable>(_ type: Value.Type, _ query: RecordQuery) async throws -> [Versioned<Value>] {
        var items: [Versioned<Value>] = []
        var cursor: PageCursor?
        repeat {
            let page = try await page(type, query, after: cursor, limit: Page<Value>.maximumLimit)
            items += page.items
            cursor = page.next
        } while cursor != nil
        return items
    }
}

private extension Deadline {
    func day(in timeZone: TimeZone) -> LocalDay {
        switch due {
        case .moment(let date): LocalDay(containing: date, in: timeZone)
        case .day(let day): day
        }
    }

    /// The moment from which it is overdue.
    func end(in timeZone: TimeZone) -> Date {
        switch due {
        case .moment(let date): date
        case .day(let day): day.adding(days: 1).start(in: timeZone)
        }
    }
}

/// Tasks outside Archive and Trash, with what belongs to their rows, read once for a whole list.
struct TaskContext {
    let now: Moment
    /// In manual order.
    let rows: [TaskRow]
    private let taskIDsWithBlock: Set<UUID>

    /// All of them.
    static func everything(in store: any PlanningRepository, _ now: Moment) async throws -> TaskContext {
        let tasks = try await store.all(TaskItem.self, .tasks(TaskFilter()))
        // An open task in the archive still blocks others.
        let archivedOpen = try await store.all(TaskItem.self, .tasks(TaskFilter(place: .archive, statuses: [.todo, .inProgress])))
        return TaskContext(
            now, tasks, others: archivedOpen, subtasks: tasks,
            blocks: try await store.all(ScheduledWorkBlock.self, .workBlocks(DateInterval(start: .distantPast, end: .distantFuture))),
            dependencies: try await store.all(TaskDependency.self, .allDependencies)
        )
    }

    /// Those that `PlanningLists.today` can show: a few of many. All open ones that repeat are among them.
    static func forToday(in store: any PlanningRepository, _ now: Moment) async throws -> TaskContext {
        let today = now.today, zone = now.timeZone
        let day = DateInterval(start: today.start(in: zone), end: today.adding(days: 1).start(in: zone))
        // Deadlines of the next seven days are the furthest that is shown.
        let tasks = try await store.all(TaskItem.self, .openTasks(mattersBefore: today.adding(days: 8).start(in: zone)))
            + store.all(TaskItem.self, .tasksCompleted(day))
        return try await about(tasks, in: store, now)
    }

    /// Only these tasks.
    static func about(_ tasks: [Versioned<TaskItem>], in store: any PlanningRepository, _ now: Moment) async throws -> TaskContext {
        let ids = Set(tasks.map(\.value.id))
        let dependencies = try await store.all(TaskDependency.self, .dependenciesOf(ids))
        return TaskContext(
            now, tasks, others: try await store.all(TaskItem.self, .tasksWithIDs(Set(dependencies.map(\.value.dependsOnTaskID)))),
            subtasks: try await store.all(TaskItem.self, .tasks(TaskFilter(parent: .toAny(ids)))),
            blocks: try await store.all(ScheduledWorkBlock.self, .workBlocksOfTasks(ids)), dependencies: dependencies
        )
    }

    private init(
        _ now: Moment, _ tasks: [Versioned<TaskItem>], others: [Versioned<TaskItem>], subtasks: [Versioned<TaskItem>],
        blocks: [Versioned<ScheduledWorkBlock>], dependencies: [Versioned<TaskDependency>]
    ) {
        self.now = now
        var open: [UUID: TaskItem] = [:]
        for task in tasks + others where !task.value.isCompleted { open[task.value.id] = task.value }
        var next: [UUID: ScheduledWorkBlock] = [:]
        for block in blocks.map(\.value) where block.endDate > now.date { if let id = block.taskID, next[id] == nil { next[id] = block } }
        var waitingFor: [UUID: [TaskItem]] = [:]
        for dependency in dependencies.map(\.value) {
            if let other = open[dependency.dependsOnTaskID] { waitingFor[dependency.taskID, default: []].append(other) }
        }
        let children = Dictionary(grouping: subtasks.map(\.value).filter { $0.parentTaskID != nil }) { $0.parentTaskID! }
        rows = tasks.map { item in
            let children = children[item.value.id] ?? []
            return TaskRow(
                item: item, nextBlock: next[item.value.id], waitingFor: waitingFor[item.value.id] ?? [],
                subtaskCount: children.count, completedSubtaskCount: children.filter(\.isCompleted).count
            )
        }
        taskIDsWithBlock = Set(blocks.compactMap(\.value.taskID))
    }

    func completed(among ids: Set<UUID>, in store: any PlanningRepository) async throws -> Set<UUID> {
        let tasks = try await store.all(TaskItem.self, .tasksWithIDs(ids)).map(\.value)
        return Set(tasks.filter { $0.isCompleted && $0.archivedAt == nil }.map(\.id))
    }

    /// As many as `inbox` returns for all tasks. The store cannot tell whether a repetition has ended.
    func inboxCount(in store: any PlanningRepository) async throws -> Int {
        try await store.unorganizedTaskCount() + inbox().filter { $0.task.schedule != nil }.count
    }

    /// After its last occurrence, a task is an ordinary one again.
    func isRepeating(_ task: TaskItem) -> Bool { task.schedule?.repeats(onOrAfter: now.today) ?? false }

    func inbox() -> [TaskRow] {
        rows.filter { row in
            let task = row.task
            return !task.isCompleted && task.parentTaskID == nil && task.projectID == nil && task.categoryID == nil
                && task.deadline == nil && task.plannedDay == nil && !taskIDsWithBlock.contains(task.id) && !isRepeating(task)
        }.sorted { ($0.task.createdAt, $0.task.sortOrder) > ($1.task.createdAt, $1.task.sortOrder) }
    }

    /// Keeps the order of equal rows.
    static func sort(_ rows: [TaskRow], by sorting: TaskListOptions.Sorting, _ now: Moment) -> [TaskRow] {
        func stable<Key: Comparable>(_ key: (TaskItem) -> Key?) -> [TaskRow] {
            rows.map { (key($0.task), $0) }.enumerated().sorted { a, b in
                switch (a.element.0, b.element.0) {
                case (let x?, let y?) where x != y: x < y
                case (.some, nil): true
                case (nil, .some): false
                default: a.offset < b.offset
                }
            }.map(\.element.1)
        }
        return switch sorting {
        case .manual: rows
        case .priority: stable { -$0.priority.rawValue }
        case .plannedDay: stable(\.plannedDay)
        case .deadline: stable { $0.deadline?.end(in: now.timeZone) }
        case .created: stable(\.createdAt)
        case .title: stable { TitleOrder(title: $0.title) }
        }
    }
}

private struct TitleOrder: Comparable {
    let title: String

    private func compare(_ other: Self) -> ComparisonResult {
        title.compare(other.title, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.compare(rhs) == .orderedSame }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.compare(rhs) == .orderedAscending }
}

private extension TaskListOptions.Filter {
    func matches(_ row: TaskRow, _ now: Moment) -> Bool {
        func holds(_ wanted: Bool?, _ value: Bool) -> Bool { wanted.map { $0 == value } ?? true }
        func within(_ days: ClosedRange<LocalDay>?, _ day: LocalDay?) -> Bool {
            days.map { days in day.map(days.contains) ?? false } ?? true
        }
        let task = row.task
        return priorities?.contains(task.priority) ?? true && statuses?.contains(task.status) ?? true
            && categories?.contains(task.categoryID) ?? true && projects?.contains(task.projectID) ?? true
            && within(plannedDays, task.plannedDay) && within(deadlineDays, task.deadline?.day(in: now.timeZone))
            && holds(isOverdue, task.isOverdue(asOf: now.date, in: now.timeZone)) && holds(hasDeadline, task.deadline != nil)
            && holds(isScheduled, row.nextBlock != nil) && holds(isBlocked, !row.waitingFor.isEmpty)
            && holds(hasEstimate, task.estimatedDuration != nil) && holds(isSensitive, task.sensitivity == .sensitive)
    }
}

private extension TaskListOptions.Grouping {
    func key(of task: TaskItem, _ now: Moment) -> TaskList.GroupKey {
        switch self {
        case .none: .all
        case .priority: .priority(task.priority)
        case .plannedDay: .day(task.plannedDay)
        case .deadline: .day(task.deadline?.day(in: now.timeZone))
        case .status: .status(task.status)
        case .project: .project(task.projectID)
        case .category: .category(task.categoryID)
        }
    }
}

private extension TaskList.GroupKey {
    /// Highest priority first, earliest day first, and "none" at the end.
    func place(_ places: [UUID: Int]) -> Int {
        switch self {
        case .all: 0
        case .priority(let priority): -priority.rawValue
        case .day(let day): day?.daysSinceEpoch ?? .max
        case .status(let status): TaskStatus.allCases.firstIndex(of: status)!
        // A project in the archive or a category in Trash comes just before "none".
        case .project(let id), .category(let id): id.map { places[$0] ?? .max - 1 } ?? .max
        }
    }
}
