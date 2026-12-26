import Foundation
import Domain
import Application
import GRDB

extension RecordID {
    init(_ row: Row) throws {
        guard let kind = Application.Record.Kind(rawValue: row["kind"]), let id = UUID(uuidString: row["id"]) else {
            throw StorageError.damagedDatabase
        }
        self.init(kind, id)
    }
}

/// Reads within one transaction, so everything it returns belongs together.
struct Reader: StoreTransaction {
    let db: Database
    private let cache: RecordCache
    /// False while writing: versions that are not committed yet must not get into the cache.
    private let remembers: Bool
    private let decoder = JSONDecoder()

    init(_ db: Database, _ cache: RecordCache, remembers: Bool) {
        (self.db, self.cache, self.remembers) = (db, cache, remembers)
    }

    /// `row` needs `kind`, `id` and `version`. The content is only read if the cache does not have it.
    private func record(_ row: Row) throws -> Versioned<Application.Record> {
        let id = try RecordID(row), version = Version(row["version"])
        if let known = cache[id, version] { return Versioned(known, version) }
        let statement = try db.cachedStatement(sql: "SELECT body FROM record WHERE kind = ? AND id = ?")
        guard let body = try String.fetchOne(statement, arguments: [id.kind.rawValue, id.id.uuidString]) else {
            throw StorageError.unreadableRecord(id)
        }
        let record = Versioned(try RecordBody.decode(body, id, with: decoder), version)
        if remembers { cache.remember(record) }
        return record
    }

    func records(
        from source: String = "record", where condition: String, _ arguments: StatementArguments = []
    ) throws -> [Versioned<Application.Record>] {
        let statement = try db.cachedStatement(sql: "SELECT kind, id, version FROM \(source) WHERE \(condition)")
        return try Row.fetchAll(statement, arguments: arguments).map(record)
    }

    func page(_ query: RecordQuery, after cursor: PageCursor?, limit: Int) throws -> Page<Application.Record> {
        let stored = StoredQuery(query)
        let conditions = (["kind = '\(stored.kind.rawValue)'"] + stored.conditions).joined(separator: " AND ")
        guard stored.needsCheck else {
            var condition = conditions, arguments = stored.arguments
            if let cursor {
                condition += " AND (position, id) > (?, ?)"
                arguments += [cursor.position, cursor.id.uuidString]
            }
            let found = try records(from: stored.source, where: condition + " ORDER BY position, id LIMIT \(limit + 1)", arguments)
            let page = found.prefix(limit)
            return Page(items: Array(page), next: page.count < found.count ? try page.last.map { try place($0, in: query) } : nil)
        }
        let found = try records(from: stored.source, where: conditions, stored.arguments).compactMap { item in
            try query.position(of: item.value).map { (place: PageCursor(position: $0, id: item.value.id.id), item: item) }
        }.filter { found in cursor?.isBefore(position: found.place.position, id: found.place.id) ?? true }
            .sorted { $0.place.isBefore(position: $1.place.position, id: $1.place.id) }
        let page = found.prefix(limit)
        return Page(items: page.map(\.item), next: page.count < found.count ? page.last?.place : nil)
    }

    private func place(_ item: Versioned<Application.Record>, in query: RecordQuery) throws -> PageCursor {
        guard let position = try query.position(of: item.value) else { throw StorageError.unreadableRecord(item.value.id) }
        return PageCursor(position: position, id: item.value.id.id)
    }

    // MARK: What the rules need

    func current(_ id: RecordID) throws -> Versioned<Application.Record>? {
        try records(where: "kind = ? AND id = ?", [id.kind.rawValue, id.id.uuidString]).first
    }

    func referrers(to id: RecordID) throws -> Set<RecordID> {
        let statement = try db.cachedStatement(sql: "SELECT kind, id FROM reference WHERE toKind = ? AND toID = ?")
        return Set(try Row.fetchAll(statement, arguments: [id.kind.rawValue, id.id.uuidString]).map(RecordID.init))
    }

    func state(of id: RecordID) throws -> UUID? {
        let statement = try db.cachedStatement(sql: "SELECT state FROM state WHERE kind = ? AND id = ?")
        let state = try Optional<String>.fetchOne(statement, arguments: [id.kind.rawValue, id.id.uuidString]) ?? nil
        return try state.map(uuid)
    }

