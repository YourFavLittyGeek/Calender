import Foundation
import Domain

/// What `StoreRules` reads, within the transaction of the change. Synchronous, so that nothing can come in between.
public protocol StoreTransaction {
    func current(_ id: RecordID) throws -> Versioned<Record>?
    /// Records that name `id` in `Record.references`.
    func referrers(to id: RecordID) throws -> Set<RecordID>
    /// The last change of a record, also of one that no longer exists.
    func lastEntry(changing id: RecordID) throws -> UUID?
    func hasEntry(_ id: UUID) throws -> Bool
    /// All tasks, also in Archive and Trash. Used only when a parent or a dependency changes.
    func allTasks() throws -> [TaskItem]
    func allDependencies() throws -> [TaskDependency]
    func allWorkingHours() throws -> [WorkingHoursRule]
}

/// The rules of every `PlanningRepository`, whatever database it uses.
///
/// Within one transaction: `prepare`, write the changes, `check`, and only then commit. If either throws, nothing may
/// remain.
public enum StoreRules {
    /// Before writing: is every edit based on the present state? Returns what the change set will do.
    public static func prepare(_ changeSet: ChangeSet, in store: some StoreTransaction) throws -> [RecordChange] {
        if try store.hasEntry(changeSet.id) { throw StoreError.alreadyApplied(changeSet.id) }
        guard !changeSet.edits.isEmpty else { throw StoreError.emptyChangeSet }
        var seen: Set<RecordID> = []
        return try changeSet.edits.map { edit in
            guard seen.insert(edit.id).inserted else { throw StoreError.repeatedRecord(edit.id) }
            let current = try store.current(edit.id)
            guard current?.version == edit.basedOn, current != nil || edit.record != nil else {
                throw StoreError.changedMeanwhile(edit.id, basedOn: edit.basedOn, current: current?.version)
            }
            return RecordChange(id: edit.id, before: current?.value, after: edit.record)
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
            switch change.after {
            case .task(let task): changesTaskLinks = changesTaskLinks || task.parentTaskID != parent(change.before)
            case .dependency: changesTaskLinks = true
            case .workingHours(let rule):
                if try store.allWorkingHours().filter({ $0.weekday == rule.weekday }).count > 1 {
                    throw StoreError.duplicateWorkingHours(rule.weekday)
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

    public static func undoState(of entry: HistoryEntry, in store: some StoreTransaction) throws -> UndoState {
        if entry.changes.contains(where: \.isErased) { return .erased }
        return try entry.changes.allSatisfy { try store.lastEntry(changing: $0.id) == entry.id } ? .available : .changedSince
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

    /// The change set that deletes things in Trash for good. Afterwards, their history must be erased.
    public static func permanentDeletion(
        of ids: Set<RecordID>, by actor: ActivityActor, at date: Date, in store: some StoreTransaction
    ) throws -> ChangeSet {
        let edits = try ids.sorted { $0.id.uuidString < $1.id.uuidString }.map { id in
            guard let current = try store.current(id), current.value.deletedAt != nil else { throw StoreError.notInTrash(id) }
            return Edit(id: id, record: nil, basedOn: current.version)
        }
        return ChangeSet(action: "deletedPermanently", edits: edits, by: actor, at: date)
    }

    private static func parent(_ record: Record?) -> UUID? {
        guard case .task(let task) = record else { return nil }
        return task.parentTaskID
    }
}
