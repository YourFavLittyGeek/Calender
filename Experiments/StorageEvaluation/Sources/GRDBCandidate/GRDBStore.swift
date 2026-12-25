import Foundation
import Domain
import EvalSupport
import GRDB

public final class GRDBStore: EvaluationStore {
    public static let name = "GRDB"
    public static let databaseFile = "store.sqlite"
    private let pool: DatabasePool

    /// Parts of the opening design that can be turned off with `EVAL_GRDB`, to show what each one does.
    private enum Without {
        private static let chosen = Set((ProcessInfo.processInfo.environment["EVAL_GRDB"] ?? "").split(separator: ",").map(String.init))
        static let initializationLock = chosen.contains("no-lock")
        static let schemaRefresh = chosen.contains("no-refresh")
    }

    /// One process at a time opens the file, switches it to WAL and migrates it. The rest wait, then find it ready.
    public init(directory: URL, options: StoreOptions) throws {
        func ready() throws -> DatabasePool {
            let pool = try Self.open(directory, options)
            let migrator = Migrations.migrator(legacyTimeZone: options.legacyTimeZone)
            if try pool.read(migrator.hasBeenSuperseded) { throw StoreError.newerSchema }
            try migrator.migrate(pool)
            return pool
        }
        pool = try Without.initializationLock
            ? ready() : withFileLock(directory.appendingPathComponent("open.lock"), timeout: max(30, options.busyTimeout), ready)
    }

    /// Every write goes through here. It first reads an ordinary table, so SQLite reloads the schema if another
    /// connection changed it. The write lock is already held, so the schema cannot change again before the end.
    /// SQLite before 3.54.1 can otherwise lose track of its tables while it connects the full-text index.
    private func write<T>(_ body: (Database) throws -> T) throws -> T {
        try pool.write { db in
            if !Without.schemaRefresh { _ = try Int.fetchOne(db.cachedStatement(sql: "SELECT 1 FROM project LIMIT 1")) }
            return try body(db)
        }
    }

    private static func open(_ directory: URL, _ options: StoreOptions = StoreOptions()) throws -> DatabasePool {
        var configuration = Configuration()
        configuration.busyMode = .timeout(options.busyTimeout)
        configuration.prepareDatabase { db in
            db.add(function: DatabaseFunction("matchesFolded", argumentCount: 3, pure: true) { values in
                guard let query = String.fromDatabaseValue(values[0]), let title = String.fromDatabaseValue(values[1]),
                      let notes = String.fromDatabaseValue(values[2]) else { return false }
                return SearchText.matches(foldedQuery: query, title: title, notes: notes)
            })
        }
        return try DatabasePool(path: directory.appendingPathComponent(databaseFile).path, configuration: configuration)
    }

    // MARK: Reading

    private static func occurrences(_ db: Database, column: String, owners: [UUID]) throws -> [UUID: [RecurrenceException]] {
        var found: [UUID: [RecurrenceException]] = [:]
        for start in stride(from: 0, to: owners.count, by: 500) {
            let rows = try OccurrenceRow.filter(owners[start..<min(start + 500, owners.count)].contains(Column(column)))
                .order(Column("originalDay")).fetchAll(db)
            for row in rows { found[(row.taskID ?? row.routineID)!, default: []].append(try row.domain()) }
        }
        return found
    }

    private static func domain(_ db: Database, _ rows: [TaskRow]) throws -> [TaskItem] {
        let records = try occurrences(db, column: "taskID", owners: rows.filter { $0.recurrenceRule != nil }.map(\.id))
        return try rows.map { try $0.domain(exceptions: records[$0.id] ?? []) }
    }

    public func task(_ id: UUID) throws -> Versioned<TaskItem>? {
        try pool.read { db in
            guard let row = try TaskRow.filter(Column("id") == id).fetchOne(db) else { return nil }
            return Versioned(try Self.domain(db, [row])[0], version: row.version)
        }
    }

    public func today(endOfDay: Date, day: LocalDay) throws -> [TaskItem] {
        try pool.read { db in
            try Self.domain(db, TaskRow.fetchAll(db, sql: """
                SELECT * FROM task
                WHERE status <> 'completed' AND archivedAt IS NULL AND deletedAt IS NULL
                    AND (priority >= 2 OR deadlineAt < ? OR deadlineDay <= ?)
                ORDER BY priority DESC, sortOrder
                """, arguments: [endOfDay.timeIntervalSinceReferenceDate, day.description]))
        }
    }

