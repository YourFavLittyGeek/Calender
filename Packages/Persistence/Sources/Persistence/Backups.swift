import Foundation
import Domain
import GRDB

/// Copies of the whole database, with history and proposals: the newest 7 days, and before them the last day of each of
/// 4 weeks.
///
/// They protect against mistakes and a damaged file, not against losing the iPhone. What was deleted permanently stays in
/// older copies until they are replaced.
public struct Backups: Sendable {
    public struct Backup: Hashable, Sendable {
        /// Nil for the copy that was made before the last restore.
        public let day: LocalDay?
        public let file: URL
    }

    static let dailyCount = 7, weeklyCount = 4
    private static let beforeRestore = "before-restore.sqlite"
    private let directory: URL

    /// - Parameter directory: Must exist, and be used by one store only. Files that are not backups are left alone.
    public init(directory: URL) { self.directory = directory }

    /// Newest first, and last the copy made before a restore.
    public func all() throws -> [Backup] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let daily = files.compactMap { file in Self.day(file.lastPathComponent).map { Backup(day: $0, file: file) } }
        return daily.sorted { $0.day! > $1.day! }
            + files.filter { $0.lastPathComponent == Self.beforeRestore }.map { Backup(day: nil, file: $0) }
    }

    /// Makes the backup of `day` if there is none, and removes the ones that are no longer needed. Call it once a day.
    /// - Returns: False if there was one already.
    @discardableResult
    public func make(of store: DatabaseStore, on day: LocalDay) async throws -> Bool {
        try await store.withoutInterruption { store in
            guard try !all().contains(where: { $0.day == day }) else { return false }
            try withWorkingFolder { try copy(store, to: "\(day).sqlite", through: $0) }
            // Only now that the new one is complete.
            let backups = try all().filter { $0.day != nil }
            let kept = Self.kept(backups.compactMap(\.day))
            for backup in backups where !kept.contains(backup.day!) { try FileManager.default.removeItem(at: backup.file) }
            return true
        }
    }

    /// Returns everything to how it was in `backup`. The present state is kept as a backup first.
    ///
    /// The backup is checked before anything changes. If it is damaged or something fails, everything stays as it is.
    public func restore(_ backup: Backup, into store: DatabaseStore) async throws {
        try await store.withoutInterruption { store in
            try withWorkingFolder { folder in
                // Works on a copy: the backup itself never changes, and it may be the file that the next step replaces.
                let copied = folder.appendingPathComponent("backup")
                try FileManager.default.copyItem(at: backup.file, to: copied)
                let source = try Self.checked(copied)
                try copy(store, to: Self.beforeRestore, through: folder)
                try store.replaceContent(with: source)
                try source.close()
            }
        }
    }

    /// Always the same folder, so what an interrupted backup left is removed by the next one.
    private func withWorkingFolder(_ work: (URL) throws -> Void) throws {
        let folder = directory.appendingPathComponent("working")
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder)
    }

    /// Gets its name only when it is complete and checked, so a file with the name of a backup is always a good one.
    private func copy(_ store: isolated DatabaseStore, to name: String, through folder: URL) throws {
        let unfinished = folder.appendingPathComponent("unfinished")
        try store.pool.vacuum(into: unfinished.path)
        try Self.checked(unfinished).close()
        let handle = try FileHandle(forUpdating: unfinished)
        try handle.synchronize()
        try handle.close()
        guard rename(unfinished.path, directory.appendingPathComponent(name).path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Opens a copy, looks for damage and brings its tables up to date.
    private static func checked(_ file: URL) throws -> DatabaseQueue {
        try DatabaseStore.reportingDamage {
            let database = try DatabaseQueue(path: file.path)
            let isSound = try database.read { db in
                try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"]
                    && Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil
                    && db.tableExists("grdb_migrations")
            }
            guard isSound else { throw StorageError.damagedDatabase }
            try DatabaseStore.migrate(database)
            return database
        }
    }

    private static func day(_ name: String) -> LocalDay? {
        guard name.hasSuffix(".sqlite") else { return nil }
        let parts = name.dropLast(7).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              let found = try? LocalDay(year: year, month: month, day: day), "\(found).sqlite" == name else { return nil }
        return found
    }

    /// Of the days before the newest 7, the last one in each week.
    static func kept(_ days: [LocalDay]) -> Set<LocalDay> {
        let days = days.sorted(by: >)
        var kept = Set(days.prefix(dailyCount)), weeks: Set<Int> = []
        for day in days.dropFirst(dailyCount) {
            // Weeks begin on Monday; 1 January 1970 was a Thursday.
            if weeks.count < weeklyCount, weeks.insert((day.daysSinceEpoch + 3) / 7).inserted { kept.insert(day) }
        }
        return kept
    }
}
