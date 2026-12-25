import Foundation
import Domain
import EvalSupport

/// Timings in milliseconds, including conversion to domain types. Each benchmark runs in its own process.
enum Bench {
    struct Facts: Codable {
        var project: UUID, root: UUID, category: UUID, tasks: [UUID], archive: String
    }

    static let warm = [
        "B1-today", "B2-filter", "B3-project", "B4-search-baseline", "B4-search-folded", "B4-search-indexed", "B4-first50-baseline", "B4-first50-folded", "B4-first50-indexed",
        "B5-save", "B6-complete-tree", "B7-import", "B7b-decode-only", "B8-open", "B9-export"
    ]
    static let coldBenchmarks = ["B1-today", "B2-filter", "B3-project", "B4-search-baseline"]

    static func run(candidateName: String, scale: Scale, output: URL, only: String? = nil) throws {
        let type = candidate(candidateName), directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = try Dataset(scale)
        let archiveURL = directory.appendingPathComponent("archive.json"), factsURL = directory.appendingPathComponent("facts.json")
        try data.archive.canonicalData().write(to: archiveURL)
        let sample = stride(from: 0, to: data.archive.tasks.count, by: max(1, data.archive.tasks.count / 60)).map { data.archive.tasks[$0].id }
        try JSONEncoder().encode(Facts(project: data.largestProject, root: data.bigTreeRoot, category: data.archive.categories[0].id, tasks: sample, archive: archiveURL.path)).write(to: factsURL)
        let storeURL = directory.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
        try type.init(directory: storeURL, options: StoreOptions()).importArchive(data.archive)
        let size = try FileManager.default.contentsOfDirectory(at: storeURL, includingPropertiesForKeys: [.fileSizeKey]).reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }

