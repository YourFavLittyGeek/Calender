import Foundation
import Domain
import Application
import Persistence

/// Measures the database on this device, with invented tasks in a folder of its own. Never touches your data.
enum SpeedTest {
    struct Result: Identifiable, Equatable, Sendable {
        let name: String
        let milliseconds: Double
        /// Nil if there is no limit.
        let limit: Double?
        var id: String { name }
        var isWithinLimit: Bool { limit.map { milliseconds <= $0 } ?? true }
    }

    static let taskCount = 10_000

    /// False for a build made for finding errors, which is several times slower.
    static var isOptimized: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    static func run() async throws -> [Result] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpeedTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let now = Moment(Date(), in: .current)
        let projects = try (1...20).map { try Project(title: "Project \($0)", createdAt: now.date, updatedAt: now.date) }
        let tasks = try (0..<taskCount).map { index in
            try TaskItem(
                title: "Invented task \(index)", notes: "Only for the speed test.", projectID: projects[index % 20].id,
                plannedDay: index % 500 == 0 ? now.today : nil, sortOrder: index, createdAt: now.date, updatedAt: now.date
            )
        }
        let records = projects.map { Edit.create($0) } + tasks.map { Edit.create($0) }
        try await DatabaseStore(directory: folder).apply(ChangeSet(action: "speedTest", edits: records, at: now.date))

        // Each round opens the database anew, as when the app starts.
        var opening: [Double] = [], first: [Double] = [], again: [Double] = [], project: [Double] = [], everything: [Double] = [], page: [Double] = [], saving: [Double] = []
        for round in 0..<5 {
            var opened: DatabaseStore?
            opening.append(try await time { opened = try DatabaseStore(directory: folder) })
            guard let store = opened else { break }
            let lists = PlanningLists(store)
            project.append(try await time { _ = try await store.page(TaskItem.self, .tasks(TaskFilter(project: .to(projects[round].id)))) })
            first.append(try await time { _ = try await lists.today(at: now) })
            for _ in 0..<3 { again.append(try await time { _ = try await lists.today(at: now) }) }
            page.append(try await time { _ = try await lists.rows(TaskFilter(statuses: [.todo, .inProgress]), limit: 100, at: now) })
            everything.append(try await time { _ = try await lists.tasks(at: now) })
            for index in 0..<5 {
                guard var task = try await store.find(TaskItem.self, tasks[round * 5 + index].id) else { continue }
                task.value.title += " changed"
                let change = ChangeSet(action: "speedTest", edits: [.update(task)], at: now.date)
                saving.append(try await time { try await store.apply(change) })
            }
        }
        return [
            Result(name: "Open the database", milliseconds: median(opening), limit: 200),
            Result(name: "Today, first time", milliseconds: median(first), limit: 50),
            Result(name: "Today, again", milliseconds: median(again), limit: 50),
            Result(name: "First page of a project", milliseconds: median(project), limit: 100),
            Result(name: "First 100 of all tasks", milliseconds: median(page), limit: 100),
            Result(name: "All tasks in one list", milliseconds: median(everything), limit: nil),
            Result(name: "Save one task", milliseconds: median(saving), limit: 20)
        ]
    }

    private static func time(_ work: () async throws -> Void) async rethrows -> Double {
        let start = ContinuousClock.now
        try await work()
        let duration = (ContinuousClock.now - start).components
        return Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15
    }

    private static func median(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }
}
