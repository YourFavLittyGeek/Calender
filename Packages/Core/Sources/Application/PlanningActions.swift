import Foundation
import Domain
import RecurrenceEngine

/// Now, where the user is. Passed in, because nothing here reads the clock or the device's time zone.
public struct Moment: Equatable, Sendable {
    public let date: Date
    public let timeZone: TimeZone

    public init(_ date: Date, in timeZone: TimeZone) {
        self.date = date
        self.timeZone = timeZone
    }

    public var today: LocalDay { LocalDay(containing: date, in: timeZone) }
}

public enum ActionError: Error, Equatable, Sendable {
    case notFound(RecordID)
    case notRepeating(RecordID)
    /// These would have to be completed before archiving.
    case notCompleted(Set<UUID>)
    /// Several items were to be changed, and these cannot be. Nothing was changed.
    case someFailed([UUID: DomainError])
    /// This kind has no Trash, or it is in Trash already.
    case cannotTrash(RecordID)
    /// Only a neighbor in the same list can be named.
    case notInSameList(UUID)
    case focusAlreadyActive(UUID)
    /// Projects or categories that a typed entry names and that do not exist. Ask first.
    case unknownNames([String])
}

/// Everything a person, a rule or an approved suggestion can do. Each action is one change set, so each can be undone
/// as a whole with the entry it returns.
public struct PlanningActions: Sendable {
    let store: any PlanningRepository

    public init(_ store: any PlanningRepository) { self.store = store }

    // MARK: Creating and editing

    /// Adds a task at the end of its list. A subtask belongs to its parent's project.
    @discardableResult
    public func create(_ task: TaskItem, at now: Moment) async throws -> HistoryEntry {
        try await apply("taskCreated", [.create(placed(task))], now)
    }

    /// At the end of its list, or after `order` if that was just used there.
    func placed(_ task: TaskItem, after order: Int? = nil) async throws -> TaskItem {
        var task = task
        if let parentID = task.parentTaskID { task.projectID = try await get(TaskItem.self, parentID).value.projectID }
        let last = try await max(order ?? .min, siblings(of: task).last?.value.sortOrder ?? .min)
        if last > .min {
            task.sortOrder = last + Self.gap
        }
        return task
    }

    @discardableResult
    public func create<Value: Storable>(_ value: Value, at now: Moment) async throws -> HistoryEntry {
        try await apply("\(Value.kind.rawValue)Created", [.create(value)], now)
    }

    /// Changes one or several items. If one of them cannot be changed, none is, and the error names each with its reason.
    ///
    /// For fields only. Use `complete`, `archive`, `move` and `trash` for what they do, since they also care for subtasks.
    @discardableResult
    public func edit<Value: Storable>(
        _ type: Value.Type, _ ids: Set<UUID>, action: String, at now: Moment,
        _ change: @Sendable (inout Value) throws -> Void
    ) async throws -> HistoryEntry {
        var edits: [Edit] = []
        var failures: [UUID: DomainError] = [:]
        for id in ids {
            var item = try await get(type, id)
            do {
                try change(&item.value)
                let record = item.value.record.touched(at: now.date)
                try record.validateForSaving()
                edits.append(Edit(id: record.id, record: record, basedOn: item.version))
            } catch let error as DomainError {
                failures[id] = error
            }
        }
        if let only = failures.first?.value, ids.count == 1 { throw only }
        if !failures.isEmpty { throw ActionError.someFailed(failures) }
        return try await apply(action, edits, now)
    }

