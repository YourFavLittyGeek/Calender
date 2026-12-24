import Foundation
import Domain
import EvalSupport

/// Processes that the checks start, race against each other, and kill.
enum Workers {
    static func run(_ name: String, _ type: any EvaluationStore.Type, _ arguments: [String]) throws {
        let directory = URL(fileURLWithPath: arguments[0])
        switch name {
        case "generations": try generations(type, directory, project: UUID(uuidString: arguments[1])!, from: Int(arguments[2])!)
        case "import": try importing(type, directory, killAt: Int(arguments[1])!, scale: Scale(rawValue: arguments[2])!)
        case "migrate": try migrate(type, directory, failpoint: arguments[1], count: Int(arguments[2])!, kill: arguments[3] == "kill")
        case "create-v1": try createVersion1(type, directory, scale: Scale(rawValue: arguments[1])!, legacy: arguments[2] == "legacy")
        case "increment": try increment(type, directory, task: UUID(uuidString: arguments[1])!, times: Int(arguments[2])!)
        case "integrity": print(try type.init(directory: directory, options: StoreOptions()).exportArchive().recordCount)
        case "migrate-legacy": try Reliability.migrateLegacyOnDevice(type, directory)
        case "zones": try zones(type, directory)
        case "cold": try Bench.cold(type, directory, arguments[1], URL(fileURLWithPath: arguments[2]))
        default: fatalError("No worker named \(name)")
        }
    }

    /// Rewrites one project and all its tasks again and again. "b" is printed before a write and "c" after it.
    private static func generations(_ type: any EvaluationStore.Type, _ directory: URL, project: UUID, from start: Int) throws {
        let store = try type.init(directory: directory, options: StoreOptions())
        for generation in start... {
            print("b \(generation)")
            try store.writeGeneration(generation, project: project)
            print("c \(generation)")
        }
    }

    private static func importing(_ type: any EvaluationStore.Type, _ directory: URL, killAt: Int, scale: Scale) throws {
        let archive = try Dataset(scale).archive
        let store = try type.init(directory: directory, options: StoreOptions())
        if killAt > 0 { Failpoint.arm { _, count in if count == killAt { Failpoint.killProcess() } } }
        print("b")
        try store.importArchive(archive)
        print("c")
    }

    private static func migrate(_ type: any EvaluationStore.Type, _ directory: URL, failpoint: String, count: Int, kill: Bool) throws {
        Failpoint.arm { name, reached in
            guard name == failpoint, reached == count else { return }
            print("reached")
            if kill { Failpoint.killProcess() }
            throw Failpoint.Injected()
        }
        print("b")
        _ = try type.init(directory: directory, options: StoreOptions(legacyTimeZone: Fixtures.writingZone))
        print("c")
    }

    static func createVersion1(_ type: any EvaluationStore.Type, _ directory: URL, scale: Scale, legacy: Bool) throws {
        let data = try Dataset(scale)
        var exceptions: [UUID: String] = [:], deadlines: [UUID: String] = [:]
        if legacy {
            exceptions[Fixtures.legacyOwner(data.archive)] = Fixtures.phase1Exceptions(owner: Fixtures.legacyOwner(data.archive))
            deadlines[data.bigTreeRoot] = Fixtures.phase1Deadline
        }
        try type.createVersion1(directory: directory, archive: data.archive, rawExceptions: exceptions, rawDeadlines: deadlines)
    }

    /// Adds one to a counter held in the task's notes, retrying when told of a conflict.
    private static func increment(_ type: any EvaluationStore.Type, _ directory: URL, task: UUID, times: Int) throws {
        let store = try type.init(directory: directory, options: StoreOptions())
        var conflicts = 0, otherErrors: [String: Int] = [:]
        for _ in 0..<times {
            for attempt in 0... {
                guard var current = try store.task(task) else { throw StoreError.notFound(task) }
                current.value.notes = String((Int(current.value.notes) ?? 0) + 1)
                do {
                    try store.update(current.value, expecting: current.version)
                    break
                } catch StoreError.conflict { conflicts += 1 } catch {
                    otherErrors[String("\(error)".prefix(160)), default: 0] += 1
                    if attempt > 2_000 { throw error }
                }
            }
        }
        print("conflicts \(conflicts)")
        for (error, count) in otherErrors { print("error \(count) \(error)") }
    }

    /// Prints what the stored recurrence fixtures mean on a device in this process's time zone.
    private static func zones(_ type: any EvaluationStore.Type, _ directory: URL) throws {
        let archive = try type.init(directory: directory, options: StoreOptions()).exportArchive()
        for line in try Fixtures.meaning(of: archive) { print("day \(line)") }
        print("zone \(TimeZone.current.identifier)")
    }
}
