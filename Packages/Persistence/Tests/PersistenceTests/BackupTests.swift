import XCTest
import Domain
import Application
import GRDB
@testable import Persistence

final class BackupTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let directory = makeTestDirectory()
    private lazy var backups = Backups(directory: directory)
    private lazy var store = try! DatabaseStore(directory: makeTestDirectory())

    private func day(_ offset: Int) -> LocalDay { try! LocalDay(year: 2026, month: 12, day: 25).adding(days: offset) }

    @discardableResult
    private func add(_ title: String) async throws -> TaskItem {
        let task = try TaskItem(title: title, createdAt: now, updatedAt: now)
        try await store.apply(ChangeSet(action: "test", edits: [.create(task)], at: now))
        return task
    }

    private func titles(_ store: DatabaseStore) async throws -> Set<String> {
        Set(try await store.page(TaskItem.self, .tasks(TaskFilter()), limit: 200).items.map(\.value.title))
    }

    private func assertThrows(_ expected: StorageError, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? StorageError, expected, "\(error)", line: line)
        }
    }

    // MARK: Which ones are kept

    func testSevenDaysAndFourWeeksAreKept() throws {
        // Simulates a year, with one backup each day.
        var days: Set<LocalDay> = []
        for offset in 0..<365 {
            days.insert(day(offset))
            days = Backups.kept(Array(days))
            XCTAssertTrue(days.isSuperset(of: (max(0, offset - 6)...offset).map(day)))
            XCTAssertLessThanOrEqual(days.count, 11)
            // Never a long gap: something from each of the last weeks.
            if offset >= 35 {
                XCTAssertEqual(days.count, 11)
                XCTAssertGreaterThanOrEqual(days.min()!, day(offset - 41))
                XCTAssertLessThanOrEqual(days.min()!, day(offset - 22))
            }
        }
        // The app was not opened for months: the old ones stay.
        XCTAssertEqual(Backups.kept([day(0), day(200), day(201)]), [day(0), day(200), day(201)])
    }

    func testABackupIsMadeOnceADayAndOldOnesGo() async throws {
        let other = directory.appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: other)
        // Left by a backup that was interrupted.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("working/unfinished"), withIntermediateDirectories: true)
        for offset in 0..<20 {
            let made = try await backups.make(of: store, on: day(offset)), again = try await backups.make(of: store, on: day(offset))
            XCTAssertTrue(made)
            XCTAssertFalse(again)
        }
        let days = try backups.all().map(\.day)
        XCTAssertEqual(Set(days), Backups.kept((0..<20).map(day)))
        XCTAssertEqual(days.first, day(19))
        // Nothing else was touched or left behind.
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, days.count + 1)
        XCTAssertTrue(files.contains("notes.txt"))
    }

    // MARK: Restoring

    func testRestoringReturnsEverythingAndCanBeTakenBack() async throws {
        let kept = try await add("Kept")
        let entry = try await store.history(of: nil, before: nil, limit: 1)[0]
        try await backups.make(of: store, on: day(0))
        var renamed = try await store.find(TaskItem.self, kept.id)!
        renamed.value.title = "Renamed"
        try await store.apply(ChangeSet(action: "test", edits: [.update(renamed)], at: now))
        try await add("Later")
        let latest = try await store.find(TaskItem.self, kept.id)!
        let changes = await store.changes()

        try await backups.restore(backups.all()[0], into: store)
        let restored = try await titles(store), history = try await store.history(of: nil, before: nil, limit: 10)
        XCTAssertEqual(restored, ["Kept"])
        XCTAssertEqual(history, [entry])
        var iterator = changes.makeAsyncIterator()
        let announced = await iterator.next()
        XCTAssertEqual(announced?.count, 2)

        // A screen that still shows the old state cannot overwrite the restored one, whatever happens next.
        for _ in 0..<5 {
            var item = try await store.find(TaskItem.self, kept.id)!
            XCTAssertNotEqual(item.version, latest.version)
            item.value.title += "+"
            try await store.apply(ChangeSet(action: "test", edits: [.update(item)], at: now))
        }

        let before = try XCTUnwrap(backups.all().last)
        XCTAssertNil(before.day)
        try await backups.restore(before, into: store)
        let back = try await titles(store)
        XCTAssertEqual(back, ["Renamed", "Later"])
    }

    func testTagsSurviveBackupAndRestore() async throws {
        let task = try TaskItem(title: "Shop", tags: ["errands", "home"], createdAt: now, updatedAt: now)
        try await store.apply(ChangeSet(action: "test", edits: [.create(task)], at: now))
        try await backups.make(of: store, on: day(0))
        var edited = try await store.find(TaskItem.self, task.id)!
        edited.value.tags = []
        try await store.apply(ChangeSet(action: "test", edits: [.update(edited)], at: now))
        try await backups.restore(backups.all()[0], into: store)
        let restored = try await store.find(TaskItem.self, task.id)?.value
        XCTAssertEqual(restored?.tags, ["errands", "home"])
        let filtered = try await store.page(TaskItem.self, .tasks(TaskFilter(tags: ["home"]))).items.map(\.value.id)
        XCTAssertEqual(filtered, [task.id])
    }

    func testABackupOfADamagedOrNewerFileChangesNothing() async throws {
        try await add("Here")
        try await backups.make(of: store, on: day(0))
        let good = try backups.all()[0]
        // Damage in the middle, where opening alone does not notice it.
        var data = try Data(contentsOf: good.file)
        data.replaceSubrange(data.count / 2..<data.count / 2 + 9_000, with: Data(repeating: 255, count: 9_000))
        let damaged = Backups.Backup(day: day(1), file: directory.appendingPathComponent("\(day(1)).sqlite"))
        try data.write(to: damaged.file)
        let empty = Backups.Backup(day: day(2), file: directory.appendingPathComponent("\(day(2)).sqlite"))
        try Data().write(to: empty.file)
        let newer = Backups.Backup(day: day(3), file: directory.appendingPathComponent("\(day(3)).sqlite"))
        try FileManager.default.copyItem(at: good.file, to: newer.file)
        let queue = try DatabaseQueue(path: newer.file.path)
        try await queue.write { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('future')") }
        try queue.close()
        for (backup, error) in [(damaged, StorageError.damagedDatabase), (empty, .damagedDatabase), (newer, .newerVersion)] {
            await assertThrows(error) { try await self.backups.restore(backup, into: self.store) }
            let after = try await titles(store)
            XCTAssertEqual(after, ["Here"])
        }
        // Nothing unfinished remains, and no copy was made for a restore that did not happen.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { !$0.hasPrefix("20") }, [])
    }

    /// Both have the same task at the same version, with different content.
    func testABackupOfAnotherDatabaseReplacesWhatWasReadBefore() async throws {
        var task = try await add("Mine")
        let other = try DatabaseStore(directory: makeTestDirectory())
        task.title = "Theirs"
        try await other.apply(ChangeSet(action: "test", edits: [.create(task)], at: now))
        try await backups.make(of: other, on: day(0))
        let before = try await titles(store)
        XCTAssertEqual(before, ["Mine"])
        try await backups.restore(backups.all()[0], into: store)
        let after = try await titles(store)
        XCTAssertEqual(after, ["Theirs"])
    }

    /// One wrong letter, which leaves a file that opens and reads without an error.
    func testSmallDamageIsNoticedToo() async throws {
        let task = try await add("Here")
        try await backups.make(of: store, on: day(0))
        let good = try Data(contentsOf: backups.all()[0].file), id = Data(task.id.uuidString.utf8)
        var from = good.startIndex, refused = 0
        while let place = good.range(of: id, in: from..<good.endIndex) {
            from = place.upperBound
            var data = good
            data[place.upperBound - 1] = data[place.upperBound - 1] == 65 ? 66 : 65
            let damaged = Backups.Backup(day: day(1), file: directory.appendingPathComponent("\(day(1)).sqlite"))
            try data.write(to: damaged.file)
            do {
                try await backups.restore(damaged, into: store)
            } catch StorageError.damagedDatabase {
                refused += 1
            }
        }
        // In the table or in one of its indexes.
        XCTAssertGreaterThanOrEqual(refused, 3)
    }

    func testABackupWhileWritingIsConsistent() async throws {
        let store = store, backups = backups, now = now
        let first = try await add("0")
        let writing = Task {
            for index in 1...200 {
                // Always both together.
                let task = try TaskItem(title: "\(index)", createdAt: now, updatedAt: now)
                let dependency = try TaskDependency(taskID: task.id, dependsOnTaskID: first.id, createdAt: now)
                try await store.apply(ChangeSet(action: "test", edits: [.create(task), .create(dependency)], at: now))
            }
        }
        for offset in 0..<6 { try await backups.make(of: store, on: day(offset)) }
        try await writing.value
        for backup in try backups.all() {
            let copy = try DatabaseStore(directory: makeTestDirectory())
            try await backups.restore(backup, into: copy)
            let tasks = try await titles(copy).count
            let dependencies = try await copy.pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM record WHERE kind = 'dependency'")! }
            XCTAssertGreaterThanOrEqual(tasks, 1)
            if tasks < 200 { XCTAssertEqual(tasks, dependencies + 1) }
        }
    }

    // MARK: Export and import

    func testExportAndImportWithoutDifferences() async throws {
        var random = SeededRandom(state: 3)
        let example = try Example(now: now, copies: 5, using: &random)
        try await example.fill(store)
        let data = try await store.export()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("{\"kind") }
        let kinds = lines.map { $0.split(separator: "\"")[2 + 1] }
        XCTAssertEqual(kinds, kinds.sorted())
        XCTAssertEqual(lines.count, example.ids.count + kinds.count { $0 == "trashEntry" })
        let copy = try DatabaseStore(directory: makeTestDirectory())
        let entry = try await copy.importRecords(from: data, at: now)
        let again = try await copy.export()
        XCTAssertEqual(again, data)
        for id in example.ids {
            let original = try await store.record(id)?.value, copied = try await copy.record(id)?.value
            XCTAssertNotNil(original)
            XCTAssertEqual(copied, original)
        }
        // Nothing twice, and undo takes all of it back.
        let second = try await copy.importRecords(from: data, at: now)
        XCTAssertNil(second)
        try await copy.undo(try XCTUnwrap(entry).id, at: now)
        let left = try await copy.pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM record")! }
        XCTAssertEqual(left, 0)
    }

    func testAWrongFileImportsNothing() async throws {
        let item = try await add("Here")
        try await add("Also")
        let text = String(decoding: try await store.export(), as: UTF8.self)
        let other = try DatabaseStore(directory: makeTestDirectory())
        let missing = #"{"format":"calender-export","version":1,"records":[{"kind":"dependency","content":{"id":"\#(UUID())","taskID":"\#(UUID())","dependsOnTaskID":"\#(UUID())","createdAt":0}}]}"#
        let lines = text.split(separator: "\n").map(String.init)
        let secondIsEmpty = text.replacingOccurrences(of: lines[2].contains("Here") ? "\"Here\"" : "\"Also\"", with: "\"\"")
        let cases: [(String, StorageError)] = [
            ("", .unreadableExport(record: nil)), ("{}", .unreadableExport(record: nil)),
            (String(text.dropLast(20)), .unreadableExport(record: nil)),
            (text.replacingOccurrences(of: "calender-export", with: "other"), .unreadableExport(record: nil)),
            (text.replacingOccurrences(of: "\"version\":1", with: "\"version\":2"), .newerVersion),
            (secondIsEmpty, .unreadableExport(record: 2))
        ]
        for (text, error) in cases {
            await assertThrows(error) { try await other.importRecords(from: Data(text.utf8), at: self.now) }
        }
        do {
            try await other.importRecords(from: Data(missing.utf8), at: now)
            XCTFail("Expected an error")
        } catch StoreError.missingReference {}
        let nothing = try await titles(other)
        XCTAssertEqual(nothing, [])

        // The same task with another title is not overwritten.
        let changed = Data(text.replacingOccurrences(of: "\"Here\"", with: "\"There\"").utf8)
        await assertThrows(.alreadyExists(item.recordID)) { try await self.store.importRecords(from: changed, at: self.now) }
    }
}
