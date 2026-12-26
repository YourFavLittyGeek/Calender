import Foundation
import Domain

public enum StoreError: Error, Equatable, Sendable {
    /// The record is not what the change was based on. `current` is nil if it no longer exists.
    case changedMeanwhile(RecordID, basedOn: Version?, current: Version?)
    case emptyChangeSet
    case repeatedRecord(RecordID)
    case alreadyApplied(UUID)
    /// `from` names a record that does not exist, or no longer would.
    case missingReference(from: RecordID, to: RecordID)
    case duplicateWorkingHours(Weekday)
    /// `from` would be outside Trash although the task or project it belongs to is in it.
    case belongsToTrash(from: RecordID, to: RecordID)
    case secondActiveFocusSession(UUID)
    /// Only things in Trash can be deleted permanently.
    case notInTrash(RecordID)
    case unknownHistoryEntry(UUID)
    case cannotUndo(UUID, UndoState)
    case unknownProposal(UUID)
    case proposalAlreadyDecided(UUID)
    case proposalExpired(UUID)
    case notInProposal(RecordID)
}

/// Where the app reads and writes. The app uses `Packages/Persistence`, tests and previews `InMemoryStore`.
///
/// - Writing happens only through change sets, each of them all or nothing. Every implementation applies `StoreRules`
///   within the same transaction, so that two changes at the same time cannot break a rule together.
/// - No function returns everything: lists come in pages.
/// - No function reads the clock or the device's time zone. Callers pass both.
public protocol PlanningRepository: Sendable {
    // Reading
    func record(_ id: RecordID) async throws -> Versioned<Record>?
    func records(_ query: RecordQuery, after cursor: PageCursor?, limit: Int) async throws -> Page<Record>
    /// How many tasks are `TaskItem.isUnorganized` and have no work block outside Trash.
    func unorganizedTaskCount() async throws -> Int

    // Writing
    @discardableResult
    func apply(_ changeSet: ChangeSet) async throws -> HistoryEntry
    /// Returns everything in the entry to exactly how it was, if nothing in it was changed since.
    @discardableResult
    func undo(_ entryID: UUID, at date: Date) async throws -> HistoryEntry
    /// Deletes things in Trash for good, with their values in the history and every proposal about them. Cannot be undone.
    /// What only makes sense with them, such as a dependency, goes too. Other things lose the link.
    @discardableResult
    func deletePermanently(_ ids: Set<RecordID>, by actor: ActivityActor, at date: Date) async throws -> HistoryEntry

    // History, newest first
    func history(of id: RecordID?, before version: Version?, limit: Int) async throws -> [HistoryEntry]
    func undoState(of entryID: UUID) async throws -> UndoState
    /// Forgets older entries. The records themselves do not change.
    func removeHistory(before date: Date) async throws

    // Proposals, oldest first
    func propose(_ proposal: Proposal) async throws
    func proposal(_ id: UUID) async throws -> Proposal?
    func waitingProposals(at date: Date, limit: Int) async throws -> [Proposal]
    /// Applies the chosen parts and marks the proposal as approved, together.
    @discardableResult
    func approve(_ proposalID: UUID, only ids: Set<RecordID>, at date: Date) async throws -> HistoryEntry
    func decline(_ proposalID: UUID) async throws

    /// The records of every change made after this call. A screen reads again what it shows.
    func changes() async -> AsyncStream<Set<RecordID>>
}

public extension PlanningRepository {
    func find<Value: Storable>(_ type: Value.Type, _ id: UUID) async throws -> Versioned<Value>? {
        guard let found = try await record(RecordID(Value.kind, id)), let value = Value(found.value) else { return nil }
        return Versioned(value, found.version)
    }

    func page<Value: Storable>(
        _ type: Value.Type, _ query: RecordQuery, after cursor: PageCursor? = nil, limit: Int = Page<Value>.defaultLimit
    ) async throws -> Page<Value> {
        let page = try await records(query, after: cursor, limit: limit)
        return Page(items: page.items.compactMap { item in Value(item.value).map { Versioned($0, item.version) } }, next: page.next)
    }

    /// Approves the whole proposal.
    @discardableResult
    func approve(_ proposalID: UUID, at date: Date) async throws -> HistoryEntry {
        guard let proposal = try await proposal(proposalID) else { throw StoreError.unknownProposal(proposalID) }
        return try await approve(proposalID, only: Set(proposal.edits.map(\.id)), at: date)
    }
}

// MARK: - Queries

/// Where something is in its life. Trash wins: an archived task in Trash is only in Trash.
public enum Place: String, CaseIterable, Sendable {
    case current, archive, trash

    public init(archivedAt: Date?, deletedAt: Date?) {
        self = deletedAt != nil ? .trash : archivedAt != nil ? .archive : .current
    }
}

