import Foundation
import Domain
import Application
import GRDB
import Synchronization

/// The app's `PlanningRepository`: one SQLite file. Each change is one transaction, so it is on disk completely or not at
/// all, also if the app is killed.
///
/// Changes run one after another. Reading never waits for them.
public actor DatabaseStore: PlanningRepository {
    static let fileName = "calender.sqlite"
    let pool: DatabasePool
    private let cache = RecordCache()
    private var listeners: [UUID: AsyncStream<Set<RecordID>>.Continuation] = [:]

    /// Opens the database in `directory`, which must exist, and creates it if there is none.
    ///
    /// If an update of the tables fails, the error is thrown and the old data stays. Never replace the file because
    /// opening failed.
    public init(directory: URL) throws { try self.init(directory: directory, migrator: Schema.migrator) }

    init(directory: URL, migrator: DatabaseMigrator) throws {
        // One at a time opens the file, switches it to WAL and updates its tables.
        pool = try withFileLock(directory.appendingPathComponent("opening.lock"), timeout: 30) {
            try Self.open(directory.appendingPathComponent(Self.fileName), migrator)
        }
    }

    private static func open(_ file: URL, _ migrator: DatabaseMigrator) throws -> DatabasePool {
        try reportingDamage {
            var configuration = Configuration()
            configuration.busyMode = .timeout(5)
            configuration.prepareDatabase { db in
                // Overwrites what is deleted, instead of only marking its place as free.
                try db.execute(sql: "PRAGMA secure_delete = ON")
            }
            let pool = try DatabasePool(path: file.path, configuration: configuration)
            // A saved change also survives a loss of power. GRDB's own choice could lose the last ones.
            try pool.writeWithoutTransaction { try $0.execute(sql: "PRAGMA synchronous = FULL") }
            try migrate(pool, migrator)
            return pool
        }
    }

    static func reportingDamage<T>(_ work: () throws -> T) throws -> T {
        do {
            return try work()
        } catch let error as DatabaseError where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode) {
            throw StorageError.damagedDatabase
        }
    }

    static func migrate(_ database: some DatabaseWriter, _ migrator: DatabaseMigrator = Schema.migrator) throws {
        if try database.read(migrator.hasBeenSuperseded) { throw StorageError.newerVersion }
        try migrator.migrate(database)
    }

    // MARK: Reading

    public nonisolated func record(_ id: RecordID) async throws -> Versioned<Application.Record>? {
        try await pool.read { db in try Reader(db, self.cache, remembers: true).current(id) }
    }

    public nonisolated func records(_ query: RecordQuery, after cursor: PageCursor?, limit: Int) async throws -> Page<Application.Record> {
        try await pool.read { db in
            try Reader(db, self.cache, remembers: true)
                .page(query, after: cursor, limit: min(max(limit, 1), Page<Application.Record>.maximumLimit))
        }
    }

    public nonisolated func unorganizedTaskCount() async throws -> Int {
        try await pool.read { try Int.fetchOne($0, sql: Schema.unorganizedTaskCount)! }
    }

    // MARK: Writing

    @discardableResult
    public func apply(_ changeSet: ChangeSet) throws -> HistoryEntry {
        try commit { try $0.apply(changeSet) }
    }

    @discardableResult
    public func undo(_ entryID: UUID, at date: Date) throws -> HistoryEntry {
        try commit { writer in
            let entry = try writer.reader.entry(entryID)
            return try writer.apply(StoreRules.reversal(of: entry, at: date, in: writer.reader), undoing: entry)
        }
    }

    @discardableResult
    public func deletePermanently(_ ids: Set<RecordID>, by actor: ActivityActor, at date: Date) throws -> HistoryEntry {
        let entry = try commit { writer in
            let deletion = try StoreRules.permanentDeletion(of: ids, by: actor, at: date, in: writer.reader)
            let entry = try writer.apply(deletion)
            let ids = Set(deletion.edits.lazy.filter { $0.record == nil }.map(\.id))
            try writer.erase(ids)
            return entry.erasing(ids)
        }
        // The log still holds the old pages. If something is reading right now, the next checkpoint clears it instead.
        _ = try? pool.writeWithoutTransaction { try $0.checkpoint(.truncate) }
        return entry
    }

    private func commit(_ change: (Writer) throws -> HistoryEntry) throws -> HistoryEntry {
        let entry = try pool.write { try change(Writer(Reader($0, cache, remembers: false))) }
        announce(Set(entry.changes.map(\.id)))
        return entry
    }

    // MARK: History

    public nonisolated func history(of id: RecordID?, before version: Version?, limit: Int) async throws -> [HistoryEntry] {
        try await pool.read { db in
            try Reader(db, self.cache, remembers: true)
                .history(of: id, before: version, limit: min(max(limit, 1), Page<Application.Record>.maximumLimit))
        }
    }

    public nonisolated func undoState(of entryID: UUID) async throws -> UndoState {
        try await pool.read { db in
            let reader = Reader(db, self.cache, remembers: true)
            return try StoreRules.undoState(of: reader.entry(entryID), in: reader)
        }
    }

    public func removeHistory(before date: Date) throws {
        try pool.write { try $0.execute(sql: "DELETE FROM history WHERE date < ?", arguments: [date.timeIntervalSinceReferenceDate]) }
    }

    // MARK: Proposals

    public func propose(_ proposal: Proposal) throws {
        try pool.write { try Writer(Reader($0, cache, remembers: false)).insert(proposal) }
    }

    public nonisolated func proposal(_ id: UUID) async throws -> Proposal? {
        try await pool.read { db in try Reader(db, self.cache, remembers: true).proposal(id) }
    }

    public nonisolated func waitingProposals(at date: Date, limit: Int) async throws -> [Proposal] {
        try await pool.read { db in
            try Reader(db, self.cache, remembers: true)
                .waitingProposals(at: date, limit: min(max(limit, 1), Page<Application.Record>.maximumLimit))
        }
    }

    @discardableResult
    public func approve(_ proposalID: UUID, only ids: Set<RecordID>, at date: Date) throws -> HistoryEntry {
        try commit { writer in
            guard let proposal = try writer.reader.proposal(proposalID) else { throw StoreError.unknownProposal(proposalID) }
            let entry = try writer.apply(proposal.approvedChanges(ids, at: date))
            try writer.setState(.approved(historyEntry: entry.id), of: proposalID)
            return entry
        }
    }

    public func decline(_ proposalID: UUID) throws {
        try pool.write { db in
            let writer = Writer(Reader(db, cache, remembers: false))
            guard let proposal = try writer.reader.proposal(proposalID) else { throw StoreError.unknownProposal(proposalID) }
            guard proposal.state == .waiting else { throw StoreError.proposalAlreadyDecided(proposalID) }
            try writer.setState(.declined, of: proposalID)
        }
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

    private func announce(_ ids: Set<RecordID>) {
        for listener in listeners.values { listener.yield(ids) }
    }

    // MARK: Backups

    /// No change can come in between, so a restore never loses one unnoticed. Reading goes on.
    func withoutInterruption<T: Sendable>(_ work: @Sendable (isolated DatabaseStore) throws -> T) throws -> T { try work(self) }

    /// Puts the content of a checked copy in place of everything here, in one transaction.
    func replaceContent(with source: some DatabaseReader) throws {
        let allIDs = "SELECT kind, id FROM record"
        let before = try pool.read { try Row.fetchAll($0, sql: allIDs).map(RecordID.init) }
        let version = try pool.read { try Int.fetchOne($0, sql: "SELECT version FROM counter")! }
        try source.backup(to: pool)
        cache.removeAll()
        // Versions given out before must not fit what is here now.
        try pool.write { try $0.execute(sql: "UPDATE counter SET version = max(version, ?)", arguments: [version]) }
        let after = try pool.read { try Row.fetchAll($0, sql: allIDs).map(RecordID.init) }
        announce(Set(before + after))
    }
}

/// Records that were read before. A version is never used twice, so an entry with the right version is always right.
final class RecordCache: Sendable {
    private let records = Mutex<[RecordID: Versioned<Application.Record>]>([:])

    subscript(id: RecordID, version: Version) -> Application.Record? {
        records.withLock { $0[id].flatMap { $0.version == version ? $0.value : nil } }
    }

    func remember(_ record: Versioned<Application.Record>) { records.withLock { $0[record.value.id] = record } }
    func removeAll() { records.withLock { $0 = [:] } }
}

private func withFileLock<T>(_ file: URL, timeout: TimeInterval, _ body: () throws -> T) throws -> T {
    let descriptor = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { close(descriptor) }
    let end = ContinuousClock.now + .seconds(timeout)
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
        if ContinuousClock.now > end { throw StorageError.openingTimedOut }
        usleep(1_000)
    }
    return try body()
}