    func hasEntry(_ id: UUID) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM applied WHERE id = ?)", arguments: [id.uuidString])!
    }

    func allTasks() throws -> [TaskItem] { try all("kind = 'task'") }
    func allDependencies() throws -> [TaskDependency] { try all("kind = 'dependency'") }
    func allWorkingHours() throws -> [WorkingHoursRule] { try all("kind = 'workingHours'") }
    func activeFocusSessions() throws -> [FocusSession] { try all("kind = 'focusSession' AND status = 'active'") }

    private func all<Value: Storable>(_ condition: String) throws -> [Value] {
        try records(where: condition).compactMap { Value($0.value) }
    }

    // MARK: History

    private func uuid(_ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text) else { throw StorageError.damagedDatabase }
        return id
    }

    func entry(_ id: UUID) throws -> HistoryEntry {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM history WHERE id = ?", arguments: [id.uuidString]) else {
            throw StoreError.unknownHistoryEntry(id)
        }
        return try entry(row)
    }

    func history(of id: RecordID?, before version: Version?, limit: Int) throws -> [HistoryEntry] {
        var condition = "version < ?"
        var arguments: StatementArguments = [version?.number ?? .max]
        if let id {
            condition += " AND version IN (SELECT version FROM change WHERE kind = ? AND id = ?)"
            arguments += [id.kind.rawValue, id.id.uuidString]
        }
        return try Row.fetchAll(
            db, sql: "SELECT * FROM history WHERE \(condition) ORDER BY version DESC LIMIT \(limit)", arguments: arguments
        ).map(entry)
    }

    private func entry(_ row: Row) throws -> HistoryEntry {
        let statement = try db.cachedStatement(sql: "SELECT * FROM change WHERE version = ? ORDER BY number")
        let changes = try Row.fetchAll(statement, arguments: [row["version"] as Int]).map { row in
            let id = try RecordID(row)
            return RecordChange(
                id: id, before: try (row["bodyBefore"] as String?).map { try RecordBody.decode($0, id, with: decoder) },
                after: try (row["bodyAfter"] as String?).map { try RecordBody.decode($0, id, with: decoder) },
                stateBefore: try (row["stateBefore"] as String?).map(uuid),
                stateAfter: try (row["stateAfter"] as String?).map(uuid), isErased: row["isErased"]
            )
        }
        let changeSet = ChangeSet(
            id: try uuid(row["id"]), action: row["action"], summary: row["summary"], edits: [],
            by: try actor(row["actor"]), at: Date(timeIntervalSinceReferenceDate: row["date"])
        )
        return HistoryEntry(
            changeSet, version: Version(row["version"]), changes: changes, undoes: try (row["undoes"] as String?).map(uuid)
        )
    }

    private func actor(_ text: String) throws -> ActivityActor {
        guard let actor = ActivityActor(rawValue: text) else { throw StorageError.damagedDatabase }
        return actor
    }

    // MARK: Proposals

    func proposal(_ id: UUID) throws -> Proposal? {
        try Row.fetchOne(db, sql: "SELECT * FROM proposal WHERE id = ?", arguments: [id.uuidString]).map(proposal)
    }

    func waitingProposals(at date: Date, limit: Int) throws -> [Proposal] {
        try Row.fetchAll(db, sql: """
            SELECT * FROM proposal WHERE state = 'waiting' AND (expiresAt IS NULL OR expiresAt > ?)
            ORDER BY createdAt, id LIMIT ?
            """, arguments: [date.timeIntervalSinceReferenceDate, limit]).map(proposal)
    }

    private func proposal(_ row: Row) throws -> Proposal {
        let edits = try Row.fetchAll(
            db, sql: "SELECT * FROM proposalEdit WHERE proposal = ? ORDER BY number", arguments: [row["id"] as String]
        ).map { row in
            let id = try RecordID(row)
            return Edit(
                id: id, record: try (row["body"] as String?).map { try RecordBody.decode($0, id, with: decoder) },
                basedOn: (row["basedOn"] as Int?).map { Version($0) }
            )
        }
        var proposal = Proposal(
            id: try uuid(row["id"]), action: row["action"], edits: edits, reason: row["reason"], origin: try actor(row["origin"]),
            createdAt: Date(timeIntervalSinceReferenceDate: row["createdAt"]),
            expiresAt: (row["expiresAt"] as Double?).map { Date(timeIntervalSinceReferenceDate: $0) }
        )
        switch row["state"] as String {
        case "approved": proposal.state = .approved(historyEntry: try uuid(row["historyEntry"]))
        case "declined": proposal.state = .declined
        default: proposal.state = .waiting
        }
        return proposal
    }
}

/// Writes within one transaction. If anything throws, GRDB takes all of it back.
struct Writer {
    let reader: Reader
    private var db: Database { reader.db }

    init(_ reader: Reader) { self.reader = reader }

    func apply(_ changeSet: ChangeSet, undoing undone: HistoryEntry? = nil) throws -> HistoryEntry {
        let changes = try StoreRules.prepare(changeSet, undoing: undone, in: reader)
        try db.execute(sql: "UPDATE counter SET version = version + 1")
        let version = Version(try Int.fetchOne(db, sql: "SELECT version FROM counter")!)
        let entry = HistoryEntry(changeSet, version: version, changes: changes, undoes: undone?.id)
        try insert(entry)
        try StoreRules.check(changes, in: reader)
        return entry
    }

    private func run(_ sql: String, _ arguments: StatementArguments) throws {
        try db.cachedStatement(sql: sql).execute(arguments: arguments)
    }