    public func filter(categoryID: UUID, minimumPriority: Priority, status: TaskStatus, limit: Int) throws -> [TaskItem] {
        try pool.read { db in
            try Self.domain(db, TaskRow
                .filter(Column("categoryID") == categoryID && Column("status") == status.rawValue)
                .filter(Column("priority") >= minimumPriority.rawValue && Column("deletedAt") == nil)
                .order(Column("sortOrder")).limit(limit).fetchAll(db))
        }
    }

    public func projectTree(_ id: UUID) throws -> ProjectTree {
        try pool.read { db in
            guard let project = try ProjectRow.fetchOne(db, key: ["id": id]) else { throw StoreError.notFound(id) }
            return ProjectTree(
                project: try project.domain(),
                tasks: try Self.domain(db, TaskRow.filter(Column("projectID") == id).order(Column("sortOrder")).fetchAll(db)),
                dependencies: try DependencyRow.fetchAll(db, sql: """
                    SELECT d.* FROM taskDependency d JOIN task t ON t.id = d.taskID WHERE t.projectID = ?
                    """, arguments: [id]).map { try $0.domain() }
            )
        }
    }

    public func search(_ query: String, mode: SearchMode, limit: Int?) throws -> [TaskItem]? {
        let folded = SearchText.fold(query)
        // A trigram index cannot answer queries shorter than three characters.
        let useIndex = mode == .indexed && folded.unicodeScalars.count >= 3
        let condition: String, argument: String
        switch mode {
        case .baseline: (condition, argument) = ("matchesFolded(?, title, notes)", folded)
        case .indexed where useIndex:
            condition = "rowKey IN (SELECT rowid FROM taskSearch WHERE taskSearch MATCH ?)"
            argument = "\"" + folded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        case .folded, .indexed: (condition, argument) = ("instr(searchText, ?) > 0", folded)
        }
        return try pool.read { db in
            try Self.domain(db, TaskRow.fetchAll(
                db, sql: "SELECT * FROM task WHERE \(condition) ORDER BY sortOrder LIMIT ?", arguments: [argument, limit ?? -1]
            ))
        }
    }

    // MARK: Writing

    /// The version is checked by the same statement that writes, inside an immediate transaction.
    private static func versionedUpdate(_ db: Database, _ row: TaskRow, expecting version: Int64) throws {
        var row = row
        row.version = version + 1
        let values = try row.databaseDictionary
        let columns = values.keys.sorted()
        let assignments = columns.map { "\($0) = ?" }.joined(separator: ", ")
        try db.cachedStatement(sql: "UPDATE task SET \(assignments) WHERE id = ? AND version = ?")
            .execute(arguments: StatementArguments(columns.map { values[$0]! }) + [row.id, version])
        if db.changesCount == 0 {
            let found = try Int64.fetchOne(db, sql: "SELECT version FROM task WHERE id = ?", arguments: [row.id])
            throw StoreError.conflict(id: row.id, expected: version, found: found)
        }
    }

    private static func replaceOccurrences(_ db: Database, of task: TaskItem) throws {
        try db.execute(sql: "DELETE FROM occurrence WHERE taskID = ?", arguments: [task.id])
        for record in task.exceptions { try OccurrenceRow(record, ownerIsTask: true).insert(db) }
    }

    @discardableResult
    public func update(_ task: TaskItem, expecting version: Int64) throws -> Int64 {
        try task.validate()
        return try write { db in
            try Failpoint.hit("before-write")
            try Self.versionedUpdate(db, TaskRow(task), expecting: version)
            try Self.replaceOccurrences(db, of: task)
            return version + 1
        }
    }

