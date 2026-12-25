import Foundation
import Domain
import Application
import Persistence

// Starts copies of itself, kills them at random moments, and looks at what they left. Usage: kill-check [rounds]

struct Failed: Error, CustomStringConvertible { let description: String }

func expect(_ condition: Bool, _ text: @autoclosure () -> String) throws { if !condition { throw Failed(description: text()) } }

let now = Date(timeIntervalSince1970: 1_800_000_000)
let arguments = CommandLine.arguments

/// Without a buffer, so that nothing said is lost when the process is killed.
func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }

func newDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kill-check-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

func start(_ mode: String, _ directory: URL) throws -> (Process, Pipe) {
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? arguments[0])
    process.arguments = [mode, directory.path]
    process.standardOutput = output
    try process.run()
    return (process, output)
}

/// Kills the process after a random time and returns the lines it had written.
func killed(_ mode: String, _ directory: URL, within milliseconds: ClosedRange<Int>) throws -> [String] {
    let (process, output) = try start(mode, directory)
    // The first line says that it is ready.
    var data = output.fileHandleForReading.availableData
    usleep(UInt32(Int.random(in: milliseconds) * 1_000))
    kill(process.processIdentifier, SIGKILL)
    data += output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try expect(process.terminationReason == .uncaughtSignal, "\(mode) ended by itself")
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

func all<Value: Storable>(_ type: Value.Type, _ query: RecordQuery, in store: DatabaseStore) async throws -> [Value] {
    var found: [Value] = [], cursor: PageCursor?
    repeat {
        let page = try await store.page(type, query, after: cursor, limit: 200)
        found += page.items.map(\.value)
        cursor = page.next
    } while cursor != nil
    return found
}

/// Adds two tasks and a dependency between them at a time, and says so after each.
func write(_ directory: URL) async throws {
    let store = try DatabaseStore(directory: directory)
    say("ready")
    while true {
        let a = try TaskItem(title: "a", notes: String(repeating: "x", count: 2_000), createdAt: now, updatedAt: now)
        let b = try TaskItem(title: "b", createdAt: now, updatedAt: now)
        let link = try TaskDependency(taskID: a.id, dependsOnTaskID: b.id, createdAt: now)
        let entry = try await store.apply(ChangeSet(action: "test", edits: [.create(a), .create(b), .create(link)], at: now))
        say(entry.id.uuidString)
    }
}

/// Goes back and forth between two states.
func restore(_ directory: URL) async throws {
    let store = try DatabaseStore(directory: directory)
    let backups = Backups(directory: directory.appendingPathComponent("backups"))
    let states = try backups.all().filter { $0.day != nil }
    say("ready")
    while true { for state in states { try await backups.restore(state, into: store) } }
}

func checkWriting(rounds: Int) async throws {
    let directory = try newDirectory()
    var confirmed = 0, extra = 0
    for _ in 0..<rounds {
        let lines = try killed("write", directory, within: 0...100).dropFirst()
        let store = try DatabaseStore(directory: directory)
        // The last line may be cut off.
        let ids = lines.compactMap(UUID.init(uuidString:))
        for id in ids {
            let state = try await store.undoState(of: id)
            try expect(state == .available, "a confirmed change is gone")
        }
        confirmed += ids.count
        let tasks = try await all(TaskItem.self, .tasks(TaskFilter()), in: store).count
        let links = try await all(TaskDependency.self, .allDependencies, in: store).count
        try expect(tasks == 2 * links, "half a change: \(tasks) tasks, \(links) dependencies")
        let last = try await store.history(of: nil, before: nil, limit: 1).first?.version.number ?? 0
        try expect(last == links, "\(links) changes, but the history says \(last)")
        try expect(links >= confirmed, "\(confirmed) confirmed, \(links) found")
        extra = links - confirmed
    }
    try expect(confirmed > rounds, "too few changes to say anything: \(confirmed)")
    print("writing: \(rounds) kills, \(confirmed) confirmed changes, all there. \(extra) more were saved just before the kill")
}

func checkRestoring(rounds: Int) async throws {
    let directory = try newDirectory(), folder = directory.appendingPathComponent("backups")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let backups = Backups(directory: folder)
    let store = try DatabaseStore(directory: directory)
    var states: Set<Data> = []
    for day in 1...2 {
        let tasks = try (0..<200 * day).map { try TaskItem(title: "\(day) \($0)", notes: String(repeating: "x", count: 1_000), createdAt: now, updatedAt: now) }
        try await store.apply(ChangeSet(action: "test", edits: tasks.map { .create($0) }, at: now))
        try await backups.make(of: store, on: LocalDay(year: 2026, month: 12, day: day))
        states.insert(try await store.export())
    }
    var seen: [Data: Int] = [:]
    for _ in 0..<rounds {
        _ = try killed("restore", directory, within: 0...120)
        let state = try await DatabaseStore(directory: directory).export()
        try expect(states.contains(state), "neither the one state nor the other")
        seen[state, default: 0] += 1
        try expect(try backups.all().filter { $0.day != nil }.count == 2, "a backup is gone")
    }
    try expect(seen.count == 2, "only one state was ever seen")
    print("restoring: \(rounds) kills, always one of the two complete states (\(seen.values.sorted()))")
}

func checkOpening(rounds: Int) async throws {
    for _ in 0..<rounds {
        let directory = try newDirectory()
        let processes = try (0..<8).map { _ in try start("open", directory) }
        for (process, _) in processes { process.waitUntilExit() }
        try expect(processes.allSatisfy { $0.0.terminationStatus == 0 }, "a process could not open the new database")
        let count = try await all(TaskItem.self, .tasks(TaskFilter()), in: DatabaseStore(directory: directory)).count
        try expect(count == 8, "\(count) of 8 tasks")
    }
    print("opening: \(rounds) times 8 processes created the database together")
}

switch arguments.dropFirst().first {
case "write": try await write(URL(fileURLWithPath: arguments[2]))
case "restore": try await restore(URL(fileURLWithPath: arguments[2]))
case "open":
    let store = try DatabaseStore(directory: URL(fileURLWithPath: arguments[2]))
    try await store.apply(ChangeSet(action: "test", edits: [.create(try TaskItem(title: "T", createdAt: now, updatedAt: now))], at: now))
case let rounds:
    let rounds = rounds.flatMap(Int.init) ?? 200
    do {
        try await checkWriting(rounds: rounds)
        try await checkRestoring(rounds: rounds / 4)
        try await checkOpening(rounds: rounds / 10)
    } catch {
        print("FAILED: \(error)")
        exit(1)
    }
}