    private func insert(_ entry: HistoryEntry) throws {
        let version = entry.version.number
        try run("INSERT INTO applied VALUES (?)", [entry.id.uuidString])
        try run("INSERT INTO history (version, id, action, summary, actor, date, undoes) VALUES (?, ?, ?, ?, ?, ?, ?)", [
            version, entry.id.uuidString, entry.action, entry.summary, entry.actor.rawValue,
            entry.date.timeIntervalSinceReferenceDate, entry.undoes?.uuidString
        ])
        for (number, change) in entry.changes.enumerated() {
            let key: StatementArguments = [change.id.kind.rawValue, change.id.id.uuidString]
            let body = try change.after.map(RecordBody.encode)
            try run("DELETE FROM reference WHERE kind = ? AND id = ?", key)
            // The tag index follows the body in the same transaction: cleared here, rewritten below, and gone
            // entirely when the task is. A rolled-back change rolls this back with it.
            if change.id.kind == .task {
                try run("DELETE FROM taskTag WHERE taskID = ?", [change.id.id.uuidString])
            }
            if let record = change.after, let body {
                try run("""
                    INSERT INTO record (kind, id, version, body, \(RecordColumns.names)) VALUES (\(Self.marks(14)))
                    ON CONFLICT (kind, id) DO UPDATE SET (version, body, \(RecordColumns.names))
                        = (excluded.version, excluded.body, \(Self.excluded))
                    """, key + [version, body] + RecordColumns(record).arguments)
                for reference in record.references {
                    try run("INSERT INTO reference VALUES (?, ?, ?, ?)", key + [reference.kind.rawValue, reference.id.uuidString])
                }
                if case .task(let task) = record {
                    for tag in task.tags {
                        try run("INSERT INTO taskTag (taskID, tag) VALUES (?, ?)", [task.id.uuidString, tag])
                    }
                }
            } else {
                try run("DELETE FROM record WHERE kind = ? AND id = ?", key)
            }
            try run("INSERT INTO state VALUES (?, ?, ?) ON CONFLICT DO UPDATE SET state = excluded.state",
                    key + [change.stateAfter?.uuidString])
            try run("""
                INSERT INTO change (version, number, kind, id, bodyBefore, bodyAfter, stateBefore, stateAfter, isErased)
                VALUES (\(Self.marks(9)))
                """, [version, number] + key + [
                    try change.before.map(RecordBody.encode), body, change.stateBefore?.uuidString,
                    change.stateAfter?.uuidString, change.isErased
                ])
        }
    }

    private static func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ", ") }
    private static let excluded = RecordColumns.names.split(separator: ", ").map { "excluded.\($0)" }.joined(separator: ", ")

    /// Forgets the content of records that are gone for good, wherever it is still written.
    func erase(_ ids: Set<RecordID>) throws {
        for id in ids {
            let key: StatementArguments = [id.kind.rawValue, id.id.uuidString]
            // The summary may name them.
            try run("UPDATE history SET summary = NULL WHERE version IN (SELECT version FROM change WHERE kind = ? AND id = ?)", key)
            try run("UPDATE change SET bodyBefore = NULL, bodyAfter = NULL, isErased = 1 WHERE kind = ? AND id = ?", key)
            // A tag is text the user typed; erasing the task erases it from the index too.
            if id.kind == .task { try run("DELETE FROM taskTag WHERE taskID = ?", [id.id.uuidString]) }
            try run("DELETE FROM proposal WHERE id IN (SELECT proposal FROM proposalEdit WHERE kind = ? AND id = ?)", key)
        }
    }

    // MARK: Proposals

    func insert(_ proposal: Proposal) throws {
        if try reader.proposal(proposal.id) != nil { throw StoreError.alreadyApplied(proposal.id) }
        guard !proposal.edits.isEmpty else { throw StoreError.emptyChangeSet }
        try run("INSERT INTO proposal (id, action, reason, origin, createdAt, expiresAt, state) VALUES (?, ?, ?, ?, ?, ?, 'waiting')", [
            proposal.id.uuidString, proposal.action, proposal.reason, proposal.origin.rawValue,
            proposal.createdAt.timeIntervalSinceReferenceDate, proposal.expiresAt?.timeIntervalSinceReferenceDate
        ])
        for (number, edit) in proposal.edits.enumerated() {
            try run("INSERT INTO proposalEdit (proposal, number, kind, id, body, basedOn) VALUES (?, ?, ?, ?, ?, ?)", [
                proposal.id.uuidString, number, edit.id.kind.rawValue, edit.id.id.uuidString,
                try edit.record.map(RecordBody.encode), edit.basedOn?.number
            ])
        }
        try setState(proposal.state, of: proposal.id)
    }

    func setState(_ state: Proposal.State, of id: UUID) throws {
        let (name, entry): (String, UUID?) = switch state {
        case .waiting: ("waiting", nil)
        case .approved(let entry): ("approved", entry)
        case .declined: ("declined", nil)
        }
        try run("UPDATE proposal SET state = ?, historyEntry = ? WHERE id = ?", [name, entry?.uuidString, id.uuidString])
    }
}
