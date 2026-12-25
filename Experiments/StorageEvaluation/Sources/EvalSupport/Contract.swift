import Foundation
import Domain

/// A stored value with the row version it was read at. Versions are local to one database and never exported.
public struct Versioned<Value> {
    public var value: Value
    public var version: Int64
    public init(_ value: Value, version: Int64) {
        self.value = value
        self.version = version
    }
}

public enum StoreError: Error, Equatable {
    case notFound(UUID)
    case conflict(id: UUID, expected: Int64, found: Int64?)
    case legacyTimeZoneRequired
    /// Another process kept the store locked while it opened or migrated it.
    case initializationTimedOut
    /// The store was written by a newer version of the app.
    case newerSchema
}

public enum SearchMode: String, CaseIterable, Sendable {
    /// Original columns, with no search-specific storage.
    case baseline
    /// A stored folded copy of the text. Possible in both candidates.
    case folded
    /// The best index the candidate offers that keeps the same matching rules.
    case indexed
}

public struct ProjectTree {
    public var project: Project
    public var tasks: [TaskItem]
    public var dependencies: [TaskDependency]
    public init(project: Project, tasks: [TaskItem], dependencies: [TaskDependency]) {
        self.project = project
        self.tasks = tasks
        self.dependencies = dependencies
    }
}

public struct StoreOptions {
    /// Time zone in which Phase 1 instants were written. Migration must refuse to guess it.
    public var legacyTimeZone: TimeZone?
    /// How long to wait for another connection's write, where the candidate allows setting it.
    public var busyTimeout: TimeInterval = 10
    public init(legacyTimeZone: TimeZone? = nil, busyTimeout: TimeInterval = 10) {
        self.legacyTimeZone = legacyTimeZone
        self.busyTimeout = busyTimeout
    }
}

/// What both candidates implement. Every method is one unit of work: it fully happens or it throws.
public protocol EvaluationStore: AnyObject {
    static var name: String { get }
    static var databaseFile: String { get }
    /// Opens the store, migrating it to the current schema first.
    init(directory: URL, options: StoreOptions) throws

    func task(_ id: UUID) throws -> Versioned<TaskItem>?
    /// Throws `StoreError.conflict` unless the stored version is still `version`.
    @discardableResult func update(_ task: TaskItem, expecting version: Int64) throws -> Int64
    /// Checks the hierarchy for cycles, then moves the task.
    func setParent(_ parentID: UUID?, of taskID: UUID, expecting version: Int64) throws

    func insert(_ task: TaskItem) throws
    /// Checks for duplicates, cycles, and links between a task and its own ancestors, then adds the dependency.
    func addDependency(_ dependency: TaskDependency) throws
    /// Permanently deletes a task with its subtree, their dependencies and their occurrence records.
    func deleteTree(root: UUID) throws

    func today(endOfDay: Date, day: LocalDay) throws -> [TaskItem]
    func filter(categoryID: UUID, minimumPriority: Priority, status: TaskStatus, limit: Int) throws -> [TaskItem]
    func projectTree(_ id: UUID) throws -> ProjectTree
    /// Returns nil when the candidate has no such mode.
    func search(_ query: String, mode: SearchMode, limit: Int?) throws -> [TaskItem]?
    @discardableResult func completeTree(root: UUID, at date: Date) throws -> Int
    /// Resets a tree completed by `completeTree`, for repeated measurements.
    func reopenTree(root: UUID, at date: Date) throws

    func importArchive(_ archive: Archive) throws
    func exportArchive() throws -> Archive

    /// Writes one number to a project and all of its tasks.
    func writeGeneration(_ generation: Int, project: UUID) throws
    func readGenerations(project: UUID) throws -> Set<String>

    /// Permanently deletes a task and its subtree, reads through the pending deletion, then rolls back.
    /// Afterwards makes and saves an unrelated change on the same connection.
    func deleteThenRollBack(root: UUID, unrelated: UUID) throws
    /// Tries to store invalid data directly, bypassing application checks, and reports what the database did.
    static func probeConstraints(directory: URL, report: (_ rule: String, _ outcome: String) -> Void) throws
    static func tamper(directory: URL, _ change: SchemaTamper) throws -> Bool
    static func editThroughLongLivedContext(directory: URL, task: UUID) throws -> String?
    /// Makes a consistent copy while the store is in use, or returns false if there is no supported way.
    func onlineBackup(to directory: URL) throws -> Bool

