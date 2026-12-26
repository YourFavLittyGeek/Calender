import XCTest
import Domain
import Application
import InMemoryStore
import GRDB
@testable import Persistence

/// What only a store on disk has to do. Everything else is in the tests shared with Core.
final class DatabaseStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000.123_456)
    private let directory = makeTestDirectory()
    private var file: URL { directory.appendingPathComponent(DatabaseStore.fileName) }

    private func task(_ title: String) throws -> TaskItem { try TaskItem(title: title, createdAt: now, updatedAt: now) }

    private func create(_ values: any Storable..., in store: any PlanningRepository) async throws {
        try await store.apply(ChangeSet(action: "test", edits: values.map { Edit.create($0) }, at: now))
    }

    private func assertThrows(_ expected: StorageError, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? StorageError, expected, "\(error)", line: line)
        }
    }

    // MARK: Reopening

    func testEverythingIsThereAfterReopening() async throws {
        let example = try Example(now: now)
        var entries: [HistoryEntry] = [], records: [Versioned<Application.Record>?] = []
        let waiting = Proposal(action: "a", edits: [.create(try task("Proposed"))], reason: "R", origin: .automation, createdAt: now, expiresAt: now + 1)
        let declined = Proposal(action: "b", edits: [.create(try task("Declined"))], reason: "R", origin: .aiApproved, createdAt: now)
        do {
            let store = try DatabaseStore(directory: directory)
            try await example.fill(store)
            try await store.propose(waiting)
            try await store.propose(declined)
            try await store.decline(declined.id)
            entries = try await store.history(of: nil, before: nil, limit: 200)
            for id in example.ids { records.append(try await store.record(id)) }
            try await store.pool.close()
        }
        let store = try DatabaseStore(directory: directory)
        let after = try await store.history(of: nil, before: nil, limit: 200)
        XCTAssertEqual(after, entries)
        XCTAssertEqual(entries.count, 3)
        for (id, expected) in zip(example.ids, records) {
            let found = try await store.record(id)
            XCTAssertNotNil(found)
            XCTAssertEqual(found, expected)
        }
        let proposals = (try await store.proposal(waiting.id), try await store.proposal(declined.id))
        XCTAssertEqual(proposals.0, waiting)
        XCTAssertEqual(proposals.1?.state, .declined)
        // Undo still works, and a version is never used again.
        let undone = try await store.undo(entries[0].id, at: now)
        XCTAssertGreaterThan(undone.version, entries[0].version)
    }

    func testAnotherConnectionSeesChangesAndRefusesStaleOnes() async throws {
        let first = try DatabaseStore(directory: directory), second = try DatabaseStore(directory: directory)
        let item = try task("A")
        try await create(item, in: first)
        let read = try await second.find(TaskItem.self, item.id)
        var inFirst = try await first.find(TaskItem.self, item.id)!, inSecond = try XCTUnwrap(read)
        inFirst.value.title = "First"
        inSecond.value.title = "Second"
        try await first.apply(ChangeSet(action: "test", edits: [.update(inFirst)], at: now))
        do {
            try await second.apply(ChangeSet(action: "test", edits: [.update(inSecond)], at: now))
            XCTFail("The change of the first connection was lost")
        } catch StoreError.changedMeanwhile {}
        let title = try await second.find(TaskItem.self, item.id)?.value.title
        XCTAssertEqual(title, "First")
    }

    // MARK: Failures

    /// The device runs out of space at many different moments of a change.
    func testAFullDiskLeavesTheOldStateAndNoHalfChange() async throws {
        let store = try DatabaseStore(directory: directory)
        let kept = try task("Kept")
        try await create(kept, in: store)
        let before = try await store.export()
        let pages = try await store.pool.read { try Int.fetchOne($0, sql: "PRAGMA page_count")! }
        let many = try (0..<100).map { Edit.create(try task("\($0) " + String(repeating: "x", count: 1_000))) }
        var failures = 0
        for extra in stride(from: 0, to: 60, by: 3) {
            try await store.pool.writeWithoutTransaction { try $0.execute(sql: "PRAGMA max_page_count = \(pages + extra)") }
            do {
                try await store.apply(ChangeSet(action: "test", edits: many, at: now))
            } catch let error as DatabaseError where error.resultCode == .SQLITE_FULL {
                failures += 1
            }
            let after = try await store.export(), history = try await store.history(of: nil, before: nil, limit: 10)
            XCTAssertEqual(after, before)
            XCTAssertEqual(history.count, 1)
        }
        XCTAssertEqual(failures, 20)
        // Once there is space again, the same change goes through.
        try await store.pool.writeWithoutTransaction { try $0.execute(sql: "PRAGMA max_page_count = 1000000") }
        try await store.apply(ChangeSet(action: "test", edits: many, at: now))
        let page = try await store.page(TaskItem.self, .tasks(TaskFilter()), limit: 200)
        XCTAssertEqual(page.items.count, 101)
    }

    /// A version that was taken back is given out again. The cache must not mix the two up.
    func testAFailedChangeDoesNotReachTheCache() async throws {
        let store = try DatabaseStore(directory: directory)
        var parent = try task("Failed")
        // The check of the child reads the parent after it was written.
        let child = try TaskItem(title: "C", parentTaskID: parent.id, createdAt: now, updatedAt: now)
        let orphan = try TaskItem(title: "O", projectID: UUID(), createdAt: now, updatedAt: now)
        do {
            try await create(parent, child, orphan, in: store)
            XCTFail("Expected an error")
        } catch StoreError.missingReference {}
        parent.title = "New"
        try await create(parent, in: store)
        let title = try await store.find(TaskItem.self, parent.id)?.value.title
        XCTAssertEqual(title, "New")
    }

    func testAFailedUpdateOfTheTablesKeepsTheData() async throws {
        let item = try task("A")
        do {
            let store = try DatabaseStore(directory: directory)
            try await create(item, in: store)
            try await store.pool.close()
        }
        var broken = Schema.migrator
        broken.registerMigration("broken") { db in
            try db.execute(sql: "DELETE FROM reference; UPDATE record SET position = 9; CREATE TABLE new (a); INSERT INTO missing VALUES (1)")
        }
        XCTAssertThrowsError(try DatabaseStore(directory: directory, migrator: broken))
        let store = try DatabaseStore(directory: directory)
        let found = try await store.find(TaskItem.self, item.id)?.value
        XCTAssertEqual(found, item)
        let leftovers = try await store.pool.read { db in
            try (db.tableExists("new"), Int.fetchOne(db, sql: "SELECT count(*) FROM record WHERE position = 9")!)
        }
        XCTAssertFalse(leftovers.0)
        XCTAssertEqual(leftovers.1, 0)
    }

    func testTheSecondStepFillsInWhatOldTasksLack() async throws {
        var random = SeededRandom(state: 5)
        let example = try Example(now: now, copies: 30, using: &random)
        func columns(_ store: DatabaseStore) async throws -> [[Double?]] {
            try await store.pool.read {
                try Row.fetchAll($0, sql: "SELECT startsAt, endsAt FROM record ORDER BY kind, id").map { [$0["startsAt"], $0["endsAt"]] }
            }
        }
        var store = try DatabaseStore(directory: directory)
        try await example.fill(store)
        let expected = try await columns(store)
        try await store.pool.write { db in
            try db.execute(sql: """
                UPDATE record SET startsAt = NULL, endsAt = NULL WHERE kind = 'task';
                DROP INDEX record_completed; DROP INDEX record_unorganized;
                DELETE FROM grdb_migrations WHERE identifier = '2';
                """)
        }
        try await store.pool.close()
        store = try DatabaseStore(directory: directory)
        let found = try await columns(store)
        XCTAssertEqual(found.count, expected.count)
        for (a, b) in zip(found, expected) {
            for (x, y) in zip(a, b) {
                XCTAssertEqual(x == nil, y == nil, "\(a) \(b)")
                if let x, let y { XCTAssertEqual(x, y, accuracy: 0.001, "\(a) \(b)") }
            }
        }
    }

    /// Otherwise Today becomes slower with every task there is.
    func testTodayDoesNotReadEveryTask() async throws {
        let store = try DatabaseStore(directory: directory)
        let ids: Set<UUID> = [UUID()], range = DateInterval(start: now, duration: 86_400)
        let queries: [RecordQuery] = [
            .openTasks(mattersBefore: now), .tasksCompleted(range), .tasksWithIDs(ids), .dependenciesOf(ids), .workBlocksOfTasks(ids),
            .workBlocks(range), .tasks(TaskFilter(parent: .toAny(ids)))
        ]
        try await store.pool.read { db in
            for query in queries {
                let stored = StoredQuery(query)
                let conditions = (["kind = '\(stored.kind.rawValue)'"] + stored.conditions).joined(separator: " AND ")
                let plan = try Row.fetchAll(
                    db, sql: "EXPLAIN QUERY PLAN SELECT id FROM \(stored.source) WHERE \(conditions) ORDER BY position, id LIMIT 201",
                    arguments: stored.arguments
                ).map { $0["detail"] as String }.joined(separator: "; ")
                XCTAssertFalse(plan.contains("record_list") || plan.contains("SCAN record"), "\(query): \(plan)")
            }
            let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + Schema.unorganizedTaskCount).map { $0["detail"] as String }
            XCTAssertTrue(plan[0].contains("record_unorganized"), "\(plan)")
        }
    }

    func testANewerDatabaseIsNotOpened() async throws {
        var newer = Schema.migrator
        newer.registerMigration("future") { try $0.execute(sql: "CREATE TABLE future (a)") }
        let store = try DatabaseStore(directory: directory, migrator: newer)
        try await store.pool.close()
        await assertThrows(.newerVersion) { _ = try DatabaseStore(directory: self.directory) }
    }

    /// Step 3 (the tag index) over a database from before tags: bodies with tags are backfilled, a body without
    /// the key loads with none, and a body nobody can read refuses the migration instead of inventing empty tags.
    func testTagMigrationBackfillsAndRefusesUnreadableBodies() async throws {
        let tagged = try TaskItem(title: "Tagged", tags: ["errands", "home"], createdAt: now, updatedAt: now)
        let old = try task("Old")
        do {
            let store = try DatabaseStore(directory: directory)
            try await create(tagged, in: store)
            // Rewrite the second task as a pre-tags row: same columns, a body with no `tags` key, no index rows,
            // and step 3 unrecorded, as an older version would have left the file.
            try await create(old, in: store)
            try await store.pool.close()
        }
        let queue = try DatabaseQueue(path: file.path)
        try await queue.write { db in
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = '3'")
            try db.execute(sql: "DROP TABLE taskTag")
        }
        try await queue.close()

        let store = try DatabaseStore(directory: directory)
        let foundTagged = try await store.find(TaskItem.self, tagged.id)?.value
        let foundOld = try await store.find(TaskItem.self, old.id)?.value
        XCTAssertEqual(foundTagged?.tags, ["errands", "home"])
        XCTAssertEqual(foundOld?.tags, [])
        let filtered = try await store.page(TaskItem.self, .tasks(TaskFilter(tags: ["errands", "home"]))).items.map(\.value.id)
        XCTAssertEqual(filtered, [tagged.id])
        let indexed = try await store.pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM taskTag")! }
        XCTAssertEqual(indexed, 2)
        try await store.pool.close()

        // Now an unreadable task body, with step 3 again unrecorded: opening must fail and change nothing.
        let damaged = try DatabaseQueue(path: file.path)
        let goodBody = try await damaged.read { try String.fetchOne($0, sql: "SELECT body FROM record WHERE id = ?", arguments: [old.id.uuidString])! }
        try await damaged.write { db in
            try db.execute(sql: "UPDATE record SET body = '{}' WHERE id = ?", arguments: [old.id.uuidString])
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = '3'")
            try db.execute(sql: "DROP TABLE taskTag")
        }
        try await damaged.close()
        XCTAssertThrowsError(try DatabaseStore(directory: directory))
        let repair = try DatabaseQueue(path: file.path)
        try await repair.write { db in
            try db.execute(sql: "UPDATE record SET body = ? WHERE id = ?", arguments: [goodBody, old.id.uuidString])
        }
        try await repair.close()
        let reopened = try DatabaseStore(directory: directory)
        let stillThere = try await reopened.find(TaskItem.self, tagged.id)?.value
        XCTAssertEqual(stillThere?.tags, ["errands", "home"])
    }

    /// Tags follow the task through edit, export/import and permanent deletion (index rows included).
    func testTagsRoundTripAndAreErased() async throws {
        let store = try DatabaseStore(directory: directory)
        let item = try TaskItem(title: "Shop", tags: ["errands"], createdAt: now, updatedAt: now)
        try await create(item, in: store)
        var edited = try await store.find(TaskItem.self, item.id)!
        edited.value.tags = ["home", "errands"]
        try await store.apply(ChangeSet(action: "test", edits: [.update(edited)], at: now))
        let byHome = try await store.page(TaskItem.self, .tasks(TaskFilter(tags: ["home"]))).items.map(\.value.id)
        XCTAssertEqual(byHome, [item.id])

        let data = try await store.export()
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"tags\":[\"home\",\"errands\"]"))
        let copy = try DatabaseStore(directory: makeTestDirectory())
        try await copy.importRecords(from: data, at: now)
        let copied = try await copy.find(TaskItem.self, item.id)?.value
        XCTAssertEqual(copied?.tags, ["home", "errands"])
        let copiedFiltered = try await copy.page(TaskItem.self, .tasks(TaskFilter(tags: ["home"]))).items.map(\.value.id)
        XCTAssertEqual(copiedFiltered, [item.id])
        let reexported = try await copy.export()
        XCTAssertEqual(reexported, data)

        let current = try await store.find(TaskItem.self, item.id)!
        var trashed = current
        trashed.value.deletedAt = now
        try await store.apply(ChangeSet(action: "test", edits: [.update(trashed)], at: now))
        try await store.deletePermanently([item.recordID], by: .user, at: now)
        let left = try await store.pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM taskTag")! }
        XCTAssertEqual(left, 0)
    }

    func testADamagedFileIsReportedAndLeftAlone() async throws {
        let rubbish = Data(repeating: 7, count: 10_000)
        try rubbish.write(to: file)
        await assertThrows(.damagedDatabase) { _ = try DatabaseStore(directory: self.directory) }
        XCTAssertEqual(try Data(contentsOf: file), rubbish)
    }

    func testDatabaseRefusesAMissingReferenceByItself() async throws {
        let store = try DatabaseStore(directory: directory)
        let project = try Project(title: "P", createdAt: now, updatedAt: now)
        try await create(project, try TaskItem(title: "T", projectID: project.id, createdAt: now, updatedAt: now), in: store)
        do {
            try await store.pool.write { try $0.execute(sql: "DELETE FROM record WHERE kind = 'project'") }
            XCTFail("Expected an error")
        } catch let error as DatabaseError {
            XCTAssertEqual(error.resultCode, .SQLITE_CONSTRAINT)
        }
    }

    func testSavingWaitsForTheDisk() async throws {
        let store = try DatabaseStore(directory: directory)
        let mode = try await store.pool.write { try Int.fetchOne($0, sql: "PRAGMA synchronous") }
        XCTAssertEqual(mode, 2)
    }

    // MARK: Deleting for good

    func testPermanentlyDeletedTextIsGoneFromTheFiles() async throws {
        let store = try DatabaseStore(directory: directory)
        let secret = "Zanzibar-\(UUID().uuidString)"
        var item = try task(secret)
        item.notes = String(repeating: secret, count: 300)
        try await create(item, in: store)
        try await store.propose(Proposal(action: "a", edits: [.create(item)], reason: secret, origin: .automation, createdAt: now))
        func filesWithSecret() throws -> [String] {
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { try Data(contentsOf: $0).range(of: Data(secret.utf8)) != nil }.map(\.lastPathComponent)
        }
        XCTAssertFalse(try filesWithSecret().isEmpty)
        var trashed = try await store.find(TaskItem.self, item.id)!
        trashed.value.deletedAt = now
        try await store.apply(ChangeSet(action: "deleted", summary: secret, edits: [.update(trashed)], at: now))
        try await store.deletePermanently([item.recordID], by: .user, at: now)
        XCTAssertEqual(try filesWithSecret(), [])
    }

    // MARK: Lists

    /// The same questions to the database and to the simple store, for random data of every kind.
    func testEveryQueryAnswersLikeTheSimpleStore() async throws {
        var random = SeededRandom(state: 11)
        let database = try DatabaseStore(directory: directory), simple = InMemoryStore()
        let example = try Example(now: now, copies: 40, using: &random)
        try await example.fill(database)
        // The same steps with the same identifiers.
        for entry in try await database.history(of: nil, before: nil, limit: 200).reversed() {
            var edits: [Edit] = []
            for change in entry.changes {
                edits.append(Edit(id: change.id, record: change.after, basedOn: await simple.record(change.id)?.version))
            }
            try await simple.apply(ChangeSet(id: entry.id, action: entry.action, edits: edits, at: entry.date))
        }
        let count = try await database.unorganizedTaskCount(), expectedCount = await simple.unorganizedTaskCount()
        XCTAssertEqual(count, expectedCount)
        XCTAssertGreaterThan(count, 5)
        var found = 0
        for query in try example.queries(using: &random) {
            for limit in [3, 200] {
                var cursor: PageCursor?
                repeat {
                    let expected = try await simple.records(query, after: cursor, limit: limit)
                    let page = try await database.records(query, after: cursor, limit: limit)
                    XCTAssertEqual(page.items.map(\.value), expected.items.map(\.value), "\(query)")
                    XCTAssertEqual(page.next, expected.next, "\(query)")
                    guard page.next == expected.next else { return }
                    found += page.items.count
                    cursor = expected.next
                } while cursor != nil
            }
        }
        XCTAssertGreaterThan(found, 3_000)
    }

    /// Prints how long 10,000 tasks take. The numbers count only on an iPhone, so nothing here fails because of them.
    func testTenThousandTasks() async throws {
        @discardableResult
        func measure<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
            let start = ContinuousClock.now
            let result = try await work()
            print("MEASURE \(name): \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])))")
            return result
        }
        let moment = Moment(now, in: .gmt)
        let day = moment.today
        let projects = try (0..<20).map { try Project(title: "Project \($0)", createdAt: now, updatedAt: now) }
        let tasks = try (0..<10_000).map { index in
            try TaskItem(
                title: "Task \(index)", notes: "Some notes", projectID: projects[index % 20].id,
                plannedDay: index % 500 == 0 ? day : nil, sortOrder: index, createdAt: now, updatedAt: now
            )
        }
        do {
            let store = try DatabaseStore(directory: directory)
            try await measure("save 10,020 records together") {
                try await store.apply(ChangeSet(action: "test", edits: projects.map { .create($0) } + tasks.map { .create($0) }, at: now))
            }
            try await store.pool.close()
        }
        let store = try await measure("open") { try DatabaseStore(directory: directory) }
        let lists = PlanningLists(store)
        _ = try await measure("one project, first page") { try await store.page(TaskItem.self, .tasks(TaskFilter(project: .to(projects[3].id)))) }
        let first = try await measure("Today, first time") { try await lists.today(at: moment) }
        let second = try await measure("Today, again") { try await lists.today(at: moment) }
        XCTAssertEqual(first, second)
        let hours = WorkingHoursRule.defaultMondayToFriday.map { Edit.create($0) }
        try await store.apply(ChangeSet(action: "x", edits: hours, at: now))
        let times = try await measure("suggest times") { try await lists.suggestTimes(for: tasks[5].id, duration: 3_600, at: moment) }
        XCTAssertFalse(times.suggestions.isEmpty)
        _ = try await measure("next reminders") {
            try await ReminderPlanner(store).next(defaults: ReminderDefaults(deadlineOffset: -3_600, remindsOfRoutines: true), at: moment)
        }
        var changed = try await store.find(TaskItem.self, tasks[5].id)!
        changed.value.title = "Changed"
        try await measure("save one task") { try await store.apply(ChangeSet(action: "test", edits: [.update(changed)], at: now)) }
        let child = try TaskItem(title: "Child", parentTaskID: tasks[0].id, createdAt: now, updatedAt: now)
        try await measure("add a subtask") { try await store.apply(ChangeSet(action: "test", edits: [.create(child)], at: now)) }
        let data = try await measure("export") { try await store.export() }
        let other = try DatabaseStore(directory: makeTestDirectory())
        let entry = try await measure("import") { try await other.importRecords(from: data, at: now) }
        XCTAssertEqual(entry?.changes.count, 10_021 + hours.count)
    }
}