    public func setParent(_ parentID: UUID?, of taskID: UUID, expecting version: Int64) throws {
        try write { db in
            if let parentID {
                let isCycle = try Bool.fetchOne(db, sql: """
                    WITH RECURSIVE ancestor(id) AS (
                        SELECT :parent UNION SELECT t.parentTaskID FROM task t JOIN ancestor a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL)
                    SELECT EXISTS (SELECT 1 FROM ancestor WHERE id = :task)
                    """, arguments: ["parent": parentID, "task": taskID])!
                if isCycle { throw DomainError.parentCycle(taskID: taskID, parentID: parentID) }
                // A task may not depend on, or be needed by, a task it would then sit under.
                let joined = try GRDB.Row.fetchOne(db, sql: """
                    WITH RECURSIVE above(id) AS (
                        SELECT :parent UNION SELECT t.parentTaskID FROM task t JOIN above a ON t.id = a.id WHERE t.parentTaskID IS NOT NULL),
                    below(id) AS (SELECT :task UNION SELECT t.id FROM task t JOIN below b ON t.parentTaskID = b.id)
                    SELECT taskID, dependsOnTaskID FROM taskDependency
                    WHERE taskID IN (SELECT id FROM below) AND dependsOnTaskID IN (SELECT id FROM above)
                        OR dependsOnTaskID IN (SELECT id FROM below) AND taskID IN (SELECT id FROM above)
                    """, arguments: ["parent": parentID, "task": taskID])
                if let joined { throw DomainError.dependencyWithinHierarchy(taskID: joined["taskID"], dependsOnTaskID: joined["dependsOnTaskID"]) }
            }
            try Failpoint.hit("before-write")
            try db.execute(sql: "UPDATE task SET parentTaskID = ?, version = version + 1 WHERE id = ? AND version = ?", arguments: [parentID, taskID, version])
            if db.changesCount == 0 { throw StoreError.conflict(id: taskID, expected: version, found: nil) }
        }
    }

    public func insert(_ task: TaskItem) throws {
        try task.validate()
        try write { db in
            try TaskRow(task).insert(db)
            try Self.replaceOccurrences(db, of: task)
        }
    }

    public func addDependency(_ dependency: TaskDependency) throws {
        let (from, to) = (dependency.taskID, dependency.dependsOnTaskID)
        try write { db in
            let isCycle = try Bool.fetchOne(db, sql: """
                WITH RECURSIVE needed(id) AS (
                    SELECT :to UNION SELECT d.dependsOnTaskID FROM taskDependency d JOIN needed n ON d.taskID = n.id)
                SELECT EXISTS (SELECT 1 FROM needed WHERE id = :from)
                """, arguments: ["to": to, "from": from])!
            if isCycle { throw DomainError.dependencyCycle(from: from, to: to) }
            for (task, other) in [(from, to), (to, from)] {
                let isAncestor = try Bool.fetchOne(db, sql: """
                    WITH RECURSIVE ancestor(id) AS (
                        SELECT parentTaskID FROM task WHERE id = :task UNION SELECT t.parentTaskID FROM task t JOIN ancestor a ON t.id = a.id)
                    SELECT EXISTS (SELECT 1 FROM ancestor WHERE id = :other)
                    """, arguments: ["task": task, "other": other])!
                if isAncestor { throw DomainError.dependencyWithinHierarchy(taskID: from, dependsOnTaskID: to) }
            }
            try Failpoint.hit("before-write")
            try DependencyRow(dependency).insert(db)
        }
    }

    public func deleteTree(root: UUID) throws {
        try write { db in try db.execute(sql: "DELETE FROM task WHERE id = ?", arguments: [root]) }
    }

    private static let subtree = """
        WITH RECURSIVE subtree(id) AS (
            SELECT ? UNION SELECT t.id FROM task t JOIN subtree s ON t.parentTaskID = s.id)
        SELECT * FROM task WHERE id IN (SELECT id FROM subtree)
        """

    private func changeTree(root: UUID, _ change: (inout TaskItem) -> Bool) throws -> Int {
        try write { db in
            let rows = try TaskRow.fetchAll(db, sql: Self.subtree, arguments: [root])
            var changed = 0
            for (row, item) in zip(rows, try Self.domain(db, rows)) {
                var item = item
                guard change(&item) else { continue }
                try Failpoint.hit("completeTree")
                try Self.versionedUpdate(db, TaskRow(item), expecting: row.version)
                changed += 1
            }
            return changed
        }
    }