    /// Creates a schema version 1 store: deadlines and occurrence records are JSON inside their owner.
    /// `raw` replaces those JSON values for the given owners, to plant payloads written by older code.
    static func createVersion1(directory: URL, archive: Archive, rawExceptions: [UUID: String], rawDeadlines: [UUID: String]) throws
}

public enum SchemaTamper { case harmlessChange, newerVersion }

extension EvaluationStore {
    /// Changes the schema on a separate raw connection, as another process would. False when there is no way to.
    public static func tamper(directory: URL, _ change: SchemaTamper) throws -> Bool { false }
    /// Edits through a context that already held the record before another connection changed it.
    public static func editThroughLongLivedContext(directory: URL, task: UUID) throws -> String? { nil }
}

/// A lock between processes, released by the system even if its holder is killed.
public func withFileLock<T>(_ url: URL, timeout: TimeInterval, _ body: () throws -> T) throws -> T {
    let file = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard file >= 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { close(file) }
    let deadline = Date().addingTimeInterval(timeout)
    while flock(file, LOCK_EX | LOCK_NB) != 0 {
        if Date() > deadline { throw StoreError.initializationTimedOut }
        usleep(1_000)
    }
    return try body()
}

/// Deterministic failure injection. Candidates call `hit` at each step inside a unit of work.
public enum Failpoint {
    public struct Injected: Error { public init() {} }
    nonisolated(unsafe) public static var handler: ((_ name: String, _ count: Int) throws -> Void)?
    nonisolated(unsafe) private static var counts: [String: Int] = [:]

    public static func arm(_ handler: @escaping (String, Int) throws -> Void) {
        counts = [:]
        self.handler = handler
    }

    public static func disarm() { handler = nil }

    public static func hit(_ name: String) throws {
        guard let handler else { return }
        counts[name, default: 0] += 1
        try handler(name, counts[name]!)
    }

    /// Ends the process at once, with no cleanup, like the system killing an app.
    public static func killProcess() -> Never {
        kill(getpid(), SIGKILL)
        while true { sleep(1) }
    }
}

/// The single definition of a match that every search mode must agree with: the folded query appears, code point by
/// code point, in the folded title or the folded notes. Folding ignores case, accents and character width.
public enum SearchText {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    public static func stored(title: String, notes: String) -> String { fold(title) + "\n" + fold(notes) }

    public static func matches(foldedQuery: String, title: String, notes: String) -> Bool {
        fold(title).range(of: foldedQuery, options: .literal) != nil
            || fold(notes).range(of: foldedQuery, options: .literal) != nil
    }
}

/// Text forms stored in the database. Local days and times are stored as text, never as instants.
public enum Stored {
    public static func text(_ value: LocalDateTime) -> String {
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return "\(value.day)T\(two(value.hour)):\(two(value.minute)):\(two(value.second))"
    }

    public static func localDateTime(_ text: String) throws -> LocalDateTime {
        let parts = text.split(separator: "T")
        let time = parts.count == 2 ? parts[1].split(separator: ":").compactMap { Int($0) } : []
        guard time.count == 3 else { throw CocoaError(.coderReadCorrupt) }
        return try LocalDateTime(day: localDay(String(parts[0])), hour: time[0], minute: time[1], second: time[2])
    }

    public static func localDay(_ text: String) throws -> LocalDay {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw CocoaError(.coderReadCorrupt) }
        return try LocalDay(year: parts[0], month: parts[1], day: parts[2])
    }

    public static func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    /// Decodes a payload that may predate local days. Refuses to guess the time zone of such a payload.
    public static func decodeLegacy<T: Decodable>(_ type: T.Type, _ json: String, timeZone: TimeZone?) throws -> T {
        let decoder = JSONDecoder()
        if hasLegacyLocalInstants(json) {
            guard let timeZone else { throw StoreError.legacyTimeZoneRequired }
            decoder.userInfo[.legacyTimeZone] = timeZone
        }
        return try decoder.decode(type, from: Data(json.utf8))
    }

    /// True for Phase 1 payloads that stored a local day or time as an instant. A recurrence `endDate` is not
    /// included: it is preserved as an instant and needs no time zone.
    public static func hasLegacyLocalInstants(_ json: String) -> Bool {
        json.contains("\"originalDate\"") || json.contains("\"overrideDate\"") || json.contains("\"startDate\"")
            || (json.contains("\"dueDate\"") && json.contains("\"isAllDay\":true"))
    }
}