    /// Moves a booked time to another day. It keeps its time of day and its length in days, also across a clock change.
    /// A task that was planned for the day the booking leaves goes along, so it does not stay behind.
    @discardableResult
    public func moveBlock(_ id: UUID, to day: LocalDay, at now: Moment) async throws -> HistoryEntry {
        var block = try await get(ScheduledWorkBlock.self, id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = now.timeZone
        let from = LocalDay(containing: block.value.startDate, in: now.timeZone)
        let days = day.daysSinceEpoch - from.daysSinceEpoch
        block.value.startDate = calendar.date(byAdding: .day, value: days, to: block.value.startDate) ?? block.value.startDate
        block.value.endDate = calendar.date(byAdding: .day, value: days, to: block.value.endDate) ?? block.value.endDate
        let moved = block.value.record.touched(at: now.date)
        try moved.validateForSaving()
        var edits = [Edit(id: moved.id, record: moved, basedOn: block.version)]
        if let taskID = block.value.taskID, var task = try await store.find(TaskItem.self, taskID), task.value.plannedDay == from {
            task.value.plannedDay = day
            let planned = task.value.record.touched(at: now.date)
            try planned.validateForSaving()
            edits.append(Edit(id: planned.id, record: planned, basedOn: task.version))
        }
        return try await apply("workBlockMoved", edits, now)
    }

    // MARK: Completing

    public enum OpenSubtasks: Sendable { case ask, completeToo, leaveOpen }

    public enum CompletionResult: Equatable, Sendable {
        /// `wereWaitingFor`: open tasks that a completed one depended on. Worth a note, not a refusal.
        case completed(HistoryEntry, wereWaitingFor: Set<UUID>)
        /// Nothing has happened. Ask, then call again with `completeToo` or `leaveOpen`.
        case hasOpenSubtasks(Set<UUID>)
        case alreadyCompleted
    }

    /// Completes whole tasks. A repeating one is refused with `cannotCompleteRepeatingTask`, also as a subtask.
    public func complete(
        _ ids: Set<UUID>, openSubtasks: OpenSubtasks = .ask, at now: Moment
    ) async throws -> CompletionResult {
        var open: [UUID: Versioned<TaskItem>] = [:]
        for id in ids {
            let task = try await get(TaskItem.self, id)
            if !task.value.isCompleted { open[id] = task }
        }
        if openSubtasks != .leaveOpen {
            var subtasks: [UUID: Versioned<TaskItem>] = [:]
            for id in ids {
                for task in try await subtree(of: id) where !task.value.isCompleted && open[task.value.id] == nil {
                    subtasks[task.value.id] = task
                }
            }
            if openSubtasks == .ask, !subtasks.isEmpty { return .hasOpenSubtasks(Set(subtasks.keys)) }
            open.merge(subtasks) { first, _ in first }
        }
        if open.isEmpty { return .alreadyCompleted }
        var waitingFor: Set<UUID> = []
        for id in open.keys { waitingFor.formUnion(try await blockers(of: id)) }
        let edits = try open.values.map { task in
            var task = task
            try task.value.complete(at: now.date, today: now.today)
            return Edit.update(task)
        }
        return .completed(try await apply("taskCompleted", edits, now), wereWaitingFor: waitingFor.subtracting(open.keys))
    }

    /// Makes a completed task open again, and takes it out of the archive.
    @discardableResult
    public func reopen(_ ids: Set<UUID>, at now: Moment) async throws -> HistoryEntry {
        try await edit(TaskItem.self, ids, action: "taskReopened", at: now) { $0.reopen(at: now.date) }
    }

    public enum OccurrenceAction: Equatable, Sendable {
        case complete, skip, undo
        case move(LocalDateTime)
    }

    /// Acts on one occurrence of a routine or repeating task. `day` is its original day, from
    /// `RecurrenceEngine.occurrences`. Refuses past days: use `correction(of:…)` for them.
    @discardableResult
    public func occurrence<Value: Storable & RepeatingItem>(
        _ action: OccurrenceAction, of type: Value.Type, _ id: UUID, on day: LocalDay, at now: Moment
    ) async throws -> HistoryEntry {
        var item = try await get(type, id)
        let name: String
        switch action {
        case .complete:
            name = "occurrenceCompleted"
            try item.value.completeOccurrence(on: day, today: now.today, at: now.date)
        case .skip:
            name = "occurrenceSkipped"
            try item.value.skipOccurrence(on: day, today: now.today, at: now.date)
        case .undo:
            name = "occurrenceUndone"
            try item.value.undoOccurrence(on: day, today: now.today, at: now.date)
        case .move(let start):
            name = "occurrenceMoved"
            try item.value.moveOccurrence(on: day, to: start, today: now.today, at: now.date)
        }
        return try await apply(name, [.update(item)], now)
    }

    /// Saves a correction of the past after the user saw its effect and agreed. `version` is the one that the
    /// proposal was made from, so an outdated comparison is refused.
    @discardableResult
    public func save<Value: Storable & RepeatingItem>(
        _ correction: ProposedCorrection<Value>, basedOn version: Version
    ) async throws -> HistoryEntry {
        try await store.apply(ChangeSet(correction.entry, edits: [.update(Versioned(correction.item, version))]))
    }

    // MARK: Dependencies

    @discardableResult
    public func addDependency(of taskID: UUID, on otherID: UUID, at now: Moment) async throws -> HistoryEntry {
        try await apply("dependencyAdded", [.create(TaskDependency(taskID: taskID, dependsOnTaskID: otherID, createdAt: now.date))], now)
    }

    @discardableResult
    public func removeDependency(_ id: UUID, at now: Moment) async throws -> HistoryEntry {
        try await apply("dependencyRemoved", [.remove(get(TaskDependency.self, id))], now)
    }

    /// The tasks that this one still waits for. Completed tasks and those in Trash no longer block. Empty means ready.
    public func blockers(of taskID: UUID) async throws -> Set<UUID> {
        var found: Set<UUID> = []
        for dependency in try await all(TaskDependency.self, .dependencies(taskID: taskID)) where dependency.value.taskID == taskID {
            let other = try await store.find(TaskItem.self, dependency.value.dependsOnTaskID)
            if let task = other?.value, !task.isCompleted, task.deletedAt == nil { found.insert(task.id) }
        }
        return found
    }

    // MARK: Moving

    /// Moves tasks to a project, or out of every project with nil. Subtasks go with them. A subtask moved on its own
    /// leaves its parent, because both always belong to the same project.
    @discardableResult
    public func move(_ ids: Set<UUID>, toProject projectID: UUID?, at now: Moment) async throws -> HistoryEntry {
        try await place(ids, project: projectID, parent: nil, now)
    }

    /// Files a project under another area, or none. Its tasks that were in the old area go along; one that was given an
    /// area of its own keeps it.
    @discardableResult
    public func move(project id: UUID, toCategory categoryID: UUID?, at now: Moment) async throws -> HistoryEntry {
        var project = try await get(Project.self, id)
        let old = project.value.categoryID
        project.value.categoryID = categoryID
        var edits = [try touched(project, now)]
        if let old, old != categoryID {
            for place in [Place.current, .archive] {
                let filter = TaskFilter(place: place, category: .to(old), project: .to(id))
                for var task in try await store.all(TaskItem.self, .tasks(filter)) {
                    task.value.categoryID = categoryID
                    edits.append(try touched(task, now))
                }
            }
        }
        return try await apply("projectMoved", edits, now)
    }

    /// Makes tasks subtasks of `parentID`. They, their subtasks and their work blocks take on its project.
    @discardableResult
    public func move(_ ids: Set<UUID>, under parentID: UUID, at now: Moment) async throws -> HistoryEntry {
        try await place(ids, project: get(TaskItem.self, parentID).value.projectID, parent: parentID, now)
    }

    private func place(_ ids: Set<UUID>, project: UUID?, parent: UUID?, _ now: Moment) async throws -> HistoryEntry {
        var moved: [UUID: Versioned<TaskItem>] = [:]
        for id in ids {
            for task in try await subtree(of: id) { moved[task.value.id] = task }
        }
        // The store refuses a circle too, but cannot tell which of the tasks was the one to move.
        if let parent, moved[parent] != nil { throw DomainError.parentCycle(taskID: ids.first!, parentID: parent) }
        for id in moved.keys {
            moved[id]!.value.projectID = project
            // If a task is moved together with its own parent, it stays below it.
            if ids.contains(id), moved[id]!.value.parentTaskID.map({ moved[$0] == nil }) ?? true {
                moved[id]!.value.parentTaskID = parent
            }
            moved[id]!.value.updatedAt = now.date
        }
        var edits = moved.values.map { Edit.update($0) }
        for id in moved.keys {
            for block in try await all(ScheduledWorkBlock.self, .workBlocksOfTask(id)) where block.value.projectID != project {
                var block = block
                block.value.projectID = project
                block.value.updatedAt = now.date
                edits.append(.update(block))
            }
        }
        return try await apply("taskMoved", edits, now)
    }

    /// Puts a task behind another in the same list, or first with nil.
    @discardableResult
    public func reorder(_ id: UUID, after otherID: UUID?, at now: Moment) async throws -> HistoryEntry {
        var task = try await get(TaskItem.self, id)
        var list = try await siblings(of: task.value).filter { $0.value.id != id }
        var index = 0
        if let otherID {
            guard let found = list.firstIndex(where: { $0.value.id == otherID }) else { throw ActionError.notInSameList(otherID) }
            index = found + 1
        }
        let before = index > 0 ? list[index - 1].value.sortOrder : nil
        let after = index < list.count ? list[index].value.sortOrder : nil
        let order: Int? = switch (before, after) {
        case (nil, nil): 0
        case (let before?, nil): before + Self.gap
        case (nil, let after?): after - Self.gap
        case (let before?, let after?): after - before > 1 ? before + (after - before) / 2 : nil
        }
        if let order {
            task.value.sortOrder = order
            task.value.updatedAt = now.date
            return try await apply("taskReordered", [.update(task)], now)
        }
        // No room between the two: number the whole list again.
        list.insert(task, at: index)
        let edits = list.enumerated().compactMap { position, item -> Edit? in
            guard item.value.sortOrder != position * Self.gap else { return nil }
            var item = item
            item.value.sortOrder = position * Self.gap
            item.value.updatedAt = now.date
            return .update(item)
        }
        return try await apply("taskReordered", edits, now)
    }

    private static let gap = 1024

    // MARK: Archive

    /// Puts completed tasks away, with their subtasks. An open one among them is refused: it would disappear unnoticed.
    @discardableResult
    public func archive(_ ids: Set<UUID>, at now: Moment) async throws -> HistoryEntry {
        var tasks: [UUID: Versioned<TaskItem>] = [:]
        for id in ids {
            for task in try await subtree(of: id) where !task.value.isArchived { tasks[task.value.id] = task }
        }
        let open = tasks.values.filter { !$0.value.isCompleted }.map(\.value.id)
        guard open.isEmpty else { throw ActionError.notCompleted(Set(open)) }
        return try await apply("taskArchived", archiving(Array(tasks.values), now), now)
    }

    /// Takes tasks out of the archive, with their subtasks. They stay completed.
    @discardableResult
    public func unarchive(_ ids: Set<UUID>, at now: Moment) async throws -> HistoryEntry {
        var tasks: [UUID: Versioned<TaskItem>] = [:]
        for id in ids {
            for task in try await subtree(of: id) where task.value.isArchived { tasks[task.value.id] = task }
        }
        return try await apply("taskUnarchived", tasks.values.map { task in
            var task = task
            task.value.unarchive(at: now.date)
            return .update(task)
        }, now)
    }

    /// Archives what was completed at least `days` days ago. Run it when the app opens.
    ///
    /// A task and its subtasks go together, once the last of them is old enough. So a completed subtask stays visible
    /// under its open parent, and an open subtask keeps its completed parent.
    /// - Returns: Nil if there was nothing to archive.
    @discardableResult
    public func archiveFinished(afterDays days: Int = 7, at now: Moment) async throws -> HistoryEntry? {
        var edits: [Edit] = []
        for root in try await all(TaskItem.self, .tasks(TaskFilter(statuses: [.completed], parent: .none))) {
            let tree = try await subtree(of: root.value.id)
            let isDue = tree.allSatisfy { task in
                guard task.value.isCompleted, let completedAt = task.value.completedAt else { return false }
                return LocalDay(containing: completedAt, in: now.timeZone).adding(days: days) <= now.today
            }
            if isDue { edits += archiving(tree.filter { !$0.value.isArchived }, now) }
        }
        return edits.isEmpty ? nil : try await apply("taskArchived", edits, now, by: .automation)
    }

    private func archiving(_ tasks: [Versioned<TaskItem>], _ now: Moment) -> [Edit] {
        tasks.map { task in
            var task = task
            task.value.archive(at: now.date)
            return .update(task)
        }
    }

    // MARK: Trash

    /// Moves things to Trash, with everything that belongs to them: subtasks, work blocks, and for a project its tasks
    /// and milestones. Dependencies and reminders stay and take effect again after restoring. A category leaves its tasks
    /// where they are.
    /// - Parameter keepDays: The user's setting. Nil means never to remove it.
    @discardableResult
    public func trash(_ ids: Set<RecordID>, keepDays: Int? = 30, at now: Moment) async throws -> HistoryEntry {
        var members: [RecordID: Versioned<Record>] = [:]
        var waiting = Array(ids)
        while let id = waiting.popLast() {
            guard members[id] == nil else { continue }
            let item = try await get(id)
            guard item.value.trashed(at: now.date) != nil else { throw ActionError.cannotTrash(id) }
            members[id] = item
            waiting += try await belongings(of: id)
        }
        let entry = TrashEntry(roots: ids, members: Set(members.keys), deletedAt: now.date, keepDays: keepDays)
        let edits = members.map { id, item in Edit(id: id, record: item.value.trashed(at: now.date), basedOn: item.version) }
        return try await apply("movedToTrash", edits + [.create(entry)], now)
    }

    public enum RestorePlace: Sendable {
        case ask
        /// Also restores the project or parent that is in Trash, with everything deleted together with it.
        case withContainers
        /// Outside every project and parent that is in Trash.
        case inbox
    }

    public enum RestoreResult: Equatable, Sendable {
        case restored(HistoryEntry)
        /// Nothing has happened. These are in Trash too, and something to be restored belongs to them.
        case needsPlace(Set<RecordID>)
    }

    /// Brings back everything that was deleted together.
    public func restore(_ entryID: UUID, place: RestorePlace = .ask, at now: Moment) async throws -> RestoreResult {
        var entries = [try await get(TrashEntry.self, entryID)]
        var items: [RecordID: Versioned<Record>] = [:]
        var next = 0
        var missing: Set<RecordID> = []
        while next < entries.count {
            for id in entries[next].value.members { items[id] = try await get(id) }
            next += 1
            missing = []
            for id in items.values.flatMap(\.value.containers) where items[id] == nil {
                if try await get(id).value.deletedAt != nil { missing.insert(id) }
            }
            guard place == .withContainers, next == entries.count, !missing.isEmpty else { continue }
            for entry in try await all(TrashEntry.self, .trash) where !entry.value.members.isDisjoint(with: missing) {
                if !entries.contains(where: { $0.value.id == entry.value.id }) { entries.append(entry) }
            }
        }
        if place == .ask, !missing.isEmpty { return .needsPlace(missing) }
        var edits: [Edit] = []
        for (id, item) in items {
            // A milestone cannot exist without its project.
            guard let record = item.value.restored(outside: missing, at: now.date) else { return .needsPlace(missing) }
            edits.append(Edit(id: id, record: record, basedOn: item.version))
        }
        return .restored(try await apply("restored", edits + entries.map { .remove($0) }, now))
    }

    /// Call when the user chooses a longer time. It then applies to everything in Trash. A shorter time applies only to what
    /// is deleted from then on, so this never brings a removal forward.
    /// - Returns: Nil if nothing changed.
    @discardableResult
    public func keepTrash(forDays days: Int?, at now: Moment) async throws -> HistoryEntry? {
        let edits = try await all(TrashEntry.self, .trash).compactMap { entry -> Edit? in
            guard let present = entry.value.keepUntil else { return nil }
            let end = TrashEntry.end(entry.value.deletedAt, days)
            if let end, end <= present { return nil }
            var entry = entry
            entry.value.keepUntil = end
            return .update(entry)
        }
        return edits.isEmpty ? nil : try await apply("trashTimeChanged", edits, now)
    }

    /// Removes for good what has been in Trash for its whole time. Run it when the app opens. The only thing that deletes.
    /// - Returns: Nil if nothing was due.
    @discardableResult
    public func removeExpiredTrash(at now: Moment) async throws -> HistoryEntry? {
        let due = try await all(TrashEntry.self, .trash).filter { $0.value.keepUntil.map { $0 <= now.date } ?? false }
        let ids = due.reduce(into: Set<RecordID>()) { $0.formUnion($1.value.members) }
        return ids.isEmpty ? nil : try await store.deletePermanently(ids, by: .automation, at: now.date)
    }

    private func belongings(of id: RecordID) async throws -> [RecordID] {
        switch id.kind {
        case .task:
            try await tasks { TaskFilter(place: $0, parent: .to(id.id)) }.map(\.value.recordID)
                + all(ScheduledWorkBlock.self, .workBlocksOfTask(id.id)).map(\.value.recordID)
        case .project:
            try await tasks { TaskFilter(place: $0, project: .to(id.id)) }.map(\.value.recordID)
                + all(Milestone.self, .milestones(projectID: id.id)).map(\.value.recordID)
                + all(ScheduledWorkBlock.self, .workBlocksOfProject(id.id)).map(\.value.recordID)
        default: []
        }
    }

    // MARK: Focus

    /// The session that runs or is paused. There is at most one.
    public func activeFocus() async throws -> Versioned<FocusSession>? {
        try await store.page(FocusSession.self, .activeFocusSessions, limit: 1).items.first
    }

    @discardableResult
    public func startFocus(on taskID: UUID?, for duration: TimeInterval = 25 * 60, at now: Moment) async throws -> HistoryEntry {
        if let active = try await activeFocus() { throw ActionError.focusAlreadyActive(active.value.id) }
        return try await apply("focusStarted", [
            .create(FocusSession(taskID: taskID, plannedDuration: duration, startingAt: now.date))
        ], now)
    }

    public enum FocusAction: Equatable, Sendable {
        case pause, resume, finish
        case extend(TimeInterval)
    }

    @discardableResult
    public func focus(_ action: FocusAction, _ id: UUID, at now: Moment) async throws -> HistoryEntry {
        var session = try await get(FocusSession.self, id)
        let name: String
        switch action {
        case .pause: name = "focusPaused"; try session.value.pause(at: now.date)
        case .resume: name = "focusResumed"; try session.value.resume(at: now.date)
        case .finish: name = "focusFinished"; try session.value.finish(at: now.date)
        case .extend(let duration): name = "focusExtended"; try session.value.extend(by: duration)
        }
        return try await apply(name, [.update(session)], now)
    }

    // MARK: Helpers

    func apply(
        _ action: String, _ edits: [Edit], _ now: Moment, by actor: ActivityActor = .user
    ) async throws -> HistoryEntry {
        try await store.apply(ChangeSet(action: action, edits: edits, by: actor, at: now.date))
    }

    private func get(_ id: RecordID) async throws -> Versioned<Record> {
        guard let found = try await store.record(id) else { throw ActionError.notFound(id) }
        return found
    }

    private func get<Value: Storable>(_ type: Value.Type, _ id: UUID) async throws -> Versioned<Value> {
        guard let found = try await store.find(type, id) else { throw ActionError.notFound(RecordID(Value.kind, id)) }
        return found
    }

    private func all<Value: Storable>(_ type: Value.Type, _ query: RecordQuery) async throws -> [Versioned<Value>] {
        try await store.all(type, query)
    }

    /// Outside Trash, also from the archive.
    private func tasks(_ filter: (Place) -> TaskFilter) async throws -> [Versioned<TaskItem>] {
        try await all(TaskItem.self, .tasks(filter(.current))) + all(TaskItem.self, .tasks(filter(.archive)))
    }

    /// The task and everything below it that is not in Trash.
    private func subtree(of id: UUID) async throws -> [Versioned<TaskItem>] {
        var found = [try await get(TaskItem.self, id)]
        var next = 0
        while next < found.count {
            let parentID = found[next].value.id
            found += try await tasks { TaskFilter(place: $0, parent: .to(parentID)) }
            next += 1
        }
        return found
    }

    /// The list that a task is ordered in.
    private func siblings(of task: TaskItem) async throws -> [Versioned<TaskItem>] {
        let parent = task.parentTaskID.map(TaskFilter.Link.to) ?? .none
        return try await all(TaskItem.self, .tasks(TaskFilter(project: task.projectID.map(TaskFilter.Link.to) ?? .none, parent: parent)))
    }
}