        var rows = ["candidate,scale,benchmark,state,run,milliseconds"]
        var summary = ["candidate,scale,benchmark,state,runs,median_ms,p95_ms,min_ms,max_ms,peak_mb", "\(type.name),\(scale.rawValue),store-size-bytes,,1,\(size),,,,"]
        func add(_ name: String, _ state: String, _ times: [Double], _ memory: Double) throws {
            for (index, time) in times.enumerated() { rows.append("\(type.name),\(scale.rawValue),\(name),\(state),\(index + 1),\(String(format: "%.3f", time))") }
            let sorted = times.sorted()
            func at(_ fraction: Double) -> Double { sorted[min(sorted.count - 1, max(0, Int((fraction * Double(sorted.count)).rounded(.up)) - 1))] }
            summary.append("\(type.name),\(scale.rawValue),\(name),\(state),\(times.count)," + [at(0.5), at(0.95), sorted[0], sorted.last!, memory].map { String(format: "%.2f", $0) }.joined(separator: ","))
            print(summary.last!)
            try Data((rows.joined(separator: "\n") + "\n").utf8).write(to: output)
            try Data((summary.joined(separator: "\n") + "\n").utf8).write(to: output.deletingPathExtension().appendingPathExtension("summary.csv"))
        }
        print(summary[1])
        for name in warm where only.map(name.hasPrefix) ?? true {
            let result = try Child.run(["bench", type.name, name, factsURL.path, "30", scale == .stress ? "120" : "600"], timeout: 3_600)
            let times = result.lines.filter { $0.hasPrefix("ms ") }.compactMap { Double($0.dropFirst(3)) }
            let memory = result.lines.last { $0.hasPrefix("mb ") }.flatMap { Double($0.dropFirst(3)) } ?? 0
            if times.isEmpty { print("\(type.name) \(name): \(result.lines.contains("unavailable") ? "not available" : result.summary + " " + result.output.prefix(1_200))") }
            else { try add(name, "warm", times, memory) }
            if !result.succeeded { print("\(type.name) \(name): \(result.summary) after \(times.count) runs") }
        }
        if only.map("B10-concurrent-edits".hasPrefix) ?? true { try concurrentEdits(type, storeURL, data.bigTreeRoot, add) }
        // Emptying the disk cache needs administrator rights, so only the runner script turns it on.
        let purges = ProcessInfo.processInfo.environment["EVAL_PURGE"] == "1"
        let coldState = purges ? "new process, empty disk cache" : "new process"
        for name in coldBenchmarks where only.map(name.hasPrefix) ?? true {
            var opens: [Double] = [], queries: [Double] = [], memory = 0.0
            for _ in 0..<30 {
                if purges { try emptyDiskCache() }
                let result = try Child.run(["cold", type.name, storeURL.path, name, factsURL.path])
                guard result.succeeded else { print("cold \(name): \(result.summary) \(result.output.prefix(1_200))"); break }
                opens += result.lines.filter { $0.hasPrefix("open ") }.compactMap { Double($0.dropFirst(5)) }
                queries += result.lines.filter { $0.hasPrefix("ms ") }.compactMap { Double($0.dropFirst(3)) }
                memory = max(memory, result.lines.last { $0.hasPrefix("mb ") }.flatMap { Double($0.dropFirst(3)) } ?? 0)
            }
            if name == coldBenchmarks[0], !opens.isEmpty { try add("B8-open", coldState, opens, memory) }
            if !queries.isEmpty { try add(name, coldState, queries, memory) }
        }
    }

    private static func emptyDiskCache() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "/usr/sbin/purge"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failed("Could not empty the disk cache") }
    }

    /// Four processes each make 250 confirmed edits to one task. The time includes starting them.
    private static func concurrentEdits(_ type: any EvaluationStore.Type, _ original: URL, _ task: UUID, _ add: (String, String, [Double], Double) throws -> Void) throws {
        var times: [Double] = [], lost: [Double] = []
        for _ in 0..<5 {
            let directory = try copyDirectory(original)
            defer { try? FileManager.default.removeItem(at: directory) }
            var succeeded = false
            times.append(try milliseconds {
                let children = try (0..<4).map { _ in try Child(["increment", type.name, directory.path, task.uuidString, "250"]) }
                succeeded = children.map { $0.wait(timeout: 600) }.allSatisfy(\.succeeded)
            })
            try require(succeeded, "A writer failed")
            let kept = Int(try type.init(directory: directory, options: StoreOptions()).task(task)!.value.notes) ?? 0
            lost.append(Double(1_000 - kept))
        }
        try add("B10-concurrent-edits", "4 processes", times, 0)
        try add("B10-lost-edits-count", "4 processes", lost, 0)
    }

    static let endOfDay = Dataset.today.adding(days: 1).start(in: TimeZone(identifier: "UTC")!)

    /// Returns false when the candidate has no such search mode.
    private static func query(_ store: any EvaluationStore, _ name: String, _ facts: Facts, _ run: Int) throws -> Bool {
        switch name {
        case "B1-today": _ = try store.today(endOfDay: endOfDay, day: Dataset.today)
        case "B2-filter": _ = try store.filter(categoryID: facts.category, minimumPriority: .medium, status: .completed, limit: 100)
        case "B3-project": _ = try store.projectTree(facts.project)
        default:
            // Queries with few matches; the timing then measures finding them rather than converting them.
            let text = ["xqz-17 follow up 1", "no such text", "naïve estimate 2"][run % 3]
            let mode = SearchMode(rawValue: String(name.split(separator: "-").last!))!
            return try store.search(name.contains("first50") ? "quarterly budget" : text, mode: mode, limit: name.contains("first50") ? 50 : nil) != nil
        }
        return true
    }

    static func cold(_ type: any EvaluationStore.Type, _ directory: URL, _ name: String, _ factsURL: URL) throws {
        let facts = try JSONDecoder().decode(Facts.self, from: Data(contentsOf: factsURL))
        var store: (any EvaluationStore)!
        print("open \(try milliseconds { store = try type.init(directory: directory, options: StoreOptions()) })")
        print("ms \(try milliseconds { _ = try query(store, name, facts, 0) })")
        print("mb \(peakMemoryMB())")
    }

    static func child(_ type: any EvaluationStore.Type, _ name: String, _ factsURL: URL, runs: Int, budget: Double) throws {
        let facts = try JSONDecoder().decode(Facts.self, from: Data(contentsOf: factsURL))
        let original = factsURL.deletingLastPathComponent().appendingPathComponent("store"), started = Date()
        func withinBudget(_ run: Int) -> Bool { run < 5 || Date().timeIntervalSince(started) < budget }

        if name.hasPrefix("B7") {
            for run in 0..<runs where withinBudget(run) {
                try withDirectory { directory in
                    let store = try type.init(directory: directory, options: StoreOptions())
                    print("ms \(try milliseconds { let archive = try ArchiveImporter().read(Data(contentsOf: URL(fileURLWithPath: facts.archive))).archive; if name == "B7-import" { try store.importArchive(archive) } })")
                }
            }
            print("mb \(peakMemoryMB())")
            return
        }
        // Benchmarks work on a copy, so writes do not affect later ones.
        let directory = try copyDirectory(original)
        defer { try? FileManager.default.removeItem(at: directory) }
        if name == "B8-open" {
            for _ in 0..<runs { print("ms \(try milliseconds { _ = try type.init(directory: directory, options: StoreOptions()).task(facts.root) })") }
            print("mb \(peakMemoryMB())")
            return
        }
        let store = try type.init(directory: directory, options: StoreOptions())
        for run in -3..<runs where withinBudget(run) {
            var time = 0.0
            switch name {
            case "B5-save":
                var current = try store.task(facts.tasks[(run + 3) % facts.tasks.count])!
                current.value.title += " edited"
                current.value.notes += " and a further line for run \(run)"
                time = try milliseconds { try store.update(current.value, expecting: current.version) }
            case "B6-complete-tree":
                var changed = 0
                time = try milliseconds { changed = try store.completeTree(root: facts.root, at: Dataset.now) }
                try require(changed == 201, "Completed \(changed) tasks")
                try store.reopenTree(root: facts.root, at: Dataset.now)
            case "B9-export": time = try milliseconds { _ = try store.exportArchive() }
            default:
                var available = false
                time = try milliseconds { available = try query(store, name, facts, run + 3) }
                if !available { print("unavailable"); return }
            }
            if run >= 0 { print("ms \(time)") }
        }
        print("mb \(peakMemoryMB())")
    }
}
