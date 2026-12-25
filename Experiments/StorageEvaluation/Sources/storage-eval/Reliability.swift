import Foundation
import Domain
import EvalSupport

struct Failed: Error, CustomStringConvertible {
    var description: String
    init(_ text: String) { description = text }
}

func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition { throw Failed(message()) }
}

/// Checks print "note" lines with what they saw. A check fails by throwing or by crashing.
enum Reliability {
    static let checks: [(name: String, body: (any EvaluationStore.Type, Scale) throws -> Void)] = [
        ("R1-error-at-every-step", errorAtEveryStep), ("R1-error-during-import", errorDuringImport), ("R1-disk-write-fails", diskWriteFails),
        ("R2-kill-during-writes", killDuringWrites), ("R2-kill-during-import", killDuringImport),
        ("R3-migrate-three-versions", migrate), ("R3-migrate-legacy-payloads", migrateLegacy),
        ("R4-error-during-migration", { try interruptMigration($0, $1, kill: false) }),
        ("R4-kill-at-migration-steps", { try interruptMigration($0, $1, kill: true) }),
        ("R4-kill-migration-at-random", killMigrationAtRandom),
        ("R5-export-import-export", roundTrip), ("R6-import-invalid-records", importInvalid),
        ("R7-conflict-two-connections", conflictTwoConnections), ("R7-conflict-inside-write", conflictInsideWrite),
        ("R7-four-processes", fourProcesses), ("R7-cycle-from-two-connections", cycleFromTwoConnections),
        ("R7-dependency-rules", dependencyRules), ("R7-dependency-cycle-from-two-connections", dependencyCycleFromTwoConnections),
        ("R7-parent-against-dependency", parentAgainstDependency),
        ("R8-delete-rollback-save", deleteRollback), ("R8-delete-tree", deleteTree), ("R9-old-payloads", oldPayloads), ("R9-time-zones", timeZones),
        ("S1-search-equivalence", searchEquivalence), ("I1-database-constraints", constraints), ("X1-backup-while-writing", backup),
        ("C1-race-to-create", raceToCreate), ("C2-race-to-migrate", { try raceToMigrate($0, $1, killing: false) }),
        ("C3-killed-while-initializing", { try raceToMigrate($0, $1, killing: true) }),
        ("C4-schema-changed-before-first-write", schemaChanged), ("C5-store-from-newer-version", newerVersion),
        ("L1-lock-not-used-by-everyone", lockBypassed), ("L2-long-lived-context", longLivedContext)
    ]

    static func run(candidateName: String, scale: Scale, output: URL, only: String?) throws {
        var rows = ["candidate\tscale\tcheck\tresult\tseconds\tdetail"]
        for (name, _) in checks where only.map(name.hasPrefix) ?? true {
            var result: ChildResult!
            let time = try milliseconds { result = try Child.run(["check", candidateName, name, scale.rawValue], timeout: 10_800) } / 1_000
            let notes = result.lines.filter { $0.hasPrefix("note\t") }.map { String($0.dropFirst(5)) }
            var detail = notes
            if !result.succeeded {
                let error = result.lines.last { $0.hasPrefix("ERROR\t") }.map { String($0.dropFirst(6)) }
                detail.append(error ?? "\(result.summary): " + result.lines.filter { !$0.hasPrefix("note\t") }.prefix(6).joined(separator: " / ").prefix(900))
            }
            let row = [candidateName, scale.rawValue, name, result.succeeded ? "PASS" : "FAIL", String(format: "%.1f", time), detail.joined(separator: " | ").replacingOccurrences(of: "\n", with: " ")]
            rows.append(row.joined(separator: "\t"))
            print(rows.last!)
            try Data((rows.joined(separator: "\n") + "\n").utf8).write(to: output)
        }
    }

    static func runCheck(_ name: String, _ type: any EvaluationStore.Type, _ scale: Scale) throws {
        try checks.first { $0.name == name }!.body(type, scale)
    }

    private static func note(_ text: String) { print("note\t\(text)") }

    private static func filled(_ type: any EvaluationStore.Type, _ data: Dataset, in directory: URL) throws -> any EvaluationStore {
        let store = try type.init(directory: directory, options: StoreOptions())
        try store.importArchive(data.archive)
        return store
    }

    private static func requireUnchanged(_ store: any EvaluationStore, _ expected: Archive, _ context: String) throws {
        let found = try store.exportArchive()
        try require(found == expected, "\(context): stored data differs. \(difference(found, expected))")
    }

    private static func difference(_ found: Archive, _ expected: Archive) -> String {
        func compare<T: Equatable & Identifiable>(_ name: String, _ a: [T], _ b: [T]) -> String? {
            if a == b { return nil }
            let first = zip(a, b).first { $0 != $1 }
            return "\(name): \(a.count) found, \(b.count) expected" + (first.map { ", first difference \($0) <> \($1)" } ?? "").prefix(700)
        }
        return [
            compare("categories", found.categories, expected.categories), compare("projects", found.projects, expected.projects),
            compare("tasks", found.tasks, expected.tasks), compare("dependencies", found.dependencies, expected.dependencies),
            compare("routines", found.routines, expected.routines), compare("occurrences", found.occurrences, expected.occurrences)
        ].compactMap { $0 }.joined(separator: "; ")
    }

    // MARK: R1 and R2, all or nothing

