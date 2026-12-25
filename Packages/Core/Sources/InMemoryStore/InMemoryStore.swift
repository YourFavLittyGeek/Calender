import Foundation
import Domain
import Application

/// A `PlanningRepository` for tests and previews. **Not storage:** everything is gone when the app closes.
public actor InMemoryStore: PlanningRepository {
    private var state = State()
    private var listeners: [UUID: AsyncStream<Set<RecordID>>.Continuation] = [:]

    public init() {}

    // MARK: Reading

    public func record(_ id: RecordID) -> Versioned<Record>? { state.records[id] }

    public func records(_ query: RecordQuery, after cursor: PageCursor?, limit: Int) throws -> Page<Record> {
        var found: [(place: PageCursor, item: Versioned<Record>)] = []
        for item in state.records.values {
            guard let position = try query.position(of: item.value) else { continue }
            let id = item.value.id.id
            if let cursor, !cursor.isBefore(position: position, id: id) { continue }
            found.append((PageCursor(position: position, id: id), item))
        }
        found.sort { $0.place.isBefore(position: $1.place.position, id: $1.place.id) }
        let page = found.prefix(min(max(limit, 1), Page<Record>.maximumLimit))
        return Page(items: page.map(\.item), next: page.count < found.count ? page.last?.place : nil)
    }

    public func unorganizedTaskCount() -> Int {
        let taskIDsWithBlock = Set(state.records.values.compactMap { item in
            ScheduledWorkBlock(item.value).flatMap { $0.deletedAt == nil ? $0.taskID : nil }
        })
        return state.records.values.lazy.compactMap { TaskItem($0.value) }
            .filter { $0.isUnorganized && !taskIDsWithBlock.contains($0.id) }.count
    }

    // MARK: Writing

    @discardableResult
    public func apply(_ changeSet: ChangeSet) throws -> HistoryEntry {
        try commit { try $0.apply(changeSet) }
    }

    @discardableResult
    public func undo(_ entryID: UUID, at date: Date) throws -> HistoryEntry {
        try commit { state in
            let entry = try state.entry(entryID)
            return try state.apply(StoreRules.reversal(of: entry, at: date, in: state), undoing: entry)
        }
    }

    @discardableResult
    public func deletePermanently(_ ids: Set<RecordID>, by actor: ActivityActor, at date: Date) throws -> HistoryEntry {
        try commit { state in
            let deletion = try StoreRules.permanentDeletion(of: ids, by: actor, at: date, in: state)
            let entry = try state.apply(deletion)
            let ids = Set(deletion.edits.lazy.filter { $0.record == nil }.map(\.id))
            state.history = state.history.map { $0.erasing(ids) }
            state.proposals = state.proposals.filter { !$0.value.edits.contains { ids.contains($0.id) } }
            return entry.erasing(ids)
        }
    }

    /// Works on a copy, so that a change that throws leaves nothing behind.
    private func commit(_ change: (inout State) throws -> HistoryEntry) throws -> HistoryEntry {
        var next = state
        let entry = try change(&next)
        state = next
        let ids = Set(entry.changes.map(\.id))
        for listener in listeners.values { listener.yield(ids) }
        return entry
    }

    // MARK: History

    public func history(of id: RecordID?, before version: Version?, limit: Int) -> [HistoryEntry] {
        let entries = state.history.reversed().lazy.filter { entry in
            (version.map { entry.version < $0 } ?? true) && (id.map { id in entry.changes.contains { $0.id == id } } ?? true)
        }
        return Array(entries.prefix(min(max(limit, 1), Page<Record>.maximumLimit)))
    }

    public func undoState(of entryID: UUID) throws -> UndoState {
        try StoreRules.undoState(of: state.entry(entryID), in: state)
    }

    public func removeHistory(before date: Date) {
        state.history.removeAll { $0.date < date }
    }

    // MARK: Proposals

    public func propose(_ proposal: Proposal) throws {
        guard state.proposals[proposal.id] == nil else { throw StoreError.alreadyApplied(proposal.id) }
        guard !proposal.edits.isEmpty else { throw StoreError.emptyChangeSet }
        state.proposals[proposal.id] = proposal
    }

    public func proposal(_ id: UUID) -> Proposal? { state.proposals[id] }

    public func waitingProposals(at date: Date, limit: Int) -> [Proposal] {
        let waiting = state.proposals.values.filter { $0.state == .waiting && ($0.expiresAt.map { date < $0 } ?? true) }
        return Array(waiting.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            .prefix(min(max(limit, 1), Page<Record>.maximumLimit)))
    }

    @discardableResult
    public func approve(_ proposalID: UUID, only ids: Set<RecordID>, at date: Date) throws -> HistoryEntry {
        try commit { state in
            guard let proposal = state.proposals[proposalID] else { throw StoreError.unknownProposal(proposalID) }
            let entry = try state.apply(proposal.approvedChanges(ids, at: date))
            state.proposals[proposalID]?.state = .approved(historyEntry: entry.id)
            return entry
        }
    }

    public func decline(_ proposalID: UUID) throws {
        guard let proposal = state.proposals[proposalID] else { throw StoreError.unknownProposal(proposalID) }
        guard proposal.state == .waiting else { throw StoreError.proposalAlreadyDecided(proposalID) }
        state.proposals[proposalID]?.state = .declined
    }

    // MARK: Changes

    public func changes() -> AsyncStream<Set<RecordID>> {
        let (stream, continuation) = AsyncStream.makeStream(of: Set<RecordID>.self)
        let id = UUID()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.removeListener(id) } }
        return stream
    }

    private func removeListener(_ id: UUID) { listeners[id] = nil }
}

private struct State: StoreTransaction {
    var records: [RecordID: Versioned<Record>] = [:]
    var history: [HistoryEntry] = []
    var proposals: [UUID: Proposal] = [:]
    /// Kept apart from `history`, so that neither removing old entries nor deleting a record brings an undo back.
    private var states: [RecordID: UUID] = [:]
    private var applied: Set<UUID> = []
    private var version = 0

    mutating func apply(_ changeSet: ChangeSet, undoing undone: HistoryEntry? = nil) throws -> HistoryEntry {
        let changes = try StoreRules.prepare(changeSet, undoing: undone, in: self)
        version += 1
        for change in changes {
            records[change.id] = change.after.map { Versioned($0, Version(version)) }
            states[change.id] = change.stateAfter
        }
        try StoreRules.check(changes, in: self)
        applied.insert(changeSet.id)
        let entry = HistoryEntry(changeSet, version: Version(version), changes: changes, undoes: undone?.id)
        history.append(entry)
        return entry
    }

    func entry(_ id: UUID) throws -> HistoryEntry {
        guard let entry = history.last(where: { $0.id == id }) else { throw StoreError.unknownHistoryEntry(id) }
        return entry
    }

    func current(_ id: RecordID) -> Versioned<Record>? { records[id] }
    func referrers(to id: RecordID) -> Set<RecordID> {
        Set(records.values.lazy.filter { $0.value.references.contains(id) }.map(\.value.id))
    }
    func state(of id: RecordID) -> UUID? { states[id] }
    func hasEntry(_ id: UUID) -> Bool { applied.contains(id) }
    func allTasks() -> [TaskItem] { all() }
    func allDependencies() -> [TaskDependency] { all() }
    func allWorkingHours() -> [WorkingHoursRule] { all() }
    func activeFocusSessions() -> [FocusSession] { all().filter(\.isActive) }

    private func all<Value: Storable>() -> [Value] { records.values.compactMap { Value($0.value) } }
}