/// Every condition that is set must hold. For what screens show, see `PlanningLists`.
public struct TaskFilter: Equatable, Sendable {
    public enum Link: Equatable, Sendable {
        case any
        case none
        case to(UUID)
        case toAny(Set<UUID>)

        func matches(_ id: UUID?) -> Bool {
            switch self {
            case .any: true
            case .none: id == nil
            case .to(let wanted): id == wanted
            case .toAny(let wanted): id.map(wanted.contains) ?? false
            }
        }
    }

    public var place: Place
    public var statuses: Set<TaskStatus>
    public var category: Link
    public var project: Link
    public var parent: Link
    public var plannedDays: ClosedRange<LocalDay>?
    /// Canonical tags the task must all carry (AND, not OR). Empty means any. A value that cannot be a tag is
    /// kept as typed, lower-cased, so it matches nothing instead of silently widening the filter.
    public var tags: Set<String>

    public init(
        place: Place = .current, statuses: Set<TaskStatus> = Set(TaskStatus.allCases), category: Link = .any,
        project: Link = .any, parent: Link = .any, plannedDays: ClosedRange<LocalDay>? = nil, tags: Set<String> = []
    ) {
        self.place = place
        self.statuses = statuses
        self.category = category
        self.project = project
        self.parent = parent
        self.plannedDays = plannedDays
        self.tags = Set(tags.map { TaskItem.normalizedTag($0) ?? $0.lowercased() })
    }

    public func matches(_ task: TaskItem) -> Bool {
        place == Place(archivedAt: task.archivedAt, deletedAt: task.deletedAt)
            && statuses.contains(task.status)
            && category.matches(task.categoryID) && project.matches(task.projectID) && parent.matches(task.parentTaskID)
            && (plannedDays.map { days in task.plannedDay.map(days.contains) ?? false } ?? true)
            && tags.isSubset(of: Set(task.tags))
    }
}

public extension TaskItem {
    /// The earliest moment at which the planned day or the deadline of an open task begins, wherever you are. The distant
    /// past if it repeats. Nil without any of them, and for a completed task.
    var mattersFrom: Date? {
        func start(_ day: LocalDay) -> Date { day.start(in: .gmt) - 86_400 }
        if isCompleted { return nil }
        if schedule != nil { return .distantPast }
        let due = deadline.map { deadline in
            switch deadline.due {
            case .moment(let date): date
            case .day(let day): start(day)
            }
        }
        return [due, plannedDay.map(start)].compactMap { $0 }.min()
    }

    /// Open, current, and without project, category, parent, deadline, planned day and repetition.
    var isUnorganized: Bool {
        !isCompleted && archivedAt == nil && deletedAt == nil && projectID == nil && categoryID == nil && parentTaskID == nil
            && mattersFrom == nil
    }
}

/// Each query returns one kind of record, in a fixed order. Only `tasks`, `projects`, `routines` and `categories` can show
/// what is in Trash; the others leave it out.
public enum RecordQuery: Equatable, Sendable {
    /// By `sortOrder`.
    case tasks(TaskFilter)
    /// Current ones whose `mattersFrom` is earlier. By `sortOrder`.
    case openTasks(mattersBefore: Date)
    /// Current ones, from the start of the interval until before its end. By `sortOrder`.
    case tasksCompleted(DateInterval)
    /// Those of these tasks that are not in Trash. By `sortOrder`.
    case tasksWithIDs(Set<UUID>)
    /// Oldest first.
    case projects(Place)
    /// By `sortOrder`.
    case milestones(projectID: UUID)
    /// Oldest first. Routines have no archive.
    case routines(Place)
    /// By `sortOrder`. Categories have no archive.
    case categories(Place)
    /// What a task depends on, and what depends on it.
    case dependencies(taskID: UUID)
    /// What these tasks depend on.
    case dependenciesOf(Set<UUID>)
    case allDependencies
    /// By start. Those that share time with the interval, not only touch it.
    case workBlocks(DateInterval)
    case workBlocksOfTask(UUID)
    case workBlocksOfTasks(Set<UUID>)
    /// Those that name the project itself.
    case workBlocksOfProject(UUID)
    /// By start. All-day events take up their days in this time zone.
    case events(DateInterval, TimeZone)
    /// Sunday to Saturday.
    case workingHours
    case reminders(targetID: UUID)
    /// Also those that are switched off.
    case allReminders
    /// Newest deletion first.
    case trash
    /// Oldest first.
    case focusSessions(taskID: UUID)
    case activeFocusSessions