    private static func errorAtEveryStep(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            for step in 1...201 {
                Failpoint.arm { _, count in if count == step { throw Failpoint.Injected() } }
                do {
                    try store.completeTree(root: data.bigTreeRoot, at: Dataset.now)
                    throw Failed("Step \(step) was never reached")
                } catch is Failpoint.Injected {}
                Failpoint.disarm()
                if step % 10 == 1 || step > 195 { try requireUnchanged(store, data.archive, "After an error at step \(step)") }
            }
            try requireUnchanged(try type.init(directory: directory, options: StoreOptions()), data.archive, "After reopening")
            try require(try store.completeTree(root: data.bigTreeRoot, at: Dataset.now) == 201, "The store did not work after the errors")
        }
        note("201 steps; an error at each left all records unchanged")
    }

    private static func errorDuringImport(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let store = try type.init(directory: directory, options: StoreOptions())
            for step in [1, 2, 500, 999, 1_000] {
                Failpoint.arm { _, count in if count == step { throw Failpoint.Injected() } }
                do { try store.importArchive(data.archive) } catch is Failpoint.Injected {}
                Failpoint.disarm()
                try requireUnchanged(store, Archive(), "After an error at record \(step)")
            }
            try store.importArchive(data.archive)
            try requireUnchanged(store, data.archive, "Import after the errors")
        }
    }

    /// Caps the size of files this process may write, so the database's own writes fail as on a full disk.
    private static func diskWriteFails(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        signal(SIGXFSZ, SIG_IGN)
        #if os(Linux)
        let resource = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        #else
        let resource = RLIMIT_FSIZE
        #endif
        var original = rlimit()
        getrlimit(resource, &original)
        let data = try Dataset(.typical)
        try withDirectory { directory in
            var errors: Set<String> = []
            var hits = 0
            var store: (any EvaluationStore)? = try filled(type, data, in: directory)
            func size(_ suffix: String) -> Int {
                (try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(type.databaseFile + suffix).path)[.size] as? Int) ?? 0
            }
            for extra in [0, 4_096, 20_000, 60_000, 120_000, 250_000] {
                var limited = original
                // Reopening first empties the log, so writes start near the beginning of a small file.
                store = nil
                store = try type.init(directory: directory, options: StoreOptions())
                limited.rlim_cur = rlim_t(size("-wal") + extra)
                setrlimit(resource, &limited)
                do { try store!.writeGeneration(extra + 1, project: data.largestProject) } catch {
                    hits += 1
                    errors.insert(String("\(error)".prefix(140)))
                }
                setrlimit(resource, &original)
                let seen = try store!.readGenerations(project: data.largestProject)
                let whole = hits > 0 && seen.count > 1 && !seen.contains { $0.hasPrefix("gen") } || seen.count == 1
                try require(whole, "A failed write left a mixture: \(seen.count) values")
            }
            try require(hits > 0, "The write limit was never hit")
            store = nil
            let reopened = try type.init(directory: directory, options: StoreOptions())
            try reopened.writeGeneration(999, project: data.largestProject)
            try require(try reopened.readGenerations(project: data.largestProject) == ["gen 999"], "The store did not recover")
            try require(try reopened.exportArchive().recordCount == data.archive.recordCount, "Records were lost")
            note("\(hits) of 6 writes failed: \(errors.sorted().joined(separator: "; "))")
        }
    }

    private static func killDuringWrites(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(scale)
        var random = SeededGenerator(7)
        try withDirectory { directory in
            var store: (any EvaluationStore)? = try filled(type, data, in: directory)
            let single = try milliseconds { try store!.writeGeneration(0, project: data.largestProject) }
            store = nil
            var inFlight = 0, committed = 0, landed = 0
            for round in 1...200 {
                let base = round * 1_000
                let child = try Child(["generations", type.name, directory.path, data.largestProject.uuidString, "\(base)"])
                while child.isRunning, !child.output.contains("b \(base)") { usleep(1_000) }
                usleep(UInt32(Double.random(in: 0...(single * 2_500), using: &random)))
                child.kill()
                let result = child.wait()
                try require(result.signal == SIGKILL, "Round \(round): the writer ended by itself, \(result.summary): \(result.output.suffix(300))")
                func last(_ kind: String) -> Int? { result.lines.last { $0.hasPrefix(kind) }.flatMap { Int($0.dropFirst(2)) } }
                let begun = last("b ")!, acknowledged = last("c ")
                if acknowledged != begun { inFlight += 1 }
                let after = try type.init(directory: directory, options: StoreOptions()).readGenerations(project: data.largestProject)
                try require(after.count == 1, "Round \(round): half applied, \(after.count) different values")
                let value = Int(after.first!.dropFirst(4))!
                if let acknowledged { committed += 1; try require(value >= acknowledged, "Round \(round): lost acknowledged write \(acknowledged), found \(value)") }
                if value == begun, acknowledged != begun { landed += 1 }
            }
            let final = try type.init(directory: directory, options: StoreOptions()).exportArchive()
            try require(final.recordCount == data.archive.recordCount, "Records were lost")
            note("200 kills, \(inFlight) while a write was in progress, \(landed) of those had already been saved, \(committed) after at least one confirmed write")
        }
    }

    private static func killDuringImport(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let expected = try Dataset(scale).archive
        var random = SeededGenerator(8), empty = 0, full = 0, duration = 0.0
        for round in 0..<20 {
            try withDirectory { directory in
                let child = try Child(["import", type.name, directory.path, round == 1 ? "\(expected.tasks.count / 2)" : "0", scale.rawValue])
                while child.isRunning, !child.output.contains("b\n") { usleep(1_000) }
                if round == 0 { duration = milliseconds { _ = child.wait() } }
                else {
                    if round > 1 { usleep(UInt32(Double.random(in: 0...(duration * 1_100), using: &random))); child.kill() }
                    _ = child.wait()
                }
                let found = try type.init(directory: directory, options: StoreOptions()).exportArchive()
                if found == Archive() { empty += 1 } else if found == expected { full += 1 }
                else { throw Failed("Round \(round): partly imported. \(difference(found, expected))") }
            }
        }
        note("20 imports: \(empty) left nothing, \(full) complete, 0 partial")
    }

    // MARK: R3 and R4, migration

    /// A version 1 store, made in another process so that only the current schema is loaded here.
    private static func version1(_ type: any EvaluationStore.Type, _ scale: Scale, legacy: Bool) throws -> URL {
        let directory = try temporaryDirectory()
        let result = try Child.run(["create-v1", type.name, directory.path, scale.rawValue, legacy ? "legacy" : "current"])
        try require(result.succeeded, "Could not create the version 1 store: \(result.summary) \(result.output.prefix(600))")
        return directory
    }

    private static func migrate(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let expected = try Dataset(scale).archive, directory = try version1(type, scale, legacy: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var store: (any EvaluationStore)!
        let time = try milliseconds { store = try type.init(directory: directory, options: StoreOptions()) }
        try requireUnchanged(store, expected, "After migration")
        note(String(format: "%d records accounted for in %.1f s, peak memory %.0f MB", expected.recordCount, time / 1_000, peakMemoryMB()))
    }

    private static func migrateLegacy(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical), directory = try version1(type, .typical, legacy: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Without the original time zone the migration must stop rather than guess.
        do {
            _ = try type.init(directory: directory, options: StoreOptions())
            throw Failed("Migrated old instants without knowing their time zone")
        } catch let error as Failed { throw error } catch { note("Without a time zone: \(String("\(error)".prefix(120)))") }
        // Every device must read the same days out of the old instants, wherever it is when it migrates.
        for zone in Fixtures.zones {
            let copy = try copyDirectory(directory)
            defer { try? FileManager.default.removeItem(at: copy) }
            let result = try Child.run(["migrate-legacy", type.name, copy.path], environment: ["TZ": zone])
            try require(result.succeeded, "On a device in \(zone): \(result.summary) \(result.output.suffix(300))")
        }
        note("Then migrated with New York as the original zone on devices in \(Fixtures.zones.count) zones; days kept, clock changes included")
    }

    static func migrateLegacyOnDevice(_ type: any EvaluationStore.Type, _ directory: URL) throws {
        let data = try Dataset(.typical)
        let archive = try type.init(directory: directory, options: StoreOptions(legacyTimeZone: Fixtures.writingZone)).exportArchive()
        let records = (archive.occurrencesByOwner()[Fixtures.legacyOwner(data.archive)] ?? []).map { "\($0.originalDay) \($0.overrideStart.map(Stored.text) ?? "-")" }
        try require(records == Fixtures.phase1ExceptionMeaning, "Old occurrence days changed: \(records)")
        let deadline = archive.tasks.first { $0.id == data.bigTreeRoot }!.deadline
        try require(deadline?.due == .day(try LocalDay(year: 2019, month: 11, day: 15)) && deadline?.isHard == false, "Old deadline changed: \(String(describing: deadline))")
    }

    private static func interruptMigration(_ type: any EvaluationStore.Type, _ scale: Scale, kill: Bool) throws {
        let expected = try Dataset(scale).archive, original = try version1(type, scale, legacy: false)
        defer { try? FileManager.default.removeItem(at: original) }
        let steps = expected.occurrences.count + expected.tasks.filter { $0.deadline != nil }.count
        var failures: [String] = []
        for (name, count) in [("migrate", 1), ("migrate", steps / 2), ("migrate", steps), ("migrate-end", 1)] {
            let directory = try copyDirectory(original)
            defer { try? FileManager.default.removeItem(at: directory) }
            let result = try Child.run(["migrate", type.name, directory.path, name, "\(count)", kill ? "kill" : "throw"])
            guard result.lines.contains("reached") else { failures.append("\(name) \(count): never reached, \(result.summary) \(result.output.prefix(300))"); continue }
            // The next launch is a new process.
            failures += try verifyAfterInterruption(type, directory, expected).map { ["\(name) \(count): \($0)"] } ?? []
        }
        try require(failures.isEmpty, failures.joined(separator: " || "))
        note("4 interruptions, all recovered with \(expected.recordCount) records")
    }

    private static func verifyAfterInterruption(_ type: any EvaluationStore.Type, _ directory: URL, _ expected: Archive) throws -> String? {
        do {
            let found = try type.init(directory: directory, options: StoreOptions()).exportArchive()
            return found == expected ? nil : "opened, but data differs. \(difference(found, expected))"
        } catch { return "would not open: \(String("\(error)".prefix(300)))" }
    }

    private static func killMigrationAtRandom(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let expected = try Dataset(scale).archive, original = try version1(type, scale, legacy: false)
        defer { try? FileManager.default.removeItem(at: original) }
        var random = SeededGenerator(9), duration = 0.0, interrupted = 0, failures: [String] = []
        for round in 0...30 {
            let directory = try copyDirectory(original)
            defer { try? FileManager.default.removeItem(at: directory) }
            let child = try Child(["migrate", type.name, directory.path, "none", "0", "kill"])
            while child.isRunning, !child.output.contains("b\n") { usleep(1_000) }
            if round == 0 { duration = milliseconds { _ = child.wait() }; continue }
            usleep(UInt32(Double.random(in: 0...(duration * 1_000), using: &random)))
            child.kill()
            if !child.wait().lines.contains("c") { interrupted += 1 }
            if let failure = try verifyAfterInterruption(type, directory, expected) { failures.append("round \(round): \(failure.prefix(350))") }
        }
        note("30 kills, \(interrupted) before the migration finished, \(failures.count) left a store that did not recover")
        try require(failures.isEmpty, failures.prefix(3).joined(separator: " || "))
    }

    // MARK: R5 and R6, import and export

    private static func roundTrip(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(scale)
        let first = try withDirectory { try filled(type, data, in: $0).exportArchive().canonicalData() }
        try require(try first == data.archive.canonicalData(), "The first export differs from what was stored")
        let read = try ArchiveImporter().read(first)
        try require(read.issues.isEmpty, "Valid records were rejected: \(read.issues.prefix(3))")
        let second = try withDirectory { directory -> Data in
            let store = try type.init(directory: directory, options: StoreOptions())
            try store.importArchive(read.archive)
            return try store.exportArchive().canonicalData()
        }
        try require(first == second, "The second export differs")
        note("\(read.recordsRead) records, \(first.count / 1_048_576) MB, identical bytes")
    }

    private static func importInvalid(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let base = try Dataset(.typical).archive
        var bad = base
        var expected: [String: Int] = [:]
        func expect(_ entity: String, _ reason: ImportIssue.Reason, _ count: Int = 1) { expected["\(entity) \(reason.rawValue)", default: 0] += count }
        func task(_ title: String, project: UUID? = nil, parent: UUID? = nil, category: UUID? = nil, id: UUID = UUID()) throws -> TaskItem {
            try TaskItem(id: id, title: title, categoryID: category, projectID: project, parentTaskID: parent, createdAt: Dataset.now, updatedAt: Dataset.now)
        }
        let (a, b, c) = (UUID(), UUID(), UUID())
        let good1 = try task("Good one"), good2 = try task("Good two"), good3 = try task("Good three"), child = try task("Child of good one", parent: good1.id)
        bad.tasks += [good1, good2, good3, child]
        bad.tasks.append(base.tasks[0]); expect("task", .duplicateIdentifier)
        bad.tasks.append(try task("Missing project", project: UUID())); expect("task", .missingProject)
        bad.tasks.append(try task("Missing category", category: UUID())); expect("task", .missingCategory)
        bad.tasks.append(try task("Missing parent", parent: UUID(), id: c)); expect("task", .missingParent)
        bad.tasks.append(try task("Child of a rejected task", parent: c)); expect("task", .parentRejected)
        bad.tasks.append(try task("Cycle A", parent: b, id: a)); bad.tasks.append(try task("Cycle B", parent: a, id: b)); expect("task", .parentCycle, 2)
        bad.dependencies.append(base.dependencies[0]); expect("dependency", .duplicateIdentifier)
        bad.dependencies.append(try TaskDependency(taskID: base.dependencies[0].taskID, dependsOnTaskID: base.dependencies[0].dependsOnTaskID)); expect("dependency", .duplicateDependency)
        bad.dependencies.append(try TaskDependency(taskID: good1.id, dependsOnTaskID: UUID())); expect("dependency", .missingEndpoint)
        bad.dependencies.append(try TaskDependency(taskID: child.id, dependsOnTaskID: good1.id)); expect("dependency", .dependencyWithinHierarchy)
        let chain = try [TaskDependency(taskID: good1.id, dependsOnTaskID: good2.id), TaskDependency(taskID: good2.id, dependsOnTaskID: good3.id)]
        bad.dependencies += chain
        bad.dependencies.append(try TaskDependency(taskID: good3.id, dependsOnTaskID: good1.id)); expect("dependency", .dependencyCycle)
        bad.occurrences.append(RecurrenceException(ownerID: UUID(), originalDay: Dataset.today, kind: .skipped)); expect("occurrence", .missingOwner)
        var newer = base.occurrences[0]
        newer = RecurrenceException(ownerID: newer.ownerID, originalDay: newer.originalDay, kind: .skipped, note: "newer")
        bad.occurrences.append(newer); expect("occurrence", .supersededOccurrence)
        // Records that no current code can write, added as text.
        var text = String(decoding: try JSONEncoder().encode(bad), as: UTF8.self)
        let sample = try Stored.json(good1)
        let malformed = [
            sample.replacingOccurrences(of: "Good one", with: "   "), sample.replacingOccurrences(of: "\"todo\"", with: "\"unknown\""),
            sample.replacingOccurrences(of: good1.id.uuidString, with: "not-an-identifier"), "17", "{}"
        ]
        text = text.replacingOccurrences(of: "\"tasks\":[", with: "\"tasks\":[" + malformed.joined(separator: ",") + ",")
        expect("task", .unreadable, malformed.count)

        let result = try ArchiveImporter().read(Data(text.utf8))
        let found = Dictionary(grouping: result.issues) { "\($0.entity) \($0.reason.rawValue)" }.mapValues(\.count)
        try require(found == expected, "Rejections found \(found), expected \(expected)")
        try require(result.issues.allSatisfy { $0.original != nil }, "A rejected record was not kept")
        try require(result.recordsRead == result.archive.recordCount + result.issues.count, "Some records are in neither list")
        var valid = base
        valid.tasks += [good1, good2, good3, child]
        valid.dependencies += chain
        valid.occurrences[0] = newer
        try withDirectory { directory in
            let store = try type.init(directory: directory, options: StoreOptions())
            try store.importArchive(result.archive)
            try requireUnchanged(store, valid.canonical(), "After importing the valid records")
        }
        note("\(result.recordsRead) read, \(result.archive.recordCount) stored, \(result.issues.count) set aside in \(found.count) kinds")
    }

    // MARK: R7, conflicts

    private static func edited(_ value: Versioned<TaskItem>, _ notes: String) -> TaskItem {
        var task = value.value
        task.notes = notes
        return task
    }

    private static func conflictTwoConnections(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let first = try filled(type, data, in: directory), second = try type.init(directory: directory, options: StoreOptions())
            let id = data.bigTreeRoot
            let a = try first.task(id)!, b = try second.task(id)!
            try first.update(edited(a, "first"), expecting: a.version)
            do {
                try second.update(edited(b, "second"), expecting: b.version)
                throw Failed("The second editor was not told of the conflict")
            } catch StoreError.conflict(_, let expected, let found) { note("Conflict reported: expected version \(expected), found \(found.map(String.init) ?? "nil")") }
            let now = try second.task(id)!
            try require(now.value.notes == "first", "The first edit was lost: \(now.value.notes)")
            try second.update(edited(now, "second"), expecting: now.version)
            try require(try first.task(id)!.value.notes == "second", "The first connection does not see the second edit")
        }
    }

    /// The other connection writes after this one has read and checked, but before it saves.
    private static func conflictInsideWrite(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let first = try filled(type, data, in: directory)
            let second = try type.init(directory: directory, options: StoreOptions(busyTimeout: 0.2))
            let id = data.bigTreeRoot, a = try first.task(id)!, b = try second.task(id)!
            var outcomes: [String: String] = [:]
            func attempt(_ name: String, _ body: () throws -> Void) {
                do { try body(); outcomes[name] = "saved" } catch { outcomes[name] = "refused (\(String("\(error)".prefix(160))))" }
            }
            Failpoint.arm { _, _ in
                Failpoint.disarm()
                attempt("second") { try second.update(edited(b, "second"), expecting: b.version) }
            }
            attempt("first") { try first.update(edited(a, "first"), expecting: a.version) }
            let final = try type.init(directory: directory, options: StoreOptions()).task(id)!
            note("first \(outcomes["first"]!), second \(outcomes["second"]!), stored \"\(final.value.notes)\" at version \(final.version)")
            let saved = outcomes.filter { $0.value == "saved" }.map(\.key)
            try require(saved.count == 1, "\(saved.count) of two conflicting writes reported success")
            try require(final.value.notes == saved[0], "The write that reported success is not the one stored")
        }
    }

    private static func fourProcesses(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        var data = try Dataset(.typical)
        let index = data.archive.tasks.firstIndex { $0.id == data.bigTreeRoot }!
        data.archive.tasks[index].notes = "0"
        try withDirectory { directory in
            var store: (any EvaluationStore)? = try filled(type, data, in: directory)
            store = nil
            let children = try (0..<4).map { _ in try Child(["increment", type.name, directory.path, data.bigTreeRoot.uuidString, "250"]) }
            let results = children.map { $0.wait(timeout: 600) }
            for result in results { note(result.succeeded ? result.lines.joined(separator: ", ") : "\(result.summary) \(result.output.suffix(300))") }
            store = try type.init(directory: directory, options: StoreOptions())
            let final = try store!.task(data.bigTreeRoot)!
            note("counter \(final.value.notes) of 1000, version \(final.version)")
            try require(results.allSatisfy(\.succeeded), "A writer failed")
            try require(!results.contains { $0.lines.contains { $0.hasPrefix("error ") } }, "Writes were refused for a reason other than a conflict")
            try require(final.value.notes == "1000" && final.version == 1_001, "Confirmed edits were lost: counter \(final.value.notes) after 1000 confirmed edits")
        }
    }

    /// A becomes a child of B on one connection while B becomes a child of A on the other. No single row conflicts.
    private static func cycleFromTwoConnections(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let first = try filled(type, data, in: directory)
            let second = try type.init(directory: directory, options: StoreOptions(busyTimeout: 0.2))
            let roots = data.archive.tasks.filter { $0.parentTaskID == nil }.prefix(2).map(\.id)
            var saved = 0, refusals: [String] = []
            func attempt(_ body: () throws -> Void) { do { try body(); saved += 1 } catch { refusals.append(String("\(error)".prefix(160))) } }
            Failpoint.arm { _, _ in
                Failpoint.disarm()
                attempt { try second.setParent(roots[0], of: roots[1], expecting: 1) }
            }
            attempt { try first.setParent(roots[1], of: roots[0], expecting: 1) }
            let archive = try type.init(directory: directory, options: StoreOptions()).exportArchive()
            let parents = roots.map { id in archive.tasks.first { $0.id == id }!.parentTaskID }
            note("\(saved) saved, refused: \(refusals)")
            try require(!(parents[0] == roots[1] && parents[1] == roots[0]), "Each task is now the other's parent")
            try require(saved == 1, "\(saved) writes reported success")
        }
    }

    /// Runs two writes on two connections, the second starting after the first has checked but not yet saved.
    private static func interleave(_ type: any EvaluationStore.Type, _ first: (any EvaluationStore) throws -> Void, _ second: @escaping (any EvaluationStore) throws -> Void) throws -> (saved: Int, archive: Archive) {
        let data = try Dataset(.typical)
        return try withDirectory { directory in
            let one = try filled(type, data, in: directory), two = try type.init(directory: directory, options: StoreOptions(busyTimeout: 0.2))
            var saved = 0, refusals: [String] = []
            func attempt(_ body: () throws -> Void) { do { try body(); saved += 1 } catch { refusals.append(String("\(error)".prefix(160))) } }
            Failpoint.arm { _, _ in
                Failpoint.disarm()
                attempt { try second(two) }
            }
            attempt { try first(one) }
            Failpoint.disarm()
            // Once the first has finished, the refused one must fail on the rule itself, not only on the lock.
            if saved == 1 { attempt { try second(two) } }
            note("\(saved) saved, refused: \(refusals)")
            return (saved, try type.init(directory: directory, options: StoreOptions()).exportArchive())
        }
    }

    private static func looseRoots() throws -> [UUID] {
        let archive = try Dataset(.typical).archive, linked = Set(archive.dependencies.flatMap { [$0.taskID, $0.dependsOnTaskID] })
        let parents = Set(archive.tasks.compactMap(\.parentTaskID))
        return archive.tasks.filter { $0.parentTaskID == nil && !linked.contains($0.id) && !parents.contains($0.id) }.map(\.id)
    }

    private static func dependencyRules(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical), ids = try looseRoots()
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            func link(_ from: Int, _ to: Int) throws { try store.addDependency(TaskDependency(taskID: ids[from], dependsOnTaskID: ids[to])) }
            func refused(_ what: String, _ body: () throws -> Void) throws {
                do { try body() } catch let error as DomainError { return note("\(what): refused, \(String("\(error)".prefix(24)))") }
                throw Failed("\(what) was accepted")
            }
            try link(0, 1); try link(1, 2); try link(2, 3)
            try refused("Cycle of four") { try link(3, 0) }
            try store.setParent(ids[4], of: ids[5], expecting: 1)
            try refused("Dependency on own parent") { try link(5, 4) }
            try refused("Dependency on own child") { try link(4, 5) }
            try refused("Moving a task under one it depends on") { try store.setParent(ids[1], of: ids[0], expecting: 1) }
            try refused("Moving a task under itself") { try store.setParent(ids[5], of: ids[4], expecting: 1) }
            try require(try store.exportArchive().dependencies.count == data.archive.dependencies.count + 3, "A refused dependency was stored")
        }
    }

    private static func dependencyCycleFromTwoConnections(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let ids = try looseRoots()
        let result = try interleave(type) { try $0.addDependency(TaskDependency(taskID: ids[0], dependsOnTaskID: ids[1])) }
            _: { try $0.addDependency(TaskDependency(taskID: ids[1], dependsOnTaskID: ids[0])) }
        try require(result.saved == 1, "Both were saved: each task now depends on the other")
    }

    private static func parentAgainstDependency(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let ids = try looseRoots()
        let result = try interleave(type) { try $0.addDependency(TaskDependency(taskID: ids[0], dependsOnTaskID: ids[1])) }
            _: { try $0.setParent(ids[1], of: ids[0], expecting: 1) }
        try require(result.saved == 1, "Both were saved: a task now depends on its own parent")
    }

    // MARK: Opening from many processes

    /// Starts processes that all wait at a gate, then opens it.
    private static func raceAtGate(_ type: any EvaluationStore.Type, _ directory: URL, count: Int, task: UUID?, times: Int, killing: Int = 0, seed: UInt64 = 0) throws -> [ChildResult] {
        let gate = directory.appendingPathComponent("gate").path
        let children = try (1...count).map { try Child(["race", type.name, directory.path, gate, "\($0)", task?.uuidString ?? "-", "\(times)"]) }
        while children.contains(where: { $0.isRunning && !$0.output.contains("waiting") }) { usleep(1_000) }
        FileManager.default.createFile(atPath: gate, contents: nil)
        var random = SeededGenerator(seed)
        for child in children.prefix(killing) {
            usleep(UInt32.random(in: 0...60_000, using: &random))
            child.kill()
        }
        return children.map { $0.wait(timeout: 300) }
    }

    private static func problems(_ results: [ChildResult]) -> [String] {
        results.filter { !$0.succeeded && $0.signal != SIGKILL }.map { "\($0.summary) \($0.output.replacingOccurrences(of: "waiting\n", with: "").suffix(220))" }
    }

    /// Eight processes find no store at all, create it together, and each writes at once.
    private static func raceToCreate(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        var failures: [String] = []
        for _ in 1...25 {
            try withDirectory { directory in
                failures += problems(try raceAtGate(type, directory, count: 8, task: nil, times: 5))
                do {
                    let tasks = try type.init(directory: directory, options: StoreOptions()).exportArchive().tasks
                    if tasks.count != 8 || tasks.contains(where: { $0.notes != "5" }) { failures.append("stored \(tasks.map(\.notes)), expected eight times 5") }
                } catch { failures.append("the store no longer opens: \(error)") }
            }
        }
        note("25 rounds of 8 processes, \(failures.count) problems")
        try require(failures.isEmpty, Set(failures).sorted().prefix(3).joined(separator: " || "))
    }

    /// Eight processes find an old store, migrate it together, and write to one task at once.
    private static func raceToMigrate(_ type: any EvaluationStore.Type, _ scale: Scale, killing: Bool) throws {
        let data = try Dataset(.typical), original = try version1(type, .typical, legacy: false)
        defer { try? FileManager.default.removeItem(at: original) }
        var failures: [String] = [], killed = 0
        for round in 1...10 {
            let directory = try copyDirectory(original)
            defer { try? FileManager.default.removeItem(at: directory) }
            let results = try raceAtGate(type, directory, count: 8, task: data.bigTreeRoot, times: 10, killing: killing ? 3 : 0, seed: UInt64(round))
            failures += problems(results)
            killed += results.filter { $0.signal == SIGKILL }.count
            do {
                let found = try type.init(directory: directory, options: StoreOptions()).exportArchive()
                if found.recordCount != data.archive.recordCount { failures.append("\(found.recordCount) records, expected \(data.archive.recordCount)") }
                let counter = Int(found.tasks.first { $0.id == data.bigTreeRoot }!.notes) ?? 0
                let confirmed = results.filter(\.succeeded).count * 10
                // A killed process may have saved up to its 10 edits.
                if counter < confirmed || counter > confirmed + results.filter { $0.signal == SIGKILL }.count * 10 { failures.append("counter \(counter) after \(confirmed) confirmed edits") }
            } catch { failures.append("the store no longer opens: \(error)") }
        }
        note("10 rounds of 8 processes, \(killed) killed, \(failures.count) problems")
        try require(failures.isEmpty, Set(failures).sorted().prefix(3).joined(separator: " || "))
    }

    /// The exact trigger of the SQLite error, without any timing involved.
    private static func schemaChanged(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            _ = try filled(type, data, in: directory)
            let writes: [(String, (any EvaluationStore) throws -> Void)] = [
                ("edit", { store in let task = try store.task(data.bigTreeRoot)!; try store.update(edited(task, "edited"), expecting: task.version) }),
                ("insert", { try $0.insert(try TaskItem(title: "New", createdAt: Dataset.now, updatedAt: Dataset.now)) }),
                ("complete a tree", { _ = try $0.completeTree(root: data.bigTreeRoot, at: Dataset.now) }),
                ("search", { _ = try $0.search("quarterly budget", mode: .indexed, limit: 5) }),
                ("delete a tree", { try $0.deleteTree(root: data.bigTreeRoot) })
            ]
            var failures: [String] = []
            for (name, write) in writes {
                let store = try type.init(directory: directory, options: StoreOptions())
                _ = try store.task(data.bigTreeRoot)
                guard try type.tamper(directory: directory, .harmlessChange) else { return note("not applicable: no way to change the schema separately") }
                do { try write(store) } catch { failures.append("first \(name): \(String("\(error)".prefix(70)))") }
            }
            note("\(writes.count) kinds of first use after a schema change, \(failures.count) refused")
            try require(failures.isEmpty, failures.joined(separator: " || "))
        }
    }

    private static func newerVersion(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        try withDirectory { directory in
            _ = try filled(type, try Dataset(.typical), in: directory)
            guard try type.tamper(directory: directory, .newerVersion) else { return note("not applicable") }
            do { _ = try type.init(directory: directory, options: StoreOptions()) } catch StoreError.newerSchema { return note("An older app refuses to open it") }
            throw Failed("An older app opened a store from a newer one")
        }
    }

    // MARK: Is the file lock a real fix?

    /// Two processes use the lock and two do not, as an extension or older version might.
    private static func lockBypassed(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        var data = try Dataset(.typical)
        let index = data.archive.tasks.firstIndex { $0.id == data.bigTreeRoot }!
        data.archive.tasks[index].notes = "0"
        try withDirectory { directory in
            var store: (any EvaluationStore)? = try filled(type, data, in: directory)
            store = nil
            let children = try (0..<4).map { number in
                try Child(["increment", type.name, directory.path, data.bigTreeRoot.uuidString, "250"], environment: number < 2 ? ["EVAL_SWIFTDATA": "file-lock"] : ["EVAL_SWIFTDATA": "", "EVAL_GRDB": ""])
            }
            let results = children.map { $0.wait(timeout: 600) }
            store = try type.init(directory: directory, options: StoreOptions())
            let final = try store!.task(data.bigTreeRoot)!.value.notes
            try require(results.allSatisfy(\.succeeded) && final == "1000", "counter \(final) after 1000 confirmed edits")
            note("counter 1000")
        }
    }

    private static func longLivedContext(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            _ = try filled(type, data, in: directory)
            guard let outcome = try type.editThroughLongLivedContext(directory: directory, task: data.bigTreeRoot) else { return note("not applicable: values are copies, and every write checks the version") }
            note(outcome)
            try require(!outcome.hasPrefix("LOST"), "An edit was lost although the lock was held")
        }
    }

    // MARK: R8 and R9

    private static func deleteTree(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            var removed: Set<UUID> = [data.bigTreeRoot], size = 0
            while removed.count != size {
                size = removed.count
                removed.formUnion(data.archive.tasks.filter { $0.parentTaskID.map(removed.contains) ?? false }.map(\.id))
            }
            var expected = data.archive
            expected.tasks.removeAll { removed.contains($0.id) }
            expected.dependencies.removeAll { removed.contains($0.taskID) || removed.contains($0.dependsOnTaskID) }
            expected.occurrences.removeAll { removed.contains($0.ownerID) }
            try store.deleteTree(root: data.bigTreeRoot)
            try requireUnchanged(store, expected, "After deleting a tree")
            note("\(removed.count) tasks and \(data.archive.dependencies.count - expected.dependencies.count) dependencies removed, everything else kept")
        }
    }

    private static func deleteRollback(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            let other = data.archive.tasks.last { $0.projectID != data.largestProject }!.id
            try store.deleteThenRollBack(root: data.bigTreeRoot, unrelated: other)
            var expected = data.archive
            expected.tasks[expected.tasks.firstIndex { $0.id == other }!].notes = "unrelated change"
            try requireUnchanged(store, expected, "After rolling back a deletion and saving something else")
        }
    }

    private static func oldPayloads(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let payload = Fixtures.phase1Archive()
        let guessed = try ArchiveImporter().read(payload)
        try require(Set(guessed.issues.map(\.reason)) == [.legacyTimeZoneRequired] && guessed.archive.recordCount == 0, "Old instants were read without a time zone: \(guessed.issues.map(\.reason))")
        let read = try ArchiveImporter(legacyTimeZone: Fixtures.writingZone).read(payload)
        try require(read.issues.isEmpty, "Rejected: \(read.issues)")
        try withDirectory { directory in
            let store = try type.init(directory: directory, options: StoreOptions())
            try store.importArchive(read.archive)
            try requireUnchanged(store, read.archive, "Old payloads")
            let stored = try store.exportArchive(), routine = stored.routines[0], task = stored.tasks[0]
            try require(stored.occurrences.sorted { $0.originalDay < $1.originalDay }.map { "\($0.originalDay) \($0.overrideStart.map(Stored.text) ?? "-")" } == Fixtures.phase1ExceptionMeaning, "Occurrence days changed")
            try require(routine.recurrenceRule.end == .legacyInstant(Date(timeIntervalSinceReferenceDate: Fixtures.instant("2020-12-01T04:59:00Z"))), "The old end was altered")
            try require(routine.completionHistory.map(\.timeIntervalSinceReferenceDate) == [Fixtures.instant("2020-03-01T14:00:00Z"), Fixtures.instant("2020-03-02T03:30:00Z")], "Old completions were altered")
            try require(Stored.text(routine.start) == "2020-03-01T09:00:00", "Old start changed: \(routine.start)")
            try require(task.isArchived && task.status == .todo && task.deadline?.due == .day(try LocalDay(year: 2019, month: 11, day: 15)), "Old task changed")
            var converted = routine
            try converted.convertLegacyRecurrenceEnd(writtenIn: Fixtures.writingZone)
            try require(converted.recurrenceRule.end == .onDay(try LocalDay(year: 2020, month: 11, day: 30)), "Confirmed conversion gave \(converted.recurrenceRule.end as Any)")
        }
        note("Refused without a time zone; stored with one; old end and completions kept as written")
    }

    private static func timeZones(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        var archive = Archive()
        archive.routines = try Fixtures.currentRoutines()
        archive = archive.canonical()
        try withDirectory { directory in
            let expected = try Fixtures.meaning(of: archive)
            try require(expected.count == 8 && expected.filter { $0.contains(": ") }.allSatisfy { $0.split(separator: " ").count >= 11 }, "Unexpected fixture: \(expected)")
            try type.init(directory: directory, options: StoreOptions()).importArchive(archive)
            for zone in Fixtures.zones {
                let result = try Child.run(["zones", type.name, directory.path], environment: ["TZ": zone])
                try require(result.lines.contains("zone \(zone)") || zone == "UTC", "The time zone was not applied: \(result.output.suffix(200))")
                let found = result.lines.filter { $0.hasPrefix("day ") }.map { String($0.dropFirst(4)) }
                try require(found == expected, "\(zone): \(found) <> \(expected)")
            }
            note("Same local days in \(Fixtures.zones.count) zones, across both clock changes")
        }
    }

    // MARK: Search, constraints, backup

    private static func searchEquivalence(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(scale)
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            var problems: [String] = []
            for mode in SearchMode.allCases {
                var counts: [String] = []
                for query in Dataset.queries {
                    let folded = SearchText.fold(query)
                    let expected = data.archive.tasks.filter { SearchText.matches(foldedQuery: folded, title: $0.title, notes: $0.notes) }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
                    guard let found = try store.search(query, mode: mode, limit: nil)?.map(\.id) else { continue }
                    counts.append("\(found.count)")
                    if found != expected { problems.append("\(mode.rawValue) \"\(query)\": \(found.count) found, \(expected.count) expected") }
                }
                note("\(mode.rawValue): \(counts.isEmpty ? "not available" : counts.joined(separator: " "))")
            }
            try require(problems.isEmpty, problems.joined(separator: "; "))
        }
    }

    private static func constraints(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            _ = try filled(type, data, in: directory)
            try type.probeConstraints(directory: directory) { note("\($0): \($1)") }
        }
    }

    private static func backup(_ type: any EvaluationStore.Type, _ scale: Scale) throws {
        let data = try Dataset(.typical)
        try withDirectory { directory in
            let store = try filled(type, data, in: directory)
            try store.writeGeneration(0, project: data.largestProject)
            let writer = try Child(["generations", type.name, directory.path, data.largestProject.uuidString, "1"])
            defer { writer.kill(); _ = writer.wait() }
            while writer.isRunning, !writer.output.contains("c 3") { usleep(1_000) }
            for _ in 0..<20 {
                try withDirectory { copy in
                    guard try store.onlineBackup(to: copy) else { throw Failed("No supported way to copy an open store") }
                    let restored = try type.init(directory: copy, options: StoreOptions())
                    try require(try restored.readGenerations(project: data.largestProject).count == 1, "The copy is a mixture")
                    try require(try restored.exportArchive().recordCount == data.archive.recordCount, "The copy is incomplete")
                }
            }
            try require(writer.isRunning, "The writer stopped: \(writer.output.suffix(200))")
            note("20 copies restored while another process kept writing")
        }
    }
}