    @discardableResult
    public func completeTree(root: UUID, at date: Date) throws -> Int {
        try changeTree(root: root) { task in
            if task.isCompleted { return false }
            task.complete(at: date)
            return true
        }
    }

    public func reopenTree(root: UUID, at date: Date) throws {
        _ = try changeTree(root: root) { $0.reopen(at: date); return true }
    }

    public func writeGeneration(_ generation: Int, project: UUID) throws {
        try write { db in
            let text = "gen \(generation)"
            try db.execute(sql: "UPDATE project SET summary = ?, version = version + 1 WHERE id = ?", arguments: [text, project])
            for row in try TaskRow.filter(Column("projectID") == project).fetchAll(db) {
                var row = row
                row.notes = text
                row.searchText = SearchText.stored(title: row.title, notes: text)
                try Self.versionedUpdate(db, row, expecting: row.version)
            }
        }
    }

    public func readGenerations(project: UUID) throws -> Set<String> {
        try pool.read { db in
            try String.fetchSet(db, sql: "SELECT summary FROM project WHERE id = :id UNION SELECT notes FROM task WHERE projectID = :id", arguments: ["id": project])
        }
    }

    // MARK: Archive

    public func importArchive(_ archive: Archive) throws {
        let archive = archive.canonical()
        try write { db in
            // Parents may follow their children in the file; references are checked when the transaction commits.
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            for item in archive.categories { try CategoryRow(item).insert(db) }
            for item in archive.projects { try ProjectRow(item).insert(db) }
            for item in archive.tasks {
                try Failpoint.hit("import")
                try TaskRow(item).insert(db)
            }
            for item in archive.dependencies { try DependencyRow(item).insert(db) }
            for item in archive.routines { try RoutineRow(item).insert(db) }
            let tasks = Set(archive.tasks.map(\.id))
            for item in archive.occurrences { try OccurrenceRow(item, ownerIsTask: tasks.contains(item.ownerID)).insert(db) }
        }
    }

    public func exportArchive() throws -> Archive {
        // One read transaction, so the archive is one consistent moment.
        try pool.read { db in
            var archive = Archive()
            archive.categories = try CategoryRow.fetchAll(db).map { try $0.domain() }
            archive.projects = try ProjectRow.fetchAll(db).map { try $0.domain() }
            archive.tasks = try TaskRow.fetchAll(db).map { try $0.domain(exceptions: []) }
            archive.dependencies = try DependencyRow.fetchAll(db).map { try $0.domain() }
            archive.routines = try RoutineRow.fetchAll(db).map { try $0.domain(exceptions: []) }
            archive.occurrences = try OccurrenceRow.fetchAll(db).map { try $0.domain() }
            return archive.canonical()
        }
    }

    public func onlineBackup(to directory: URL) throws -> Bool {
        let target = try DatabaseQueue(path: directory.appendingPathComponent(Self.databaseFile).path)
        try pool.backup(to: target)
        return true
    }

    // MARK: Probes

    /// The system's SQLite, which SwiftData uses as well.
    public static func sqliteVersion() throws -> String {
        try DatabaseQueue().read { db in try String.fetchOne(db, sql: "SELECT sqlite_version() || ' ' || sqlite_source_id()")! }
    }

    public static func tamper(directory: URL, _ change: SchemaTamper) throws -> Bool {
        let other = try DatabaseQueue(path: directory.appendingPathComponent(databaseFile).path)
        try other.write { db in
            switch change {
            case .harmlessChange: try db.execute(sql: "CREATE TABLE unrelated (x); DROP TABLE unrelated;")
            case .newerVersion: try db.execute(sql: "INSERT INTO grdb_migrations VALUES ('v99')")
            }
        }
        return true
    }

    public func deleteThenRollBack(root: UUID, unrelated: UUID) throws {
        try pool.writeInTransaction { db in
            try db.execute(sql: "DELETE FROM task WHERE id = ?", arguments: [root])
            _ = try TaskRow.fetchAll(db, sql: Self.subtree, arguments: [root])
            return .rollback
        }
        guard var other = try task(unrelated) else { throw StoreError.notFound(unrelated) }
        other.value.notes = "unrelated change"
        try update(other.value, expecting: other.version)
    }

