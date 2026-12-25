import Foundation
import Domain

/// What `StoreRules` reads, within the transaction of the change. Synchronous, so that nothing can come in between.
public protocol StoreTransaction {
    func current(_ id: RecordID) throws -> Versioned<Record>?
    /// Records that name `id` in `Record.references`.
    func referrers(to id: RecordID) throws -> Set<RecordID>
    /// The last `RecordChange.stateAfter` of a record, also of one that no longer exists.
    func state(of id: RecordID) throws -> UUID?
    func hasEntry(_ id: UUID) throws -> Bool
    /// All tasks, also in Archive and Trash. Used only when a parent or a dependency changes.
    func allTasks() throws -> [TaskItem]
    func allDependencies() throws -> [TaskDependency]
    func allWorkingHours() throws -> [WorkingHoursRule]
    func activeFocusSessions() throws -> [FocusSession]
}

/// The rules of every `PlanningRepository`, whatever database it uses.
///
/// Within one transaction: `prepare`, write the changes, `check`, and only then commit. If either throws, nothing may
/// remain.
public enum StoreRules {
    /// Before writing: is every edit based on the present state? Returns what the change set will do.
    /// - Parameter entry: The entry that `changeSet` undoes, if it is a `reversal`.
    public static func prepare(
        _ changeSet: ChangeSet, undoing entry: HistoryEntry? = nil, in store: some StoreTransaction
    ) throws -> [RecordChange] {
        if try store.hasEntry(changeSet.id) { throw StoreError.alreadyApplied(changeSet.id) }
        guard !changeSet.edits.isEmpty else { throw StoreError.emptyChangeSet }
        var seen: Set<RecordID> = []
        return try changeSet.edits.map { edit in
            guard seen.insert(edit.id).inserted else { throw StoreError.repeatedRecord(edit.id) }
            let current = try store.current(edit.id)
            guard current?.version == edit.basedOn, current != nil || edit.record != nil else {
                throw StoreError.changedMeanwhile(edit.id, basedOn: edit.basedOn, current: current?.version)
            }
            let undone = entry?.changes.first { $0.id == edit.id }
            return RecordChange(
                id: edit.id, before: current?.value, after: edit.record, stateBefore: try store.state(of: edit.id),
                stateAfter: undone == nil ? changeSet.id : undone?.stateBefore
            )
        }
    }

    /// After writing: does the new state obey every rule?
    ///
    /// Tasks in Trash count for circles too. Otherwise restoring one could create a circle.
    public static func check(_ changes: [RecordChange], in store: some StoreTransaction) throws {
        var changesTaskLinks = false
        for change in changes {
            if let after = change.after {
                try after.validateForSaving()
                for reference in after.references where try store.current(reference) == nil {
                    throw StoreError.missingReference(from: change.id, to: reference)
                }
            } else if let referrer = try store.referrers(to: change.id).first {
                throw StoreError.missingReference(from: referrer, to: change.id)
            }
            if let after = change.after { try checkTrash(after, before: change.before, in: store) }
            switch change.after {
            case .task(let task): changesTaskLinks = changesTaskLinks || task.parentTaskID != parent(change.before)
            case .dependency: changesTaskLinks = true
            case .workingHours(let rule):
                if try store.allWorkingHours().filter({ $0.weekday == rule.weekday }).count > 1 {
                    throw StoreError.duplicateWorkingHours(rule.weekday)
                }
            case .focusSession(let session) where session.isActive:
                if let other = try store.activeFocusSessions().first(where: { $0.id != session.id }) {
                    throw StoreError.secondActiveFocusSession(other.id)
                }
            default: break
            }
        }
        if changesTaskLinks {
            // The error names the first task or the last dependency that breaks a rule. That should be the user's change.
            let changed = Set(changes.map(\.id))
            let tasks = try store.allTasks(), dependencies = try store.allDependencies()
            try TaskHierarchyValidator.validateAll(
                tasks: tasks.filter { changed.contains($0.recordID) } + tasks.filter { !changed.contains($0.recordID) },
                dependencies: dependencies.filter { !changed.contains($0.recordID) }
                    + dependencies.filter { changed.contains($0.recordID) }
            )
        }
    }

    /// Nothing outside Trash belongs to something in it, and a Trash entry lists only things in Trash.
    private static func checkTrash(_ after: Record, before: Record?, in store: some StoreTransaction) throws {
        if after.deletedAt == nil {
            for container in after.containers where try store.current(container)?.value.deletedAt != nil {
                throw StoreError.belongsToTrash(from: after.id, to: container)
            }
            if case .trashEntry(let entry) = after {
                for member in entry.members where try store.current(member)?.value.deletedAt == nil {
                    throw StoreError.notInTrash(member)
                }
            }
            if before?.deletedAt != nil, try store.referrers(to: after.id).contains(where: { $0.kind == .trashEntry }) {
                throw StoreError.notInTrash(after.id)
            }
        } else if before?.deletedAt == nil {
            for referrer in try store.referrers(to: after.id) {
                guard let record = try store.current(referrer)?.value else { continue }
                if record.deletedAt == nil, record.containers.contains(after.id) {
                    throw StoreError.belongsToTrash(from: referrer, to: after.id)
                }
            }
        }
    }

    public static func undoState(of entry: HistoryEntry, in store: some StoreTransaction) throws -> UndoState {
        if entry.changes.contains(where: \.isErased) { return .erased }
        return try entry.changes.allSatisfy { try store.state(of: $0.id) == $0.stateAfter } ? .available : .changedSince
    }

    /// The change set that undoes `entry`.
    public static func reversal(of entry: HistoryEntry, at date: Date, in store: some StoreTransaction) throws -> ChangeSet {
        let state = try undoState(of: entry, in: store)
        guard state == .available else { throw StoreError.cannotUndo(entry.id, state) }
        let edits = try entry.changes.map { change in
            Edit(id: change.id, record: change.before, basedOn: try store.current(change.id)?.version)
        }
        return ChangeSet(action: entry.action, edits: edits, by: .user, at: date)
    }

    /// The change set that deletes things in Trash for good. Afterwards, the history of every record it removes must be
    /// erased.
    public static func permanentDeletion(
        of ids: Set<RecordID>, by actor: ActivityActor, at date: Date, in store: some StoreTransaction
    ) throws -> ChangeSet {
        for id in ids where try store.current(id)?.value.deletedAt == nil { throw StoreError.notInTrash(id) }
        // First everything that goes, then what loses a link to it.
        var removed = ids
        var waiting = Array(ids)
        var affected: Set<RecordID> = []
        while let id = waiting.popLast() {
            for referrer in try store.referrers(to: id) where !removed.contains(referrer) {
                guard let record = try store.current(referrer)?.value else { continue }
                if record.unlinked(from: removed, at: date) == nil {
                    removed.insert(referrer)
                    waiting.append(referrer)
                } else {
                    affected.insert(referrer)
                }
            }
        }
        let edits = try removed.union(affected).map { id in
            let current = try store.current(id)
            return Edit(
                id: id, record: removed.contains(id) ? nil : current?.value.unlinked(from: removed, at: date),
                basedOn: current?.version
            )
        }
        return ChangeSet(action: "deletedPermanently", edits: edits, by: actor, at: date)
    }

    private static func parent(_ record: Record?) -> UUID? {
        guard case .task(let task) = record else { return nil }
        return task.parentTaskID
    }
}