    /// Position of `record` in the result, or nil if it does not belong to it.
    public func position(of record: Record) throws -> Double? {
        func overlaps(_ interval: DateInterval, _ range: DateInterval) -> Bool {
            interval.start < range.end && interval.end > range.start
        }
        switch (self, record) {
        case (.tasks(let filter), .task(let task)):
            return filter.matches(task) ? Double(task.sortOrder) : nil
        case (.openTasks(let date), .task(let task)):
            let isCurrent = task.archivedAt == nil && task.deletedAt == nil
            return isCurrent && task.mattersFrom.map { $0 < date } ?? false ? Double(task.sortOrder) : nil
        case (.tasksCompleted(let range), .task(let task)):
            let isCurrent = task.archivedAt == nil && task.deletedAt == nil
            return isCurrent && task.isCompleted && task.completedAt.map { $0 >= range.start && $0 < range.end } ?? false
                ? Double(task.sortOrder) : nil
        case (.tasksWithIDs(let ids), .task(let task)):
            return task.deletedAt == nil && ids.contains(task.id) ? Double(task.sortOrder) : nil
        case (.projects(let place), .project(let project)):
            return place == Place(archivedAt: project.archivedAt, deletedAt: project.deletedAt)
                ? project.createdAt.timeIntervalSinceReferenceDate : nil
        case (.milestones(let projectID), .milestone(let milestone)):
            return milestone.projectID == projectID && milestone.deletedAt == nil ? Double(milestone.sortOrder) : nil
        case (.routines(let place), .routine(let routine)):
            return place == Place(archivedAt: nil, deletedAt: routine.deletedAt)
                ? routine.createdAt.timeIntervalSinceReferenceDate : nil
        case (.categories(let place), .category(let category)):
            return place == Place(archivedAt: nil, deletedAt: category.deletedAt) ? Double(category.sortOrder) : nil
        case (.dependencies(let taskID), .dependency(let dependency)):
            return dependency.taskID == taskID || dependency.dependsOnTaskID == taskID
                ? dependency.createdAt.timeIntervalSinceReferenceDate : nil
        case (.dependenciesOf(let ids), .dependency(let dependency)):
            return ids.contains(dependency.taskID) ? dependency.createdAt.timeIntervalSinceReferenceDate : nil
        case (.allDependencies, .dependency(let dependency)):
            return dependency.createdAt.timeIntervalSinceReferenceDate
        case (.workBlocks(let range), .workBlock(let block)):
            return try block.deletedAt == nil && overlaps(block.interval(), range)
                ? block.startDate.timeIntervalSinceReferenceDate : nil
        case (.workBlocksOfTask(let taskID), .workBlock(let block)):
            return block.deletedAt == nil && block.taskID == taskID
                ? block.startDate.timeIntervalSinceReferenceDate : nil
        case (.workBlocksOfTasks(let ids), .workBlock(let block)):
            return block.deletedAt == nil && block.taskID.map(ids.contains) ?? false
                ? block.startDate.timeIntervalSinceReferenceDate : nil
        case (.workBlocksOfProject(let projectID), .workBlock(let block)):
            return block.deletedAt == nil && block.projectID == projectID
                ? block.startDate.timeIntervalSinceReferenceDate : nil
        case (.trash, .trashEntry(let entry)):
            return -entry.deletedAt.timeIntervalSinceReferenceDate
        case (.focusSessions(let taskID), .focusSession(let session)):
            return session.taskID == taskID ? session.startedAt.timeIntervalSinceReferenceDate : nil
        case (.activeFocusSessions, .focusSession(let session)):
            return session.isActive ? session.startedAt.timeIntervalSinceReferenceDate : nil
        case (.events(let range, let timeZone), .event(let event)):
            let interval = try event.interval(in: timeZone)
            return event.syncState != .deletedRemotely && overlaps(interval, range)
                ? interval.start.timeIntervalSinceReferenceDate : nil
        case (.workingHours, .workingHours(let rule)):
            return Double(rule.weekday.rawValue)
        case (.reminders(let targetID), .reminder(let reminder)):
            return reminder.targetID == targetID ? reminder.createdAt.timeIntervalSinceReferenceDate : nil
        case (.allReminders, .reminder(let reminder)):
            return reminder.createdAt.timeIntervalSinceReferenceDate
        default:
            return nil
        }
    }
}

/// The last place on a page. The next page begins after it, so nothing is skipped or repeated when other records come and
/// go in between.
public struct PageCursor: Equatable, Sendable {
    public let position: Double
    public let id: UUID

    public init(position: Double, id: UUID) {
        self.position = position
        self.id = id
    }

    public func isBefore(position: Double, id: UUID) -> Bool {
        (self.position, self.id.uuidString) < (position, id.uuidString)
    }
}

public struct Page<Value: Equatable & Sendable>: Equatable, Sendable {
    public static var defaultLimit: Int { 50 }
    /// Larger limits are lowered to this.
    public static var maximumLimit: Int { 200 }

    public let items: [Versioned<Value>]
    /// Nil on the last page.
    public let next: PageCursor?

    public init(items: [Versioned<Value>], next: PageCursor?) {
        self.items = items
        self.next = next
    }
}