    public static func probeConstraints(directory: URL, report: (String, String) -> Void) throws {
        let store = try GRDBStore(directory: directory, options: StoreOptions())
        let archive = try store.exportArchive()
        let first = archive.tasks[0], second = archive.tasks[1], dependency = archive.dependencies[0], record = archive.occurrences[0]
        let missing = UUID(), before = try archive.canonicalData()
        func attempt(_ rule: String, _ body: (Database) throws -> Void) throws {
            do {
                try store.pool.write(body)
                report(rule, try store.exportArchive().canonicalData() == before ? "ignored" : "ACCEPTED")
            } catch let error as DatabaseError { report(rule, "rejected: \(error.message ?? "")") }
        }
        try attempt("Duplicate task identifier") { db in
            var copy = try TaskRow(second); copy.id = first.id; try copy.insert(db)
        }
        try attempt("Task in a missing project") { try $0.execute(sql: "UPDATE task SET projectID = ? WHERE id = ?", arguments: [missing, first.id]) }
        try attempt("Task under a missing parent") { try $0.execute(sql: "UPDATE task SET parentTaskID = ? WHERE id = ?", arguments: [missing, first.id]) }
        try attempt("Task as its own parent") { try $0.execute(sql: "UPDATE task SET parentTaskID = id WHERE id = ?", arguments: [first.id]) }
        try attempt("Blank task title") { try $0.execute(sql: "UPDATE task SET title = ' ' WHERE id = ?", arguments: [first.id]) }
        try attempt("Duplicate dependency") { db in
            var copy = DependencyRow(dependency); copy.id = UUID(); try copy.insert(db)
        }
        try attempt("Second record for one occurrence") { db in
            var copy = OccurrenceRow(record, ownerIsTask: archive.tasks.contains { $0.id == record.ownerID })
            copy.id = UUID(); copy.note = "second"; try copy.insert(db)
        }
        try attempt("Deleting a project that has tasks") { db in
            try db.execute(sql: "DELETE FROM project WHERE id = (SELECT projectID FROM task WHERE projectID IS NOT NULL LIMIT 1)")
        }
        try attempt("Parent cycle across two tasks") { db in
            try db.execute(sql: "UPDATE task SET parentTaskID = ? WHERE id = ?", arguments: [second.id, first.id])
            try db.execute(sql: "UPDATE task SET parentTaskID = ? WHERE id = ?", arguments: [first.id, second.id])
        }
    }

    public static func createVersion1(directory: URL, archive: Archive, rawExceptions: [UUID: String], rawDeadlines: [UUID: String]) throws {
        let pool = try open(directory)
        try Migrations.migrator(legacyTimeZone: nil).migrate(pool, upTo: "v1")
        let records = archive.canonical().occurrencesByOwner()
        try pool.write { db in
            func insert(_ table: String, _ row: some Row, _ extra: [String: String?], dropping: Set<String> = []) throws {
                var values = try row.databaseDictionary.filter { !dropping.contains($0.key) }
                for (key, value) in extra { values[key] = value.databaseValue }
                let columns = values.keys.sorted()
                try db.cachedStatement(sql: "INSERT INTO \(table) (\(columns.joined(separator: ","))) VALUES (\(columns.map { _ in "?" }.joined(separator: ",")))")
                    .execute(arguments: StatementArguments(columns.map { values[$0]! }))
            }
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            for item in archive.categories { try CategoryRow(item).insert(db) }
            for item in archive.projects { try ProjectRow(item).insert(db) }
            for item in archive.tasks {
                try insert("task", TaskRow(item), [
                    "deadlineJSON": rawDeadlines[item.id] ?? item.deadline.map(Stored.json),
                    "exceptionsJSON": rawExceptions[item.id] ?? Stored.json(records[item.id] ?? [])
                ], dropping: ["deadlineAt", "deadlineDay", "deadlineIsHard"])
            }
            for item in archive.dependencies { try DependencyRow(item).insert(db) }
            for item in archive.routines {
                try insert("routine", RoutineRow(item), ["exceptionsJSON": rawExceptions[item.id] ?? Stored.json(records[item.id] ?? [])])
            }
        }
        try pool.close()
    }
}
